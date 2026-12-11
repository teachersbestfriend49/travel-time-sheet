import 'dart:async';

import 'package:device_geolocation/device_geolocation.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_settings.dart';
import '../app_talker.dart';
import '../inc/i_time_app.dart';
import '../stream_proxy.dart';
import 'i_geo.dart';

const Duration _nearStreamInterval = Duration(seconds: 20);
const Duration _farStreamInterval = Duration(minutes: 2);
const Duration _nearPollInterval = Duration(minutes: 3);
const Duration _farPollInterval = Duration(minutes: 15);
const Duration _currentPositionTimeLimit = Duration(seconds: 15);

const int _nearDistanceFilterMeters = 15;
const int _farDistanceFilterMeters = 100;

class GeoLocation implements IGeoLocation {
  GeoLocation(this.iApp, {this.manageForegroundNotification = true}) {
    _positionChangeSubscription = _proxyPosition.stream.listen(
      (event) => _onPositionEvent(event.position, event.source),
      onError: (Object error, StackTrace stackTrace) {
        talker.reportError('Geolocation position stream failed', error, stackTrace);
      },
    );
  }

  final ITimeAppBackground iApp;

  /// Auf Android übernimmt der Background-Service die Notification, daher dort false.
  final bool manageForegroundNotification;

  final StreamProxy<({GeoPosition position, GeoPositionEventSource source})> _proxyPosition =
      StreamProxy<({GeoPosition position, GeoPositionEventSource source})>();
  late final StreamSubscription<({GeoPosition position, GeoPositionEventSource source})> _positionChangeSubscription;

  Timer? _maxIntervalTimer;
  Timer? _pollTimer;
  DateTime? _lastStreamPositionAt;
  bool _isStarted = false;
  bool _isPolling = false;
  bool _isHighFrequencyMode = false;

  /// Fordert alle notwendigen Berechtigungen im UI-Isolate an,
  /// bevor ein Android 14 Foreground Service gestartet wird.
  static Future<void> requestAllPermissions() async {
    if (kIsWeb) return;
    if (!AppSettings.geoLocationEnabled) {
      throw StateError('Geo Location is disabled in Settings.');
    }

    final serviceEnabled = await DeviceGeolocation.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw StateError('Location services are disabled.');
    }

    var permission = await DeviceGeolocation.checkPermission();
    if (permission == DeviceLocationPermission.denied) {
      permission = await DeviceGeolocation.requestPermission(requestBackground: false);
    }
    if (permission == DeviceLocationPermission.denied || permission == DeviceLocationPermission.deniedForever) {
      throw StateError('Location permission was not granted.');
    }

