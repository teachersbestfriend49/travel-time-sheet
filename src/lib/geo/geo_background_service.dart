import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_geolocation/device_geolocation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:path/path.dart' as p;
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import '../app_settings.dart';
import '../app_talker.dart';
import '../app_tz_date_time.dart';
import '../connectivity_monitor.dart';
import '../db/db_description.dart';
import '../db_entries/db_entry.dart';
import '../db_entries/location_entry.dart';
import '../db_entries/time_entry.dart';
import '../inc/i_time_app.dart';
import '../l10n/app_caption.dart' as cap;
import '../platform/platform.dart';
import '../util.dart' show Util;
import '../util/util_path.dart';
import 'geo_fence.dart';
import 'geo_fence_location_change.dart';
import 'geo_location.dart';
import 'i_geo.dart';
import 'talker_file_observer.dart';

/*
• UI → Background (Commands):
	• Sender (UI): Calls FlutterBackgroundService().invoke('eventName', payload).
	• Receiver (Background): Listens via service.on('eventName').listen(...) inside onBackgroundStart.
	• Used in your app for: 'resync', 'triggerManualPosition', 'triggerDummyStamp', and 'stopService'.
• Background → UI (Updates & Logs):
	• Sender (Background): Calls service.invoke('eventName', payload) inside onBackgroundStart.
	• Receiver (UI): Listens via FlutterBackgroundService().on('eventName').listen(...) registered in _attachMobileListeners().
	• Used in your app for: 'talkerLog' (live logs), 'positionUpdate
*/

typedef GeoDebugEvent = ({double latitude, double longitude, double accuracy, GeoPositionEventSource source});

const String _locationDbType = 'LocationEntry';

@pragma('vm:entry-point')
Future<bool> onIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}

