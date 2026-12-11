import 'dart:convert';

import '../db_entries/location_entry.dart';

class StampLocationJson {
  static const _format = 'timekeeper.stamp_locations';
  static const _version = 1;

  static String encode(List<LocationEntry> locations) {
    final document = <String, Object?>{
      'format': _format,
      'version': _version,
      'locations': locations
          .map(
            (location) => <String, Object?>{
              'name': location.name,
              'address': location.address,
              'type': location.type,
              'latitude': location.latitude,
              'longitude': location.longitude,
              'enterRadiusMeters': location.enterRadiusMeters,
              'exitRadiusMeters': location.exitRadiusMeters,
              'wifiSsid': location.wifiSsid,
              'requireWifiVerification': location.requireWifiVerification,
            },
          )
          .toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(document);
  }

  static List<LocationEntry> decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> || decoded['format'] != _format || decoded['version'] != _version) {
      throw const FormatException('Unsupported stamp locations JSON format.');
    }

    final records = decoded['locations'];
    if (records is! List<dynamic>) {
      throw const FormatException('"locations" must be a JSON array.');
    }

    return records.map(_decodeLocation).toList(growable: false);
  }

  static LocationEntry _decodeLocation(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Each location must be a JSON object.');
    }

    final name = value['name'];
    final address = value['address'];
    final type = value['type'];
    final latitude = value['latitude'];
    final longitude = value['longitude'];
    final enterRadius = value['enterRadiusMeters'];
    final exitRadius = value['exitRadiusMeters'];
    final wifiSsid = value['wifiSsid'];
    final requireWifiVerification = value['requireWifiVerification'];

    if (name is! String ||
        name.trim().isEmpty ||
        (address != null && address is! String) ||
        type is! String ||
        type.trim().isEmpty ||
        latitude is! num ||
        longitude is! num ||
        enterRadius is! num ||
        exitRadius is! num ||
        (wifiSsid != null && wifiSsid is! String) ||
        requireWifiVerification is! bool) {
      throw const FormatException('A location has missing or invalid fields.');
    }

    final latitudeValue = latitude.toDouble();
    final longitudeValue = longitude.toDouble();
    final enterRadiusValue = enterRadius.toDouble();
    final exitRadiusValue = exitRadius.toDouble();
    if (!latitudeValue.isFinite ||
        latitudeValue < -90 ||
        latitudeValue > 90 ||
        !longitudeValue.isFinite ||
        longitudeValue < -180 ||
        longitudeValue > 180 ||
        !enterRadiusValue.isFinite ||
        enterRadiusValue <= 0 ||
        !exitRadiusValue.isFinite ||
        exitRadiusValue < enterRadiusValue + 50) {
      throw const FormatException('A location has invalid coordinates or radii.');
    }

    return LocationEntry(
      name: name.trim(),
      address: address as String?,
      type: type.trim(),
      latitude: latitudeValue,
      longitude: longitudeValue,
      enterRadiusMeters: enterRadiusValue,
      exitRadiusMeters: exitRadiusValue,
      wifiSsid: wifiSsid is String ? wifiSsid : null,
      requireWifiVerification: requireWifiVerification,
    );
  }
}