    if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
      final alwaysStatus = await Permission.locationAlways.request();
      if (!alwaysStatus.isGranted) {
        throw StateError('Background location ("Immer zulassen") was not granted.');
      }
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      final notificationStatus = await Permission.notification.status;
      if (!notificationStatus.isGranted) {
        await Permission.notification.request();
      }
    }
  }

  @override
  Stream<({GeoPosition position, GeoPositionEventSource source})> get positionStream => _proxyPosition.stream;

  @override
  bool get highFrequencyMode => _isHighFrequencyMode;

  @override
  set highFrequencyMode(bool nextHighFrequency) {
    if (nextHighFrequency == _isHighFrequencyMode) return;
    _isHighFrequencyMode = nextHighFrequency;
    if (!_isStarted) return;

    talker.info(
      'Switching geolocation profile to ${_isHighFrequencyMode ? 'NEAR (high accuracy GPS)' : 'FAR (cell/Wi-Fi saver)'}.',
    );
    _connectPositionStream();
    _startPollTimer();
    _scheduleMaxIntervalEvent();
  }

  @override
  Future<void> start() async {
    await stop();
    if (!_isSupported || !iApp.settings.geoLocationEnabled) return;
    await _requestPermissions();

    _isStarted = true;
    _connectPositionStream();
    _scheduleMaxIntervalEvent();
    _startPollTimer();

    talker.info('GeoLocation started in ${_isHighFrequencyMode ? 'NEAR (GPS)' : 'FAR (Cell/Wi-Fi)'} mode.');
  }

  @override
  Future<void> stop() async {
    _isStarted = false;
    _isPolling = false;
    _lastStreamPositionAt = null;
    _maxIntervalTimer?.cancel();
    _maxIntervalTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _proxyPosition.disconnect();
  }

  void _connectPositionStream() {
    final intervalOverrideEnabled = iApp.settings.geoLocationIntervalOverrideEnabled;
    final distanceFilter = intervalOverrideEnabled
        ? iApp.settings.geoLocationMinInterval
        : (_isHighFrequencyMode ? _nearDistanceFilterMeters : _farDistanceFilterMeters);

    _proxyPosition.connect(
      DeviceGeolocation.getPositionStream(
            deviceLocationSettings: _getLocationSettings(
              distanceFilter: distanceFilter,
              enableForegroundService: manageForegroundNotification,
              highAccuracy: _isHighFrequencyMode,
            ),
          )
          .map(
            (position) =>
                (position: GeoPosition.fromDevicePosition(position), source: GeoPositionEventSource.geolocatorStream),
          )
          .handleError((Object error, StackTrace stackTrace) {
            if (_isStarted) {
              talker.reportError('Device geolocation stream error', error, stackTrace);
            }
          }),
    );
  }
  void _startPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!_isStarted) return;

    final interval = _isHighFrequencyMode ? _nearPollInterval : _farPollInterval;
    _pollTimer = Timer(interval, () {
      _pollTimer = null;
      unawaited(_pollPosition());
    });
  }

  Future<void> _pollPosition() async {
    if (!_isStarted || _isPolling) return;
    _isPolling = true;
    try {
      await _requestPositionUpdate(source: GeoPositionEventSource.periodicTimer);
    } catch (error, stackTrace) {
      if (_isStarted) {
        talker.reportError('Geolocation poll failed', error, stackTrace);
      }
    } finally {
      _isPolling = false;
      if (_isStarted) _startPollTimer();
    }
  }

  Future<GeoPosition> _requestPositionUpdate({required GeoPositionEventSource source}) async {
    final startedAt = DateTime.now().toUtc();
    final position = await getCurrentPosition();
    if (!_isStarted) return position;

    final streamAlreadyDelivered =
        _lastStreamPositionAt != null && !_lastStreamPositionAt!.isBefore(startedAt);
    if (!streamAlreadyDelivered) {
      _proxyPosition.add((position: position, source: source));
    }
    return position;
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _positionChangeSubscription.cancel();
    await _proxyPosition.dispose();
  }

  Future<void> _requestPermissions() async {
    final serviceEnabled = await isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw StateError('Location services are disabled.');
    }
    await _ensureLocationPermission(background: true);
  }

  void _onPositionEvent(GeoPosition position, GeoPositionEventSource source) {
    if (source == GeoPositionEventSource.geolocatorStream) {
      _lastStreamPositionAt = DateTime.now().toUtc();
    }
    if (source == GeoPositionEventSource.geolocatorStream || source == GeoPositionEventSource.button) {
      _startPollTimer();
    }
    _scheduleMaxIntervalEvent();
  }

  void _scheduleMaxIntervalEvent() {
    _maxIntervalTimer?.cancel();
    _maxIntervalTimer = null;
    if (!_isStarted || !_isHighFrequencyMode || !iApp.settings.geoLocationIntervalOverrideEnabled) {
      return;
    }

    _maxIntervalTimer = Timer(Duration(seconds: iApp.settings.geoLocationMaxInterval), () {
      _maxIntervalTimer = null;
      unawaited(_emitMaxIntervalPosition());
    });
  }

  Future<void> _emitMaxIntervalPosition() async {
    if (!_isStarted) return;
    try {
      await _requestPositionUpdate(source: GeoPositionEventSource.periodicTimer);
    } catch (error, stackTrace) {
      if (!_isStarted) return;
      talker.reportError('Maximum geolocation interval update failed', error, stackTrace);
      _scheduleMaxIntervalEvent();
    }
  }

  void _ensureGeoLocationEnabled() {
    if (!iApp.settings.geoLocationEnabled) {
      throw StateError('Geo Location is disabled in Settings.');
    }
  }

  DeviceLocationSettings _getLocationSettings({
    int distanceFilter = 0,
    bool enableForegroundService = false,
    bool highAccuracy = true,
    Duration? timeLimit,
  }) {
    final accuracy = highAccuracy ? DeviceLocationAccuracy.high : DeviceLocationAccuracy.medium;
    final interval = highAccuracy ? _nearStreamInterval : _farStreamInterval;

    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: distanceFilter,
        forceLocationManager: false,
        intervalDuration: interval,
        timeLimit: timeLimit,
        foregroundNotificationConfig: enableForegroundService
            ? const ForegroundNotificationConfig(
                notificationText: 'Tracking location for automatic time stamps',
                notificationTitle: 'Location Service Running',
                enableWakeLock: false,
              )
            : null,
      );
    }
    return DeviceLocationSettings(accuracy: accuracy, distanceFilter: distanceFilter, timeLimit: timeLimit);
  }

  Future<void> _ensureLocationPermission({required bool background}) async {
    _ensureGeoLocationEnabled();
    // Im Background-Isolate nur prüfen, niemals Dialoge öffnen (keine Activity vorhanden)
    final permission = await DeviceGeolocation.checkPermission();
    if (permission == DeviceLocationPermission.denied || permission == DeviceLocationPermission.deniedForever) {
      throw StateError('Location permission was not granted.');
    }
    if (background &&
        (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) &&
        permission != DeviceLocationPermission.always) {
      throw StateError('Background location permission was not granted.');
    }
  }

  @override
  Future<bool> isLocationServiceEnabled() => DeviceGeolocation.isLocationServiceEnabled();

  @override
  Future<GeoPosition> getCurrentPosition({GeoPositionEventSource? source}) async {
    await _ensureLocationPermission(background: false);
    final devicePosition = await DeviceGeolocation.getCurrentPosition(
      deviceLocationSettings: _getLocationSettings(
        highAccuracy: _isHighFrequencyMode,
        timeLimit: _currentPositionTimeLimit,
      ),
    );
    final position = GeoPosition.fromDevicePosition(devicePosition);
    if (source != null) {
      _proxyPosition.add((position: position, source: source));
    }
    return position;
  }

  @override
  double distanceBetween(double startLatitude, double startLongitude, double endLatitude, double endLongitude) {
    return DeviceGeolocation.distanceBetween(startLatitude, startLongitude, endLatitude, endLongitude);
  }

  bool get _isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.windows);
}