/// using _HeadlessTimeApp as iApp interface
@pragma('vm:entry-point')
Future<void> onBackgroundStart(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();

  // Sofortige Rückmeldung an die UI, noch bevor Plugins/Dateien geladen werden
  service.invoke('talkerLog', {'message': 'Background isolate entry point reached.', 'level': 'info'});

  try {
    tz_data.initializeTimeZones();
    await AppSettings.init();

    final fileObserver = await FileTalkerObserver.create(fileName: 'geo_background.log');
    talker.configure(observer: BackgroundTalkerObserver(service, fileObserver));
    talker.info('Background isolate initialized.');

    final headlessApp = _HeadlessTimeApp(service: service);
    final geoLocation = GeoLocation(headlessApp, manageForegroundNotification: false);
    final geoFence = GeoFence(headlessApp, geoLocation);
    final locationChangesSub = geoFence.locationChanges.listen(
      (event) => service.invoke('locationChange', event.toMap()),
    );
    headlessApp.connectivityHandler = geoFence.onConnectivityChanged;

    final connectivity = Connectivity();
    Future<void> updateConnectivity(List<ConnectivityResult> results) async {
      final hasNetwork = results.any((result) => result != ConnectivityResult.none);
      final wifiConnected = results.contains(ConnectivityResult.wifi);
      final wifiSSID = wifiConnected ? await ConnectivityMonitor.getWifiSsid() ?? '' : '';
      headlessApp.onConnectivityChanged(hasNetwork: hasNetwork, wifiConnected: wifiConnected, wifiSSID: wifiSSID);
    }

    final connectivitySubscription = connectivity.onConnectivityChanged.listen(
      (results) => unawaited(
        updateConnectivity(
          results,
        ).catchError((Object e, StackTrace st) => talker.reportError('Background connectivity update failed', e, st)),
      ),
      onError: (Object e, StackTrace st) => talker.reportError('Background connectivity stream failed', e, st),
    );
    unawaited(
      connectivity
          .checkConnectivity()
          .then(updateConnectivity)
          .catchError(
            (Object e, StackTrace st) => talker.reportError('Initial background connectivity check failed', e, st),
          ),
    );

    service.on('connectivityChanged').listen((event) {
      if (event == null) return;
      headlessApp.onConnectivityChanged(
        hasNetwork: event['hasNetwork'] as bool? ?? false,
        wifiConnected: event['wifiConnected'] as bool? ?? false,
        wifiSSID: event['wifiSSID'] as String? ?? '',
      );
    });

    service.on('settingsChanged').listen((event) {
      if (event == null) return;
      final name = event['change'] as String?;
      final change = SettingsChange.values.where((c) => c.name == name).firstOrNull;
      if (change == null) return;
      unawaited(
        () async {
          await headlessApp.onSettingsChanged(change);
          if (change == SettingsChange.automaticStampingEnabled ||
              change == SettingsChange.geoLocationEnabled ||
              change == SettingsChange.geoLocationIntervals ||
              change == SettingsChange.geoLocationHighFrequencyRange) {
            if (headlessApp.settings.geoLocationEnabled && headlessApp.settings.automaticStampingEnabled) {
              await geoFence.start();
            } else {
              await geoFence.stop();
            }
          }
        }().catchError((Object e, StackTrace st) => talker.reportError('Background settings update failed', e, st)),
      );
    });

    final positionSub = geoLocation.positionStream.listen((event) {
      service.invoke('positionUpdate', {
        'position': event.position.toJson(),
        'source': event.source.name,
        'highFrequencyMode': geoLocation.highFrequencyMode,
      });
    });

    service.on('resync').listen((_) => unawaited(geoFence.resync()));
    service.on('dbChanged').listen((event) {
      if (event?['dbType'] != _locationDbType) return;
      unawaited(
        geoFence.resync().catchError(
          (Object error, StackTrace stackTrace) =>
              talker.reportError('Background location list refresh failed', error, stackTrace),
        ),
      );
    });
    service.on('triggerManualPosition').listen((_) {
      unawaited(
        geoLocation.getCurrentPosition(source: GeoPositionEventSource.button).catchError((Object e, StackTrace st) {
          talker.reportError('Background manual position failed', e, st);
          return geoLocation.getCurrentPosition();
        }),
      );
    });
    service.on('triggerDummyStamp').listen((_) async {
      talker.info('Background received triggerDummyStamp command.');
      await headlessApp.dbAdd<TimeEntry>(
        TimeEntry(
          actionType: ActionType.geoIn,
          activityId: '{"name":"TestOffice","description":"geo TestOffice onEnter (Background Dummy)"}',
          timestamp: await getTZDateTimeNow(),
        ),
      );
    });
    service.on('stopService').listen((_) async {
      await positionSub.cancel();
      await locationChangesSub.cancel();
      await connectivitySubscription.cancel();
      await geoFence.dispose();
      await service.stopSelf();
    });

    await geoFence.start();
  } catch (error, stackTrace) {
    service.invoke('talkerLog', {'message': 'Background isolate fatal error: $error\n$stackTrace', 'level': 'error'});
  }
}

class GeoBackgroundService {
  GeoBackgroundService._();

  static final GeoBackgroundService instance = GeoBackgroundService._();

  factory GeoBackgroundService() => instance;

  final StreamController<GeoDebugEvent> _uiPositionController = StreamController<GeoDebugEvent>.broadcast();
  final StreamController<({GeoPosition position, GeoPositionEventSource source})> _uiGeoPositionController =
      StreamController<({GeoPosition position, GeoPositionEventSource source})>.broadcast();
  final StreamController<TimeEntry> _uiTimeEntryController = StreamController<TimeEntry>.broadcast();
  final StreamController<GeoFenceLocationChange> _uiLocationChangeController =
      StreamController<GeoFenceLocationChange>.broadcast();
  ({GeoPosition position, GeoPositionEventSource source})? _lastPositionEvent;
  bool? _backgroundHighFrequencyMode;

  Stream<GeoDebugEvent> get debugPositionStream => _uiPositionController.stream;
  Stream<({GeoPosition position, GeoPositionEventSource source})> get positionStream => _uiGeoPositionController.stream;
  Stream<TimeEntry> get backgroundTimeEntryStream => _uiTimeEntryController.stream;
  Stream<GeoFenceLocationChange> get locationChangeStream => _uiLocationChangeController.stream;
  ({GeoPosition position, GeoPositionEventSource source})? get lastPositionEvent => _lastPositionEvent;
  bool? get gpsHighFrequencyMode => _backgroundHighFrequencyMode ?? _geoLocation?.highFrequencyMode;

