import 'dart:convert';

String resolveLocationName(String activityId, Map<String, String> locationNameById) {
  if (activityId.isEmpty) return '';

  try {
    final decoded = jsonDecode(activityId);
    if (decoded is Map<String, dynamic>) {
      final id = decoded['id'];
      if (id is String && id.isNotEmpty) {
        final currentName = locationNameById[id];
        if (currentName != null && currentName.trim().isNotEmpty) return currentName;
      }

      final storedName = decoded['name'];
      if (storedName is String && storedName.trim().isNotEmpty) return storedName;
    }
  } on FormatException {
    // Older geofence entries stored a readable description instead of JSON.
  }

  const prefix = 'geo ';
  if (activityId.startsWith(prefix)) {
    var name = activityId.substring(prefix.length);
    for (final suffix in [' onEnter', ' onExit']) {
      if (name.endsWith(suffix)) {
        name = name.substring(0, name.length - suffix.length);
        break;
      }
    }
    return name;
  }

  return activityId;
}
