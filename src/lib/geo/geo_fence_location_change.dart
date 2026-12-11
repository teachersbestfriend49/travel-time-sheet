import '../db_entries/location_entry.dart';

enum GeoFenceLocationChangeType { onEnter, onExit }

typedef GeoFenceLocationChange = ({LocationEntry location, GeoFenceLocationChangeType type});

extension GeoFenceLocationChangeSerialization on GeoFenceLocationChange {
  Map<String, Object?> toMap() => <String, Object?>{'location': location.toJson(), 'type': type.name};
}

GeoFenceLocationChange geoFenceLocationChangeFromMap(Map<String, dynamic> map) {
  final locationMap = map['location'];
  final typeName = map['type'];
  final type = GeoFenceLocationChangeType.values.where((value) => value.name == typeName).firstOrNull;

  if (locationMap is! Map<String, dynamic> || type == null) {
    throw const FormatException('Invalid geofence location change event.');
  }

  try {
    return (location: LocationEntry.fromSupabase(locationMap), type: type);
  } on TypeError {
    throw const FormatException('Invalid geofence location change event.');
  }
}