  GeoFence? _geoFence;
  IGeoLocation? _geoLocation;
  StreamSubscription<({GeoPosition position, GeoPositionEventSource source})>? _positionSubscription;
  StreamSubscription<GeoFenceLocationChange>? _geoFenceLocationSubscription;
  bool _listenersAttached = false;
  ({bool hasNetwork, bool wifiConnected, String wifiSSID})? _lastConnectivity;

  bool get isMobileBackgroundSupported => false;
  //      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> initialize({required ITimeAppBackground iApp}) async {
    talker.info('Initializing GeoBackgroundService (mobile=$isMobileBackgroundSupported)...');
    tz_data.initializeTimeZones();

    final uiFileObserver = await FileTalkerObserver.create(fileName: 'geo_ui.log');
    if (uiFileObserver != null) {
      //await uiFileObserver.restoreToTalker(talker); // TODO: remove to restore talker entries
      talker.configure(observer: uiFileObserver);
    }

    await _positionSubscription?.cancel();
    _geoLocation = GeoLocation(iApp, manageForegroundNotification: false);
    _positionSubscription = _geoLocation!.positionStream.listen(_publishPosition);

    if (isMobileBackgroundSupported) {
      final bgFileObserver = await FileTalkerObserver.create(fileName: 'geo_background.log');
      //await bgFileObserver?.restoreToTalker(talker); // TODO: remove to restore talker entries
      await _configureMobileService();
    } else {
      _geoFence = GeoFence(iApp, _geoLocation!);
      _geoFenceLocationSubscription = _geoFence!.locationChanges.listen(_uiLocationChangeController.add);
    }
  }

  void _attachMobileListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;

    final service = FlutterBackgroundService();
    service.on('talkerLog').listen((event) {
      if (event == null) return;
      final message = '[BG] ${event['message']}';
      event['level'] == 'error' ? talker.error(message) : talker.info(message);
    });

    service.on('positionUpdate').listen((event) {
      if (event == null) return;
      final sourceName = event['source'] as String? ?? GeoPositionEventSource.geolocatorStream.name;
      final source = GeoPositionEventSource.values.firstWhere(
        (e) => e.name == sourceName,
        orElse: () => GeoPositionEventSource.geolocatorStream,
      );
      _backgroundHighFrequencyMode = event['highFrequencyMode'] as bool?;
      _publishPosition((position: GeoPosition.fromMap(event['position']), source: source));
    });

    service.on('dbEntryAdded').listen((event) {
      if (event == null) return;
      final entry = _deserializeTimeEntry(event);
      if (entry != null) _uiTimeEntryController.add(entry);
    });

    service.on('locationChange').listen((event) {
      if (event == null) return;
      try {
        _uiLocationChangeController.add(geoFenceLocationChangeFromMap(event));
      } catch (error, stackTrace) {
        talker.reportError('Failed to deserialize background geofence location change', error, stackTrace);
      }
    });
  }

  void _publishPosition(({GeoPosition position, GeoPositionEventSource source}) event) {
    _lastPositionEvent = event;
    _uiGeoPositionController.add(event);
    _uiPositionController.add((
      latitude: event.position.latitude,
      longitude: event.position.longitude,
      accuracy: event.position.accuracy,
      source: event.source,
    ));
  }

  Future<void> _configureMobileService() async {
    final service = FlutterBackgroundService();
    _attachMobileListeners();
    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: onBackgroundStart,
        autoStart: false,
        autoStartOnBoot: AppSettings.geoLocationEnabled,
        isForegroundMode: true,
        initialNotificationTitle: 'Location Service Running',
        initialNotificationContent: 'Tracking location for automatic time stamps',
        foregroundServiceNotificationId: 888,
        foregroundServiceTypes: [AndroidForegroundType.location],
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
        onForeground: onBackgroundStart,
        onBackground: onIosBackground,
      ),
    );
  }

  TimeEntry? _deserializeTimeEntry(Map<String, dynamic> map) {
    try {
      final tzName = map['timezone'] as String? ?? 'UTC';
      tz.Location location;
      try {
        location = tz.getLocation(tzName);
      } catch (_) {
        location = tz.local;
      }
      final timestamp = tz.TZDateTime.fromMillisecondsSinceEpoch(location, map['timestampMs'] as int);
      return TimeEntry(
        id: map['id'] as String? ?? '',
        deviceId: map['deviceId'] as String? ?? '',
        activityId: map['activityId'] as String? ?? '',
        timestamp: timestamp,
        actionType: ActionType.fromValue(map['actionType'] as int),
        deleted: map['deleted'] as bool? ?? false,
        writePending: map['writePending'] as bool? ?? true,
        updatedAtMs: map['updatedAtMs'] as int? ?? 0,
      );
    } catch (error, stackTrace) {
      talker.reportError('Failed to deserialize background TimeEntry', error, stackTrace);
      return null;
    }
  }

  Future<void> start() async {
    if (!AppSettings.geoLocationEnabled) {
      talker.warning('GeoBackgroundService().start() aborted: geoLocationEnabled is false.');
      return;
    }
    if (isMobileBackgroundSupported) {
      await GeoLocation.requestAllPermissions();
      final service = FlutterBackgroundService();
      if (!(await service.isRunning())) {
        await service.startService();
      } else {
        service.invoke('resync');
      }
      final connectivity = _lastConnectivity;
      if (connectivity != null) {
        service.invoke('connectivityChanged', {
          'hasNetwork': connectivity.hasNetwork,
          'wifiConnected': connectivity.wifiConnected,
          'wifiSSID': connectivity.wifiSSID,
        });
      }
    } else {
      await _geoFence?.start();
    }
  }

  Future<void> stop() async {
    isMobileBackgroundSupported ? FlutterBackgroundService().invoke('stopService') : await _geoFence?.stop();
  }

  Future<void> requestResync() async {
    isMobileBackgroundSupported ? FlutterBackgroundService().invoke('resync') : await _geoFence?.resync();
  }

  void notifyDatabaseChanged(DbEntry entry) {
    if (isMobileBackgroundSupported) {
      FlutterBackgroundService().invoke('dbChanged', {'dbType': entry.runtimeType.toString()});
    }
  }

  Future<void> resyncAutoStampLocations({LocationEntry? newlyRegisteredLocation}) async {
    if (!AppSettings.geoLocationEnabled || !AppSettings.automaticStampingEnabled) return;
    isMobileBackgroundSupported
        ? FlutterBackgroundService().invoke('resync')
        : await _geoFence?.resync(newlyRegisteredLocation: newlyRegisteredLocation);
  }

  Future<GeoPosition> getCurrentPosition({GeoPositionEventSource? source}) =>
      _requiredGeoLocation.getCurrentPosition(source: source);

  Future<bool> isLocationServiceEnabled() => _requiredGeoLocation.isLocationServiceEnabled();

  void onConnectivityChanged({required bool hasNetwork, required bool wifiConnected, required String wifiSSID}) {
    _lastConnectivity = (hasNetwork: hasNetwork, wifiConnected: wifiConnected, wifiSSID: wifiSSID);
    _geoFence?.onConnectivityChanged(hasNetwork: hasNetwork, wifiConnected: wifiConnected, wifiSSID: wifiSSID);
    if (isMobileBackgroundSupported) {
      FlutterBackgroundService().invoke('connectivityChanged', {
        'hasNetwork': hasNetwork,
        'wifiConnected': wifiConnected,
        'wifiSSID': wifiSSID,
      });
    }
  }

  void onSettingsChanged(SettingsChange change) {
    if (isMobileBackgroundSupported) {
      FlutterBackgroundService().invoke('settingsChanged', {'change': change.name});
    }
  }

  Future<void> dispose() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    await _geoFenceLocationSubscription?.cancel();
    _geoFenceLocationSubscription = null;
    final geoFence = _geoFence;
    final geoLocation = _geoLocation;
    _geoFence = null;
    _geoLocation = null;
    geoFence != null ? await geoFence.dispose() : await geoLocation?.dispose();
  }

  IGeoLocation get _requiredGeoLocation {
    final geoLocation = _geoLocation;
    if (geoLocation == null) throw StateError('GeoBackgroundService is not initialized.');
    return geoLocation;
  }

  Future<void> triggerManualPosition() async {
    if (isMobileBackgroundSupported) {
      final service = FlutterBackgroundService();
      if (await service.isRunning()) service.invoke('triggerManualPosition');
    } else {
      await _geoLocation?.getCurrentPosition(source: GeoPositionEventSource.button);
    }
  }

  Future<void> triggerDummyStamp(ITimeApp iApp) async {
    if (isMobileBackgroundSupported) {
      final service = FlutterBackgroundService();
      if (await service.isRunning()) service.invoke('triggerDummyStamp');
    } else {
      await iApp.dbAdd<TimeEntry>(
        TimeEntry(
          actionType: ActionType.geoIn,
          activityId: '{"name":"TestOffice","description":"geo TestOffice onEnter (Desktop Dummy)"}',
          timestamp: await getTZDateTimeNow(),
        ),
      );
    }
  }

  double distanceBetween(double lat1, double lon1, double lat2, double lon2) =>
      DeviceGeolocation.distanceBetween(lat1, lon1, lat2, lon2);

  String getCurrenLocationDebugMessage() {
    final geoFence = _geoFence;
    return (geoFence != null) ? geoFence.getCurrenLocationDebugMessage() : 'No active geo fence';
  }
}

