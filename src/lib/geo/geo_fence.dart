import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import '../app_tz_date_time.dart';
import '../db_entries/location_entry.dart';
import '../db_entries/time_entry.dart';
import '../inc/i_time_app.dart';
import '../util.dart';
import 'geo_background_service.dart';
import 'geo_fence_location_change.dart';
import 'i_geo.dart';

const Duration _geofenceCooldown = Duration(minutes: 2);
const Duration _geoHistoryLookback = Duration(days: 7);
const Duration _enterDwellDuration = Duration(seconds: 35);
const double _highFrequencyHysteresis = 0.1;
const double _dwellExitBufferMeters = 150.0;
const double _minHardExitMarginMeters = 300.0;
const double _maxDwellAccuracyMeters = 100.0;

typedef _GeoLocationIdentity = ({String id, String name});
typedef _PendingEntry = ({GeoPosition position, DateTime firstSeenUtc, tz.TZDateTime firstSeenStamp});

class GeoFence {
  GeoFence(this.iApp, this.geoLocation) {
    _positionSubscription = geoLocation.positionStream.listen(
      (event) => _onPositionEvent(event.position, event.source),
      onError: (Object error, StackTrace stackTrace) {
        talker.reportError('GeoFence position stream listener failed', error, stackTrace);
      },
    );
  }

  final ITimeAppBackground iApp;
  final IGeoLocation geoLocation;
  final StreamController<GeoFenceLocationChange> _locationChanges =
      StreamController<GeoFenceLocationChange>.broadcast();
  late final StreamSubscription<({GeoPosition position, GeoPositionEventSource source})> _positionSubscription;

  Stream<GeoFenceLocationChange> get locationChanges => _locationChanges.stream;

  List<LocationEntry> _activeLocations = <LocationEntry>[];
  final Set<String> _insideLocationIds = <String>{};
  final Set<String> _suppressedLocationIds = <String>{};
  final Set<String> _processingLocationIds = <String>{};
  final Map<String, DateTime> _lastTriggeredAt = <String, DateTime>{};
  final Map<String, _PendingEntry> _pendingEntries = <String, _PendingEntry>{};

  Future<void>? _geoHistoryRestoreFuture;
  bool _geoHistoryRestored = false;
  bool _loggedLocationsOnFirstFix = false;
  GeoPosition? _currentPosition;
  GeoPosition? _lastPosition;
  GeoPositionEventSource? _currentPositionSource;
  LocationEntry? _pendingNewlyRegisteredLocation;
  bool _wifiDisconnected = false;
  String? _currentWifiSsid;
  bool _isStarted = false;

  Future<void> start() async {
    await stop();
    if (!iApp.settings.geoLocationEnabled) return;

    await resync();
    _isStarted = true;
    await geoLocation.start();
    talker.info('GeoFence started with ${_activeLocations.length} active target(s).');
  }

  Future<void> stop() async {
    _isStarted = false;
    _insideLocationIds.clear();
    _suppressedLocationIds.clear();
    _processingLocationIds.clear();
    _pendingEntries.clear();
    _pendingNewlyRegisteredLocation = null;
    _geoHistoryRestored = false;
    _geoHistoryRestoreFuture = null;
    _loggedLocationsOnFirstFix = false;
    await geoLocation.stop();
  }

  Future<void> dispose() async {
    await stop();
    await _positionSubscription.cancel();
    await geoLocation.dispose();
    await _locationChanges.close();
  }

  Future<void> resync({LocationEntry? newlyRegisteredLocation}) async {
    if (!iApp.settings.geoLocationEnabled) return;

    final locations = await iApp.dbGetEntries<LocationEntry>();
    final active = <LocationEntry>[];
    for (final location in locations) {
      if (location.exitRadiusMeters < location.enterRadiusMeters + 50) {
        // TODO: magic number
        talker.warning(
          'Ignored invalid geofence ${location.name}: '
          'exit radius must be enter radius + at least 50m.',
        );
        continue;
      }
      active.add(location);
    }
    _activeLocations = active;

    final validIds = _activeLocations.map((location) => location.id).toSet();
    _insideLocationIds.retainWhere(validIds.contains);
    _suppressedLocationIds.retainWhere(validIds.contains);
    _pendingEntries.removeWhere((id, _) => !validIds.contains(id));

    await _restoreGeoHistoryOnce();

    final currentPosition = _currentPosition;
    if (currentPosition == null) {
      if (newlyRegisteredLocation != null) {
        _pendingNewlyRegisteredLocation = newlyRegisteredLocation;
      }
      unawaited(_probePosition('Geofence resync position probe'));
    } else {
      _seedInsideFromPosition(currentPosition, exclude: newlyRegisteredLocation);
      if (newlyRegisteredLocation != null) {
        await _handleLocationRegistered(newlyRegisteredLocation, preFetchedPosition: currentPosition);
      }
    }

    _updateTrackingMode(currentPosition);
  }

