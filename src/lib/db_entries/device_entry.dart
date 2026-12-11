import 'db_entry.dart';

class DeviceEntry extends DbEntry {
  final String name;

  DeviceEntry({
    required super.id,
    super.deleted = false,
    super.writePending = true,
    super.updatedAtMs = 0,
    required this.name,
  });

  /// Returns a new [DeviceEntry] with the specified fields replaced.
  DeviceEntry copyWith({String? id, bool? deleted, bool? writePending, int? updatedAtMs, String? name}) {
    return DeviceEntry(
      id: id ?? this.id,
      deleted: deleted ?? this.deleted,
      writePending: writePending ?? this.writePending,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      name: name ?? this.name,
    );
  }

  /// Returns a JSON-serializable representation of this device entry.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'deleted': deleted,
    'write_pending': writePending,
    'updated_at': updatedAtMs,
  };

  /// Deserializes a [DeviceEntry] from a JSON map.
  static DeviceEntry? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final deleted = json['deleted'];
    final writePending = json['write_pending'];
    final updatedAtMs = json['updated_at'];

    if (id is! String || name is! String || deleted is! bool || writePending is! bool || updatedAtMs is! int) {
      return null;
    }

    return DeviceEntry(id: id, name: name, deleted: deleted, writePending: writePending, updatedAtMs: updatedAtMs);
  }

  /// Deserializes a [DeviceEntry] from a local SQLite row map.
  factory DeviceEntry.fromSQLite(Map<String, dynamic> map) {
    return DeviceEntry(
      id: map['id'] as String,
      deleted: (map['deleted'] as int? ?? 0) == 1,
      writePending: (map['write_pending'] as int? ?? 0) == 1,
      updatedAtMs: map['updated_at'] as int? ?? 0,
      name: map['name'] as String,
    );
  }

  /// Deserializes a [DeviceEntry] from a remote Supabase row map.
  factory DeviceEntry.fromSupabase(Map<String, dynamic> map) {
    return DeviceEntry(
      id: map['id'] as String,
      deleted: map['deleted'] as bool? ?? false,
      writePending: false,
      updatedAtMs: map['updated_at'] as int? ?? 0,
      name: map['name'] as String,
    );
  }

  static List<DeviceEntry> fromSQLiteListOfMaps(List<Map<String, dynamic>> response) {
    if (response.isEmpty) {
      return [];
    }
    return response.map((map) => DeviceEntry.fromSQLite(map)).toList();
  }
}