/// Service running Geo services
class _HeadlessTimeApp implements ITimeAppBackground {
  _HeadlessTimeApp({this.service});

  final ServiceInstance? service;
  void Function({required bool hasNetwork, required bool wifiConnected, required String wifiSSID})?
  _connectivityChanged;

  @override
  IReadOnlyAppSettings get settings => AppSettings.readOnly;

  set connectivityHandler(
    void Function({required bool hasNetwork, required bool wifiConnected, required String wifiSSID}) callback,
  ) => _connectivityChanged = callback;

  void onConnectivityChanged({required bool hasNetwork, required bool wifiConnected, required String wifiSSID}) =>
      _connectivityChanged?.call(hasNetwork: hasNetwork, wifiConnected: wifiConnected, wifiSSID: wifiSSID);

  Future<void> onSettingsChanged(SettingsChange change) => AppSettings.refreshFromStore(change);

  Future<dynamic> _openLocalDatabase() async {
    final directory = await UtilPath.getDir();
    final dbPath = p.join(directory.path, cap.defaultDatabaseFileName);
    if (!await File(dbPath).exists()) {
      return null;
    }

    return await openLocalDatabase(dbPath);
  }

  @override
  Future<List<T>> dbGetEntries<T extends DbEntry>({
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
    bool? addressMissing,
    tz.TZDateTime? date,
    Duration? revTimeStamp,
    Duration? revTrip,
  }) async {
    final isLocationEntry = T == LocationEntry;
    final isTimeEntry = T == TimeEntry;
    if (!isLocationEntry && !isTimeEntry) return <T>[];

    if (isTimeEntry) {
      if (date != null) {
        if (fromMs != null || toMs != null) throw ArgumentError('Date and time range are mutually exclusive.');
        fromMs = tz.TZDateTime(date.location, date.year, date.month, date.day).millisecondsSinceEpoch;
        toMs = tz.TZDateTime(date.location, date.year, date.month, date.day + 1).millisecondsSinceEpoch;
      }
      if (revTimeStamp != null) {
        if (revTimeStampMs != null) throw ArgumentError('Rev timestamp and rev timestamp ms are mutually exclusive.');
        revTimeStampMs = revTimeStamp.inMilliseconds;
      }
      if (revTrip != null) {
        if (revTripMs != null) throw ArgumentError('Rev trip and rev trip ms are mutually exclusive.');
        revTripMs = revTrip.inMilliseconds;
      }
    }

    try {
      final db = await _openLocalDatabase();
      if (db == null) {
        return <T>[];
      }

      try {
        final tableName = isLocationEntry ? tableNameLocation : tableNameTime;
        final tables = await db.select("SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?", [tableName]);
        if (tables.isEmpty) return <T>[];

        final conditions = <String>['deleted = ?'];
        final arguments = <Object?>[0];
        if (isLocationEntry && addressMissing != null) {
          conditions.add(addressMissing ? 'address IS NULL' : 'address IS NOT NULL');
        } else if (isTimeEntry) {
          if (fromMs != null) {
            conditions.add('timestamp_ms >= ?');
            arguments.add(BigInt.from(fromMs));
          }
          if (toMs != null) {
            conditions.add('timestamp_ms < ?');
            arguments.add(BigInt.from(toMs));
          }
        }

        final ordering = isLocationEntry ? 'name ASC' : 'timestamp_ms ASC';
        final rows = await db.select(
          'SELECT * FROM $tableName WHERE ${conditions.join(' AND ')} ORDER BY $ordering',
          arguments,
        );
        if (isLocationEntry) return LocationEntry.fromSQLiteListOfMaps(rows).cast<T>();

        final entries = TimeEntry.fromSQLiteListOfMaps(rows);
        var addedCarryOver = false;
        if (revTimeStampMs != null && revTimeStampMs > 0 && fromMs != null) {
          final stampTypes = [
            ActionType.checkIn.value,
            ActionType.checkOut.value,
            ActionType.breakStart.value,
            ActionType.breakEnd.value,
          ];
          final carryRows = await db.select(
            'SELECT * FROM $tableName WHERE action_type IN (?, ?, ?, ?) AND timestamp_ms >= ? AND timestamp_ms < ? AND deleted = 0 ORDER BY timestamp_ms DESC LIMIT 1',
            [...stampTypes, BigInt.from(fromMs - revTimeStampMs), BigInt.from(fromMs)],
          );
          if (carryRows.isNotEmpty) {
            entries.add(TimeEntry.fromSQLiteListOfMaps([carryRows.first]).first);
            addedCarryOver = true;
          }
        }
        if (revTripMs != null && revTripMs > 0 && fromMs != null) {
          final carryRows = await db.select(
            'SELECT * FROM $tableName WHERE action_type IN (?, ?) AND timestamp_ms >= ? AND timestamp_ms < ? AND deleted = 0 ORDER BY timestamp_ms DESC LIMIT 1',
            [
              ActionType.tripStart.value,
              ActionType.tripEnd.value,
              BigInt.from(fromMs - revTripMs),
              BigInt.from(fromMs),
            ],
          );
          if (carryRows.isNotEmpty && carryRows.first['action_type'] == ActionType.tripStart.value) {
            entries.add(TimeEntry.fromSQLiteListOfMaps([carryRows.first]).first);
            addedCarryOver = true;
          }
        }
        if (addedCarryOver) entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        return entries.cast<T>();
      } finally {
        await db.close();
      }
    } catch (error, stackTrace) {
      talker.reportError('Headless local database read failed', error, stackTrace);
      return <T>[];
    }
  }