  void _seedInsideFromPosition(GeoPosition position, {LocationEntry? exclude}) {
    if (_insideLocationIds.isNotEmpty) return;
    for (final location in _activeLocations) {
      if (exclude != null && location.id == exclude.id) continue;
      if (_distanceTo(position, location) <= location.enterRadiusMeters) {
        _insideLocationIds.add(location.id);
      }
    }
  }

  Future<void> _probePosition(String label) async {
    try {
      await geoLocation.getCurrentPosition(source: GeoPositionEventSource.geoFence);
    } catch (error) {
      talker.warning('$label failed: $error');
    }
  }

  void onConnectivityChanged({required bool hasNetwork, required bool wifiConnected, required String wifiSSID}) {
    final previousSsid = _currentWifiSsid;
    _wifiDisconnected = !hasNetwork || !wifiConnected;
    _currentWifiSsid = _wifiDisconnected ? null : (wifiSSID.isEmpty ? null : wifiSSID);

    if (!_isStarted) return;

    final leftPrivateWifi =
        previousSsid != null &&
        previousSsid != _currentWifiSsid &&
        _activeLocations.any(
          (loc) => _insideLocationIds.contains(loc.id) && _isPrivateWifiLocation(loc) && loc.wifiSsid == previousSsid,
        );

    if (leftPrivateWifi) {
      geoLocation.highFrequencyMode = true;
      unawaited(_probePosition('Post-Wi-Fi-disconnect position check'));
    }
  }

  bool _isPrivateWifiLocation(LocationEntry location) =>
      location.requireWifiVerification &&
      (location.type == 'WORK' || location.type == 'HOME') &&
      location.wifiSsid != null &&
      location.wifiSsid!.isNotEmpty;

  double _hardExitRadius(LocationEntry location) =>
      math.max(location.exitRadiusMeters * 2, location.exitRadiusMeters + _minHardExitMarginMeters);

  double _wakeExitDistance(LocationEntry location) {
    final buffer = math.min(_dwellExitBufferMeters, location.exitRadiusMeters * 0.4);
    return location.exitRadiusMeters - buffer;
  }

  bool _isSettledAtAnchor(GeoPosition position) {
    for (final location in _activeLocations) {
      if (location.type != 'HOME' && location.type != 'WORK') continue;
      if (!_insideLocationIds.contains(location.id)) continue;
      if (_isPrivateWifiLocation(location) && _currentWifiSsid == location.wifiSsid) return true;
      if (_distanceTo(position, location) < _wakeExitDistance(location)) return true;
    }
    return false;
  }

  String _highFrequencyReason(GeoPosition? position) {
    if (_activeLocations.isEmpty || position == null) return 'none';
    if (_isSettledAtAnchor(position)) return 'dwell-anchor';

    final range = iApp.settings.geoLocationHighFrequencyRangeMeters.toDouble();
    final enterThreshold = geoLocation.highFrequencyMode ? range * (1 + _highFrequencyHysteresis) : range;

    for (final location in _activeLocations) {
      final distance = _distanceTo(position, location);
      if (_insideLocationIds.contains(location.id)) {
        if (_isPrivateWifiLocation(location) && _currentWifiSsid == location.wifiSsid) continue;
        final wakeDistance = _wakeExitDistance(location);
        if (distance >= wakeDistance) {
          return 'exit-rim:${location.name}(${distance.toStringAsFixed(1)}m>=${wakeDistance.toStringAsFixed(1)}m)';
        }
        continue;
      }
      if (distance <= enterThreshold) {
        return 'approach:${location.name}(${distance.toStringAsFixed(1)}m<=${enterThreshold.toStringAsFixed(1)}m)';
      }
    }
    return 'none';
  }

  bool _shouldUseHighFrequency(GeoPosition? position) {
    final reason = _highFrequencyReason(position);
    return reason != 'none' && reason != 'dwell-anchor';
  }

  void _updateTrackingMode(GeoPosition? position) {
    geoLocation.highFrequencyMode = _shouldUseHighFrequency(position);
  }

