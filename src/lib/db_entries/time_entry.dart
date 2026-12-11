import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import 'db_entry.dart';

/// Represents a single recorded time-tracking event.
///
/// Synchronization notes:
/// - The remote database maintains `last_modified` (UTC server modification time)
///   for deterministic ascending ordering alongside `id`.
/// - The local database tracks `write_pending` to flag entries awaiting
///   upload to the remote backend.
class TimeEntry extends DbEntry {
  final String deviceId;
  final String activityId;
  final tz.TZDateTime timestamp;
  final ActionType actionType;

  const TimeEntry({
    super.id = '',
    super.deleted = false,
    super.writePending = true,
    super.updatedAtMs = 0,
    this.deviceId = '',
    required this.activityId,
    required this.timestamp,
    required this.actionType,
  });

  /// Returns a new [TimeEntry] with the specified fields replaced.
  TimeEntry copyWith({
    String? id,
    bool? deleted,
    bool? writePending,
    int? updatedAtMs,
    String? deviceId,
    String? activityId,
    tz.TZDateTime? timestamp,
    ActionType? actionType,
  }) {
    return TimeEntry(
      id: id ?? this.id,
      deleted: deleted ?? this.deleted,
      writePending: writePending ?? this.writePending,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      deviceId: deviceId ?? this.deviceId,
      activityId: activityId ?? this.activityId,
      timestamp: timestamp ?? this.timestamp,
      actionType: actionType ?? this.actionType,
    );
  }

  /// Returns a JSON-serializable representation of this time entry.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'device_id': deviceId,
    'activity_id': activityId,
    'timestamp_ms': timestamp.millisecondsSinceEpoch,
    'timezone': timestamp.location.name,
    'action_type': actionType.value,
    'deleted': deleted,
    'write_pending': writePending,
    'updated_at': updatedAtMs,
  };

  /// Deserializes a [TimeEntry] from a JSON map.
  static TimeEntry? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final deviceId = json['device_id'];
    final activityId = json['activity_id'];
    final millisecondsSinceEpoch = json['timestamp_ms'];
    final timeZoneName = json['timezone'];
    final actionTypeValue = json['action_type'];
    final deleted = json['deleted'];
    final writePending = json['write_pending'];
    final updatedAtMs = json['updated_at'];

    if (id is! String ||
        deviceId is! String ||
        activityId is! String ||
        millisecondsSinceEpoch is! int ||
        timeZoneName is! String ||
        actionTypeValue is! int ||
        actionTypeValue < 0 ||
        actionTypeValue >= ActionType.values.length ||
        deleted is! bool ||
        writePending is! bool ||
        updatedAtMs is! int) {
      return null;
    }

    final tz.Location location;
    try {
      location = tz.getLocation(timeZoneName);
    } on tz.LocationNotFoundException {
      return null;
    }

    final DateTime utcDateTime;
    try {
      utcDateTime = DateTime.fromMillisecondsSinceEpoch(millisecondsSinceEpoch, isUtc: true);
    } on ArgumentError {
      return null;
    }
    final timestamp = tz.TZDateTime.from(utcDateTime, location);

    return TimeEntry(
      id: id,
      deviceId: deviceId,
      activityId: activityId,
      timestamp: timestamp,
      actionType: ActionType.values[actionTypeValue],
      deleted: deleted,
      writePending: writePending,
      updatedAtMs: updatedAtMs,
    );
  }

  /// Deserializes a [TimeEntry] from a local SQLite row map (converting integer
  /// flags `0`/`1` to booleans).
  factory TimeEntry.fromSQLite(Map<String, dynamic> map) {
    final msSinceEpoch = map['timestamp_ms'] as int;
    final storedTimeZoneId = map['timezone'] as String?;
    final tz.Location savedLocation = tz.getLocation(storedTimeZoneId!);
    final utcDateTime = DateTime.fromMillisecondsSinceEpoch(msSinceEpoch, isUtc: true);
    final tz.TZDateTime timestamp = tz.TZDateTime.from(utcDateTime, savedLocation);
    final activityId = map['activity_id'] as String?;
    return TimeEntry(
      id: map['id'] as String,
      deviceId: map['device_id'] as String,
      activityId: activityId ?? '',
      timestamp: timestamp,
      actionType: ActionType.fromValue(map['action_type'] as int),
      deleted: (map['deleted'] as int) == 1,
      writePending: (map['write_pending'] as int? ?? 0) == 1,
      updatedAtMs: map['updated_at'] as int? ?? 0,
    );
  }

  /// Deserializes a [TimeEntry] from a remote Supabase row map.
  factory TimeEntry.fromSupabase(Map<String, dynamic> map) {
    final msSinceEpoch = map['timestamp_ms'] as int;
    final storedTimeZoneId = map['timezone'] as String?;
    final tz.Location savedLocation = tz.getLocation(storedTimeZoneId!);
    final utcDateTime = DateTime.fromMillisecondsSinceEpoch(msSinceEpoch, isUtc: true);
    final tz.TZDateTime timestamp = tz.TZDateTime.from(utcDateTime, savedLocation);
    final activityId = map['activity_id'] as String?;
    return TimeEntry(
      id: map['id'] as String,
      deviceId: map['device_id'] as String,
      activityId: activityId ?? '',
      timestamp: timestamp,
      actionType: ActionType.fromValue(map['action_type'] as int),
      deleted: map['deleted'] as bool? ?? false,
      writePending: false,
      updatedAtMs: map['updated_at'] as int? ?? 0,
    );
  }

  @override
  String toString() {
    return 'TimeEntry('
        'id: $id, '
        'deviceId: $deviceId, '
        'activityId: $activityId, '
        'timestamp: ${timestamp.toIso8601String()}, '
        'timestampMs: ${timestamp.millisecondsSinceEpoch}, '
        'actionType: ${actionType.name} (${actionType.value}), '
        'deleted: $deleted, '
        'writePending: $writePending, '
        'updatedAtMs: $updatedAtMs'
        ')';
  }

  static List<TimeEntry> fromSQLiteListOfMaps(List<Map<String, dynamic>> response) {
    if (response.isEmpty) {
      return [];
    }
    return response.map((map) => TimeEntry.fromSQLite(map)).toList();
  }
}
