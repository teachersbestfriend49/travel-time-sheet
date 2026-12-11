import 'db_entry.dart';

class ActivityEntry extends DbEntry {
  static const String noneId = 'none';

  final String name;
  final String color;

  ActivityEntry({
    super.id,
    super.deleted = false,
    super.writePending = true,
    super.updatedAtMs = 0,
    required this.name,
    required this.color,
  });

  /// Creates a sentinel entry representing no selected activity.
  factory ActivityEntry.none() {
    return ActivityEntry(id: noneId, name: 'none', color: '');
  }

  /// Returns a new [ActivityEntry] with the specified fields replaced.
  ActivityEntry copyWith({
    String? id,
    bool? deleted,
    bool? writePending,
    int? updatedAtMs,
    String? name,
    String? color,
  }) {
    return ActivityEntry(
      id: id ?? this.id,
      deleted: deleted ?? this.deleted,
      writePending: writePending ?? this.writePending,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      name: name ?? this.name,
      color: color ?? this.color,
    );
  }

  /// Returns a JSON-serializable representation of this activity entry.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'color': color,
    'deleted': deleted,
    'write_pending': writePending,
    'updated_at': updatedAtMs,
  };

  /// Deserializes an [ActivityEntry] from a JSON map.
  static ActivityEntry? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final color = json['color'];
    final deleted = json['deleted'];
    final writePending = json['write_pending'];
    final updatedAtMs = json['updated_at'];

    if (id is! String ||
        name is! String ||
        color is! String ||
        deleted is! bool ||
        writePending is! bool ||
        updatedAtMs is! int) {
      return null;
    }

    return ActivityEntry(
      id: id,
      name: name,
      color: color,
      deleted: deleted,
      writePending: writePending,
      updatedAtMs: updatedAtMs,
    );
  }

  /// Deserializes an [ActivityEntry] from a local SQLite row map.
  factory ActivityEntry.fromSQLite(Map<String, dynamic> map) {
    //talker.verbose('ActivityEntry.fromSQLite: map=$map');
    final id = map['id'] as String;
    final name = map['name'] as String;
    final color = map['color'] as String?;
    return ActivityEntry(
      id: id,
      deleted: (map['deleted'] as int? ?? 0) == 1,
      writePending: (map['write_pending'] as int? ?? 0) == 1,
      updatedAtMs: map['updated_at'] as int? ?? 0,
      name: name,
      color: color ?? '#4CAF50', // default to green if color is null
    );
  }

  /// Deserializes an [ActivityEntry] from a remote Supabase row map.
  factory ActivityEntry.fromSupabase(Map<String, dynamic> map) {
    return ActivityEntry(
      id: map['id'] as String,
      name: map['name'] as String,
      color: map['color'] as String? ?? '#4CAF50',
      deleted: map['deleted'] as bool? ?? false,
      writePending: false,
      updatedAtMs: map['updated_at'] as int? ?? 0,
    );
  }

  static List<ActivityEntry> fromSQLiteListOfMaps(List<Map<String, dynamic>> response) {
    if (response.isEmpty) {
      return [];
    }
    return response.map((map) => ActivityEntry.fromSQLite(map)).toList();
  }
}