  void _logAllLocationsOnce(GeoPosition position) {
    if (_loggedLocationsOnFirstFix) return;
    _loggedLocationsOnFirstFix = true;
    final lines = _activeLocations
        .map((l) {
          final d = _distanceTo(position, l).toStringAsFixed(1);
          final inside = _insideLocationIds.contains(l.id);
          return '${l.name} [${l.type}] d=${d}m enter=${l.enterRadiusMeters.toStringAsFixed(0)}m '
              'exit=${l.exitRadiusMeters.toStringAsFixed(0)}m wifi=${l.requireWifiVerification}:${l.wifiSsid ?? '-'} '
              'inside=$inside';
        })
        .join('\n');
    talker.info('Active geofences (${_activeLocations.length}):\n$lines');
  }

  void _onPositionEvent(GeoPosition position, GeoPositionEventSource source) {
    _currentPosition = position;
    _currentPositionSource = source;
    _logAllLocationsOnce(position);
    if (!_isStarted) return;
    unawaited(
      _handlePositionChange(position).catchError((Object error, StackTrace stackTrace) {
        talker.reportError('Geofence position handling failed for $source', error, stackTrace);
      }),
    );
    talker.verbose(getCurrenLocationDebugMessage());
  }

  Future<void> _handlePositionChange(GeoPosition position) async {
    await _restoreGeoHistoryOnce();

    final pendingRegistration = _pendingNewlyRegisteredLocation;
    if (pendingRegistration != null) {
      _pendingNewlyRegisteredLocation = null;
      _seedInsideFromPosition(position, exclude: pendingRegistration);
      await _handleLocationRegistered(pendingRegistration, preFetchedPosition: position);
    }

    await _onPositionChange(position);
  }

  Future<void> _restoreGeoHistoryOnce() async {
    if (_geoHistoryRestored) return;

    final restoreFuture = _geoHistoryRestoreFuture ??= _restoreCurrentlyInFromHistory();
    try {
      await restoreFuture;
      _geoHistoryRestored = true;
    } finally {
      if (identical(_geoHistoryRestoreFuture, restoreFuture)) {
        _geoHistoryRestoreFuture = null;
      }
    }
  }

  Future<void> _restoreCurrentlyInFromHistory() async {
    final now = DateTime.now().toUtc();
    final entries = (await iApp.dbGetEntries<TimeEntry>(
      fromMs: now.subtract(_geoHistoryLookback).millisecondsSinceEpoch,
      toMs: now.millisecondsSinceEpoch,
    ))..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final unmatchedGeoIns = {};

    for (final entry in entries) {
      if (entry.actionType != ActionType.geoIn && entry.actionType != ActionType.geoOut) continue;

      final identity = _geoLocationIdentity(entry);
      if (identity == null) continue;

      final locationKey = _geoLocationIdentityKey(identity);
      if (entry.actionType == ActionType.geoIn) {
        unmatchedGeoIns[locationKey] = (entry: entry, identity: identity);
      } else {
        unmatchedGeoIns.remove(locationKey);
      }
    }

    for (final unmatched in unmatchedGeoIns.values) {
      final location = _findActiveLocation(unmatched.identity);
      if (location != null) _insideLocationIds.add(location.id);
    }
  }

  _GeoLocationIdentity? _geoLocationIdentity(TimeEntry entry) {
    if (entry.activityId.isEmpty) return null;

    try {
      final decoded = jsonDecode(entry.activityId);
      if (decoded is Map<String, dynamic>) {
        final id = decoded['id'];
        final name = decoded['name'];
        final identity = (id: id is String ? id : '', name: name is String ? name : '');
        if (identity.id.isNotEmpty || identity.name.isNotEmpty) return identity;
      }
    } on FormatException {
      // Older geofence stamps stored the location name as plain text.
    }
    if (!entry.activityId.startsWith('geo ')) return null;
    var name = entry.activityId.substring('geo '.length);
    if (name.endsWith(' onEnter')) name = name.substring(0, name.length - ' onEnter'.length);
    if (name.endsWith(' onExit')) name = name.substring(0, name.length - ' onExit'.length);
    return name.isEmpty ? null : (id: '', name: name);
  }

  String _geoLocationIdentityKey(_GeoLocationIdentity identity) {
    final location = _findActiveLocation(identity);
    if (location != null) return location.id;
    return identity.id.isNotEmpty ? identity.id : 'name:${identity.name}';
  }

  LocationEntry? _findActiveLocation(_GeoLocationIdentity identity) {
    if (identity.id.isNotEmpty) {
      for (final location in _activeLocations) {
        if (location.id == identity.id) return location;
      }
    }
    if (identity.name.isNotEmpty) {
      for (final location in _activeLocations) {
        if (location.name == identity.name) return location;
      }
    }
    return null;
  }