  @override
  Future<void> dbAdd<T extends DbEntry>(T entry) async {
    if (entry is! TimeEntry) throw UnsupportedError('Headless DB write is not supported for $T.');

    final db = await _openLocalDatabase();
    if (db == null) {
      return;
    }

    try {
      final tables = await db.select("SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?", [
        tableNameTime,
      ]);
      if (tables.isEmpty) {
        talker.warning('Headless DB write skipped: local time-entry table does not exist.');
        return;
      }

      final rows = await db.select(
        'INSERT INTO $tableNameTime (id, write_pending, updated_at, timestamp_ms, timezone, device_id, activity_id, action_type, deleted) VALUES (?, 1, ?, ?, ?, ?, ?, ?, 0) RETURNING *',
        [
          // The following entries in TimeEntry are not valid.
          // .id (uuid)
          // .deviceId / deviceName
          Util.generateUuid(),
          BigInt.from(DateTime.now().toUtc().millisecondsSinceEpoch),
          BigInt.from(entry.timestamp.millisecondsSinceEpoch),
          entry.timestamp.location.name,
          AppSettings.deviceName,
          entry.activityId,
          entry.actionType.value,
        ],
      );
      if (rows.isEmpty) throw StateError('Headless DB insert returned no time entry.');

      final added = TimeEntry.fromSQLiteListOfMaps(rows).single;
      talker.service('Headless DB write completed: $added');
      service?.invoke('dbEntryAdded', {
        'id': added.id,
        'deviceId': added.deviceId,
        'activityId': added.activityId,
        'timestampMs': added.timestamp.millisecondsSinceEpoch,
        'timezone': added.timestamp.location.name,
        'actionType': added.actionType.value,
        'deleted': added.deleted,
        'writePending': added.writePending,
        'updatedAtMs': added.updatedAtMs,
      });
    } finally {
      await db.close();
    }
  }
}
