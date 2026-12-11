//import 'package:timezone/timezone.dart' as tz;

import 'db_entry.dart';

class LocationEntry extends DbEntry {
  final String name;
  final String? address;
  final String type;
  final double latitude;
  final double longitude;
  final double enterRadiusMeters;
  final double exitRadiusMeters;
  final String? wifiSsid;
  final bool requireWifiVerification;

  LocationEntry({
    super.id,
    super.deleted,
    super.writePending,
    super.updatedAtMs = 0,
    required this.name,
    this.address,
    required this.type,
    required this.latitude,
    required this.longitude,
    this.enterRadiusMeters = 60,
    this.exitRadiusMeters = 180,
    this.wifiSsid,
    this.requireWifiVerification = true,
  });

  /// Returns a new [LocationEntry] with the specified fields replaced.
  LocationEntry copyWith({
    String? id,
    bool? deleted,
    bool? writePending,
    int? updatedAtMs,
    String? name,
    String? address,
    String? type,
    double? latitude,
    double? longitude,
    double? enterRadiusMeters,
    double? exitRadiusMeters,
    String? wifiSsid,
    bool? requireWifiVerification,
  }) {
    return LocationEntry(
      id: id ?? this.id,
      deleted: deleted ?? this.deleted,
      writePending: writePending ?? this.writePending,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      name: name ?? this.name,
      address: address ?? this.address,
      type: type ?? this.type,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      enterRadiusMeters: enterRadiusMeters ?? this.enterRadiusMeters,
      exitRadiusMeters: exitRadiusMeters ?? this.exitRadiusMeters,
      wifiSsid: wifiSsid ?? this.wifiSsid,
      requireWifiVerification: requireWifiVerification ?? this.requireWifiVerification,
    );
  }

  /// Returns a JSON-serializable representation of this location entry.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'address': address,
    'type': type,
    'latitude': latitude,
    'longitude': longitude,
    'enterRadiusMeters': enterRadiusMeters,
    'exitRadiusMeters': exitRadiusMeters,
    'wifiSsid': wifiSsid,
    'requireWifiVerification': requireWifiVerification,
    'deleted': deleted,
    'write_pending': writePending,
    'updated_at': updatedAtMs,
  };

  /// Deserializes a [LocationEntry] from a JSON map.
  static LocationEntry? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final address = json['address'];
    final type = json['type'];
    final latitude = json['latitude'];
    final longitude = json['longitude'];
    final enterRadiusMeters = json['enterRadiusMeters'];
    final exitRadiusMeters = json['exitRadiusMeters'];
    final wifiSsid = json['wifiSsid'];
    final requireWifiVerification = json['requireWifiVerification'];
    final deleted = json['deleted'];
    final writePending = json['write_pending'];
    final updatedAtMs = json['updated_at'];

    if (id is! String ||
        name is! String ||
        (address != null && address is! String) ||
        type is! String ||
        latitude is! num ||
        longitude is! num ||
        enterRadiusMeters is! num ||
        exitRadiusMeters is! num ||
        (wifiSsid != null && wifiSsid is! String) ||
        requireWifiVerification is! bool ||
        deleted is! bool ||
        writePending is! bool ||
        updatedAtMs is! int ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        !enterRadiusMeters.isFinite ||
        !exitRadiusMeters.isFinite) {
      return null;
    }

    return LocationEntry(
      id: id,
      name: name,
      address: address as String?,
      type: type,
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
      enterRadiusMeters: enterRadiusMeters.toDouble(),
      exitRadiusMeters: exitRadiusMeters.toDouble(),
      wifiSsid: wifiSsid as String?,
      requireWifiVerification: requireWifiVerification,
      deleted: deleted,
      writePending: writePending,
      updatedAtMs: updatedAtMs,
    );
  }

  /// Deserializes a [TimeEntry] from a local SQLite row map (converting integer
  /// flags `0`/`1` to booleans).
  factory LocationEntry.fromSQLite(Map<String, dynamic> map) {
    //    final msSinceEpoch = map['timestamp_ms'] as int;
    //    final storedTimeZoneId = map['timezone'] as String?;
    //    final tz.Location savedLocation = tz.getLocation(storedTimeZoneId!);
    //    final utcDateTime = DateTime.fromMillisecondsSinceEpoch(
    //      msSinceEpoch,
    //      isUtc: true,
    //    );
    //    final tz.TZDateTime timestamp = tz.TZDateTime.from(
    //      utcDateTime,
    //      savedLocation,
    //    );
    return LocationEntry(
      id: map['id'] as String,
      writePending: (map['write_pending'] as int? ?? 1) != 0,
      deleted: (map['deleted'] as int? ?? 0) != 0,
      updatedAtMs: map['updated_at'] as int? ?? 0,
      name: map['name'] as String,
      address: map['address'] as String?,
      type: map['type'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      enterRadiusMeters: (map['enterRadiusMeters'] as num).toDouble(),
      exitRadiusMeters: (map['exitRadiusMeters'] as num).toDouble(),
      wifiSsid: map['wifiSsid'] as String?,
      requireWifiVerification: (map['requireWifiVerification'] as int? ?? 1) != 0,
    );
  }

  /// Deserializes a [LocationEntry] from a remote Supabase row map.
  factory LocationEntry.fromSupabase(Map<String, dynamic> map) {
    // final msSinceEpoch = map['timestamp_ms'] as int;
    // final storedTimeZoneId = map['timezone'] as String?;
    // final tz.Location savedLocation = tz.getLocation(storedTimeZoneId!);
    // final utcDateTime = DateTime.fromMillisecondsSinceEpoch(
    //   msSinceEpoch,
    //   isUtc: true,
    // );
    // final tz.TZDateTime timestamp = tz.TZDateTime.from(
    //   utcDateTime,
    //   savedLocation,
    // );
    final deleted = map['deleted'];
    final enterRadiusMeters = map['enterRadiusMeters'] ?? map['enter_radius_meters'] ?? 60;
    final exitRadiusMeters = map['exitRadiusMeters'] ?? map['exit_radius_meters'] ?? 180;
    final requireWifiVerification = map['requireWifiVerification'] ?? map['require_wifi_verification'] ?? 1;
    return LocationEntry(
      id: map['id'] as String,
      writePending: false,
      updatedAtMs: map['updated_at'] as int? ?? 0,
      deleted: deleted == true || deleted == 1,
      name: map['name'] as String,
      address: map['address'] as String?,
      type: map['type'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      enterRadiusMeters: (enterRadiusMeters as num).toDouble(),
      exitRadiusMeters: (exitRadiusMeters as num).toDouble(),
      wifiSsid: (map['wifiSsid'] ?? map['wifi_ssid']) as String?,
      requireWifiVerification: requireWifiVerification == true || requireWifiVerification == 1,
    );
  }

  @override
  String toString() {
    return 'LocationEntry('
        'id: $id, '
        //        'deviceId: $deviceId, '
        //        'activityId: ${activityId ?? 'null'}, '
        //        'timestamp: ${timestamp.toIso8601String()}, '
        //        'timestampMs: ${timestamp.millisecondsSinceEpoch}, '
        //        'actionType: ${actionType.name} (${actionType.value}), '
        'deleted: $deleted'
        ')';
  }

  static List<LocationEntry> fromSQLiteListOfMaps(List<Map<String, dynamic>> response) {
    if (response.isEmpty) {
      return [];
    }
    return response.map((map) => LocationEntry.fromSQLite(map)).toList();
  }
}