  Future<void> _handleLocationRegistered(
    LocationEntry newlyRegisteredLocation, {
    GeoPosition? preFetchedPosition,
  }) async {
    LocationEntry? location;
    for (final candidate in _activeLocations) {
      if (candidate.id == newlyRegisteredLocation.id) {
        location = candidate;
        break;
      }
    }
    if (location == null) return;

    final position = preFetchedPosition ?? await geoLocation.getCurrentPosition();
    final distance = _distanceTo(position, location);
    if (distance > location.enterRadiusMeters) return;

    for (final other in _activeLocations) {
      if (other.id == location.id) continue;
      if (_distanceTo(position, other) <= other.enterRadiusMeters) {
        _suppressedLocationIds.add(location.id);
        return;
      }
    }

    await _handleEnter(location, distance, position);
    _updateTrackingMode(position);
  }

  Future<void> _onPositionChange(GeoPosition position) async {
    for (final location in _activeLocations) {
      final locationId = location.id;
      if (_processingLocationIds.contains(locationId)) continue;

      _processingLocationIds.add(locationId);
      try {
        final isInside = _insideLocationIds.contains(locationId);
        final distance = _distanceTo(position, location);

        if (_suppressedLocationIds.contains(locationId)) {
          if (distance > location.exitRadiusMeters) _suppressedLocationIds.remove(locationId);
          continue;
        }

        if (!isInside) {
          if (distance <= location.enterRadiusMeters) {
            await _handleEnterCandidate(location, distance, position);
          } else {
            _pendingEntries.remove(locationId);
          }
        } else if (distance > location.exitRadiusMeters) {
          await _handleExit(location, distance, position);
        }
      } finally {
        _processingLocationIds.remove(locationId);
      }
    }

    _updateTrackingMode(position);
  }

  Future<bool> _ssidMatches(LocationEntry location) async {
    if (!location.requireWifiVerification) return true;
    if (location.wifiSsid == null || location.wifiSsid!.isEmpty) return false;
    return _currentWifiSsid == location.wifiSsid;
  }

  Future<void> _handleEnterCandidate(LocationEntry location, double distance, GeoPosition position) async {
    final nowUtc = DateTime.now().toUtc();
    final pending = _pendingEntries[location.id];

    if (pending == null) {
      if (position.accuracy > _maxDwellAccuracyMeters) {
        talker.info('Geofence enter deferred for ${location.name}: accuracy=${position.accuracy.toStringAsFixed(1)}m.');
        return;
      }
      _pendingEntries[location.id] = (
        position: position,
        firstSeenUtc: nowUtc,
        firstSeenStamp: await getTZDateTimeNow(),
      );
      talker.info('Geofence enter pending dwell for ${location.name} (${distance.toStringAsFixed(1)}m).');
      return;
    }

    if (nowUtc.difference(pending.firstSeenUtc) < _enterDwellDuration) return;
    _pendingEntries.remove(location.id);
    await _handleEnter(location, distance, pending.position, timestampOverride: pending.firstSeenStamp);
  }

  Future<void> _handleEnter(
    LocationEntry location,
    double distance,
    GeoPosition position, {
    tz.TZDateTime? timestampOverride,
  }) async {
    if (!await _ssidMatches(location)) {
      talker.info('Geofence enter ignored for ${location.name}: SSID mismatch (actual=$_currentWifiSsid).');
      return;
    }
    if (await _isCoolingDown(location)) {
      talker.info('Geofence enter ignored for ${location.name}: cooldown active.');
      return;
    }

    _insideLocationIds.add(location.id);
    _lastTriggeredAt[location.id] = DateTime.now().toUtc();
    talker.info('Geofence enter accepted for ${location.name} (${distance.toStringAsFixed(1)}m).');
    await _recordAutomaticStamp(location, isArrival: true, position: position, timestampOverride: timestampOverride);
    _locationChanges.addIfOpen((location: location, type: GeoFenceLocationChangeType.onEnter));
  }

  Future<void> _handleExit(LocationEntry location, double distance, GeoPosition position) async {
    final ssidMatches = await _ssidMatches(location);
    if (_isPrivateWifiLocation(location) && ssidMatches && distance <= _hardExitRadius(location)) {
      talker.info('Geofence exit held for ${location.name}: SSID connected at ${distance.toStringAsFixed(1)}m.');
      return;
    }
    if (await _isCoolingDown(location)) {
      talker.info('Geofence exit ignored for ${location.name}: cooldown active.');
      return;
    }

    _insideLocationIds.remove(location.id);
    _pendingEntries.remove(location.id);
    _lastTriggeredAt[location.id] = DateTime.now().toUtc();
    talker.info('Geofence exit accepted for ${location.name} (${distance.toStringAsFixed(1)}m).');
    await _recordAutomaticStamp(location, isArrival: false, position: position);
    _locationChanges.addIfOpen((location: location, type: GeoFenceLocationChangeType.onExit));
  }

