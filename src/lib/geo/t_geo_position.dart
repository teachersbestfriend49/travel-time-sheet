import 'package:device_geolocation/device_geolocation.dart';
import 'package:timezone/timezone.dart' as tz;

const int _windowsFileTimeEpochOffsetMs = 11644473600000;

class GeoPosition {
  const GeoPosition({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.accuracy = 0.0,
    this.altitude = 0.0,
    this.altitudeAccuracy = 0.0,
    this.heading = 0.0,
    this.headingAccuracy = 0.0,
    this.speed = 0.0,
    this.speedAccuracy = 0.0,
  });

  final double latitude;
  final double longitude;
  final tz.TZDateTime timestamp;
  final double accuracy;
  final double altitude;
  final double altitudeAccuracy;
  final double heading;
  final double headingAccuracy;
  final double speed;
  final double speedAccuracy;

  factory GeoPosition.fromDevicePosition(DevicePosition pos, {tz.Location? location}) {
    final targetLocation = location ?? tz.local;
    final rawUtcMs = pos.timestamp.toUtc().millisecondsSinceEpoch;
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;

    // Guard against Windows FILETIME (1601) timestamps passed as Unix epoch (1970).
    final fixedUtcMs = (rawUtcMs - nowUtcMs).abs() > const Duration(days: 365 * 200).inMilliseconds
        ? rawUtcMs - _windowsFileTimeEpochOffsetMs
        : rawUtcMs;

    return GeoPosition(
      latitude: pos.latitude,
      longitude: pos.longitude,
      timestamp: tz.TZDateTime.fromMillisecondsSinceEpoch(targetLocation, fixedUtcMs),
      accuracy: pos.accuracy,
      altitude: pos.altitude,
      altitudeAccuracy: pos.altitudeAccuracy,
      heading: pos.heading,
      headingAccuracy: pos.headingAccuracy,
      speed: pos.speed,
      speedAccuracy: pos.speedAccuracy,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'latitude': latitude,
    'longitude': longitude,
    'timestampMs': timestamp.millisecondsSinceEpoch,
    'timezone': timestamp.location.name,
    'accuracy': accuracy,
    'altitude': altitude,
    'altitudeAccuracy': altitudeAccuracy,
    'heading': heading,
    'headingAccuracy': headingAccuracy,
    'speed': speed,
    'speedAccuracy': speedAccuracy,
  };

  factory GeoPosition.fromMap(Map<String, dynamic> map) {
    final tzName = map['timezone'] as String?;
    tz.Location location;
    try {
      location = (tzName != null && tzName.isNotEmpty) ? tz.getLocation(tzName) : tz.local;
    } catch (_) {
      location = tz.local;
    }

    final timestampMs = (map['timestampMs'] ?? map['timestamp']) as int;
    return GeoPosition(
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      timestamp: tz.TZDateTime.fromMillisecondsSinceEpoch(location, timestampMs),
      accuracy: (map['accuracy'] as num?)?.toDouble() ?? 0.0,
      altitude: (map['altitude'] as num?)?.toDouble() ?? 0.0,
      altitudeAccuracy: (map['altitudeAccuracy'] as num?)?.toDouble() ?? 0.0,
      heading: (map['heading'] as num?)?.toDouble() ?? 0.0,
      headingAccuracy: (map['headingAccuracy'] as num?)?.toDouble() ?? 0.0,
      speed: (map['speed'] as num?)?.toDouble() ?? 0.0,
      speedAccuracy: (map['speedAccuracy'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/*
const int _windowsFileTimeEpochOffsetMs = 11644473600000;
const int _windowsEpochSanityThresholdMs = 365 * 200 * 24 * 60 * 60 * 1000;

tz.TZDateTime _normalizePositionTimestamp(DateTime rawTimestamp, {tz.Location? location}) {
  final targetLocation = location ?? tz.local;
  var utcMs = rawTimestamp.toUtc().millisecondsSinceEpoch;

  final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
  if (utcMs - nowUtcMs > _windowsEpochSanityThresholdMs) {
    utcMs -= _windowsFileTimeEpochOffsetMs;
  }

  return tz.TZDateTime.fromMillisecondsSinceEpoch(targetLocation, utcMs);
}
*/