  Future<bool> _isCoolingDown(LocationEntry location) async {
    final localTimestamp = _lastTriggeredAt[location.id];
    if (localTimestamp != null && DateTime.now().toUtc().difference(localTimestamp) < _geofenceCooldown) return true;

    final nowLocal = DateTime.now();
    final entries = await iApp.dbGetEntries<TimeEntry>(
      fromMs: nowLocal.subtract(_geofenceCooldown).millisecondsSinceEpoch,
      toMs: nowLocal.millisecondsSinceEpoch,
    );
    for (final entry in entries) {
      if (entry.actionType != ActionType.geoIn && entry.actionType != ActionType.geoOut) continue;
      final identity = _geoLocationIdentity(entry);
      if (identity != null && _geoLocationIdentityKey(identity) == location.id) return true;
    }
    return false;
  }

  // writing location change to db.
  Future<void> _recordAutomaticStamp(
    LocationEntry location, {
    required bool isArrival,
    required GeoPosition position,
    tz.TZDateTime? timestampOverride,
  }) async {
    final description = 'geo ${location.name} ${isArrival ? 'onEnter' : 'onExit'}';
    final activityId = jsonEncode(<String, dynamic>{
      'id': location.id,
      'name': location.name,
      'latitude': position.latitude,
      'longitude': position.longitude,
      'altitude': position.altitude,
      'description': description,
    });
    await iApp.dbAdd<TimeEntry>(
      TimeEntry(
        actionType: isArrival ? ActionType.geoIn : ActionType.geoOut,
        activityId: activityId,
        timestamp: timestampOverride ?? await getTZDateTimeNow(),
      ),
    );
    talker.service('Automatic timestamp: $description');
  }

  double _distanceTo(GeoPosition pos, LocationEntry target) =>
      geoLocation.distanceBetween(pos.latitude, pos.longitude, target.latitude, target.longitude);

  String getCurrenLocationDebugMessage() {
    final lastPos = _lastPosition;
    final pos = _currentPosition;
    if (pos == null) return '';
    final hf = GeoBackgroundService().gpsHighFrequencyMode;
    final mode = hf == null ? 'Unknown' : (hf ? 'NEAR (GPS)' : 'FAR (saver)');
    final src = _currentPositionSource?.name ?? '';
    final nameById = <String, String>{for (final l in _activeLocations) l.id: l.name};
    final inside = _activeLocations
        .where((l) => _insideLocationIds.contains(l.id))
        .map((l) => '${l.name}: ${_distanceTo(pos, l).toStringAsFixed(1)}m')
        .join(', ');
    final pending = _pendingEntries.keys.map((id) => nameById[id] ?? id).join(', ');
    final lastPosStr = (lastPos != null) ? '${geoLocation.distanceBetween(lastPos.latitude, lastPos.longitude, pos.latitude, pos.longitude).toStringAsFixed(1)}m' : 'N/A';
    _lastPosition = pos;

    // final String lastGeoEntryStr = '';//(_latestGeoEntry != null) ? '' : '';
    // final insideLocations = _activeLocations.where((location) => _insideLocationIds.contains(location.id));
    // final insideLocationNames = insideLocations.map((location) => location.name).join(', ');
    // final insideLocationDistance = insideLocations
    //     .map((location) => '${location.name}: ${_distanceTo(pos, location).toStringAsFixed(1)}m');

    return 'mode=$mode | src=$src | (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}) '
        'acc=${pos.accuracy.toStringAsFixed(1)}m\n'
        'inside=[$inside] | pending=[$pending]\n'
        'distance to last position: $lastPosStr\n'
        // 'lastGeoEntry: $lastGeoEntryStr\n'
        // 'activeLocations: ${_activeLocations.map((loc) => loc.name).join(', ')}\n'
        // 'insideLocationIds: ${_insideLocationIds.join(', ')}\n'
        // 'insideLocationNames: $insideLocationNames\n'
        'highFrequencyReason: ${_highFrequencyReason(pos)}\n'
        'suppressedLocationIds: ${_suppressedLocationIds.join(', ')}\n'
        'processingLocationIds: ${_processingLocationIds.join(', ')}';
  }
}
