import 'package:timezone/timezone.dart' as tz;

import '../../inc/i_database_wrapper.dart';
import '../../util.dart';
import '../../action_type.dart';
import '../db_description.dart';

import 'sql_db.dart';

// Behavior change at call sites. The old method always filtered deleted = 0.
// Now a bare get() (or get(fromMs:…, toMs:…)) returns deleted rows too.
// Any caller that relied on the implicit "hide deleted" must now pass deleted: false explicitly.

class SqlDbTimeEntry extends SqlDb {
  static const String tableName = tableNameTime;
  final String deviceName;

  SqlDbTimeEntry(super.db, this.deviceName);

  /// Creates a new local time entry (triggered from the GUI).
  ///
  /// [entry] supplies timestamp, actionType, activityId. A new UUID is
  /// generated (a caller-supplied entry.id is ignored) and stored back
  /// into [entry.id] on success. Row is written with write_pending = 1
  /// (not yet uploaded), deleted = 0, updated_at = now.
  /// Returns the created [TimeEntry] on success, null on failure (logged).
  Future<TimeEntry?> add(TimeEntry entry) async {
    //talker.verbose('addTimeEntry: timestamp=${entry.timestamp}, actionType=${entry.actionType}, activityId=${entry.activityId}');
    final id = Util.generateUuid();
    final updatedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, write_pending, updated_at, timestamp_ms, timezone, device_id, activity_id, action_type, deleted) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'RETURNING *',
        [
          id,
          1,
          BigInt.from(updatedAtMs),
          BigInt.from(entry.timestamp.millisecondsSinceEpoch),
          entry.timestamp.location.name,
          deviceName,
          entry.activityId,
          entry.actionType.value,
          0,
        ],
      );

      final created = TimeEntry.fromSQLiteListOfMaps(rows);
      return (created.isEmpty) ? null : created.first;
    } catch (err) {
      talker.error('addTimeEntry failed: id=$id, $err');
      return null;
    }
  }

  /// Applies an entry received from the remote DB.
  ///
  /// Last-write-wins on updated_at (a column of the row). On an exact tie
  /// the lexicographically greater device_id wins ("=" included so a
  /// same-device re-delivery is a harmless no-op). A stale remote row is
  /// dropped without touching local state — in particular a locally
  /// pending edit (write_pending = 1) stays queued.
  ///
  /// Returns the row as it now exists in the local DB — the applied row
  /// if the remote one was newer, the unchanged local row if it was stale.
  /// Null on failure.
  Future<TimeEntry?> recv(TimeEntry e) async {
    //talker.verbose('recvTimeEntry: id=${e.id}, timestamp=${e.timestamp}, actionType=${e.actionType}, activityId=${e.activityId}, deleted=${e.deleted}, updatedAtMs=${e.updatedAtMs}');
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, device_id, activity_id, timestamp_ms, timezone, action_type, deleted, updated_at, write_pending) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0) '
        'ON CONFLICT(id) DO UPDATE SET '
        'device_id     = excluded.device_id, '
        'activity_id   = excluded.activity_id, '
        'timestamp_ms  = excluded.timestamp_ms, '
        'timezone      = excluded.timezone, '
        'action_type   = excluded.action_type, '
        'deleted       = excluded.deleted, '
        'updated_at    = excluded.updated_at, '
        'write_pending = 0 '
        'WHERE COALESCE($tableName.updated_at, -1) < COALESCE(excluded.updated_at, -1) '
        '   OR (COALESCE($tableName.updated_at, -1) = COALESCE(excluded.updated_at, -1) '
        '       AND $tableName.device_id <= excluded.device_id) '
        'RETURNING *',
        [
          e.id,
          e.deviceId,
          e.activityId,
          BigInt.from(e.timestamp.millisecondsSinceEpoch),
          e.timestamp.location.name,
          e.actionType.value,
          e.deleted ? 1 : 0,
          BigInt.from(e.updatedAtMs),
        ],
      );

      if (rows.isEmpty) {
        //talker.error('recvTimeEntry failed: INSERT INTO ... RETURNING * should return with a value');
        // A stale or duplicate remote row is a no-op; return the current local row.
        return await getById(e.id);
      }
      return TimeEntry.fromSQLiteListOfMaps(rows).first;
    } catch (err) {
      talker.error('recvTimeEntry failed: id=${e.id}, $err');
      return null;
    }
  }

  /// Updates the entry with the given [id].
  ///
  /// Only parameters that are not null are written; null means "leave
  /// unchanged". Allowed forms (enforced):
  ///  - deleted: true           (soft-delete; queued for push)
  ///  - writePending: false     (clear the sync flag; never queued)
  ///  - any combination of timestampMs/timestamp, actionType, activityId
  ///                            (queued automatically: write_pending = 1)
  ///
  /// [timestamp] takes precedence over [timestampMs] (it also updates the
  /// stored timezone name); passing both fails.
  ///
  /// Returns the row as it now exists in the local DB; null on failure or
  /// if no row with [id] exists.
  Future<TimeEntry?> update({
    required String id,
    bool? deleted,
    bool? writePending,
    int? timestampMs,
    tz.TZDateTime? timestamp,
    ActionType? actionType,
    String? activityId,
  }) async {
    final setClauses = <String>[];
    final args = <Object?>[];
    final argCount =
        (deleted == null ? 0 : 1) +
        (writePending == null ? 0 : 1) +
        (timestampMs == null ? 0 : 1) +
        (timestamp == null ? 0 : 1) +
        (actionType == null ? 0 : 1) +
        (activityId == null ? 0 : 1);

    if (timestampMs != null && timestamp != null) {
      talker.error('update: timestampMs and timestamp are mutually exclusive.\n${StackTrace.current}');
      return null;
    }

    if (deleted != null) {
      if (argCount > 1) {
        talker.error('update: deleted shall only be set alone.\n${StackTrace.current}');
        return null;
      }
      if (!deleted) {
        talker.error('update: deleted may only be set.\n${StackTrace.current}');
        return null;
      }
      setClauses.add('deleted = ?');
      args.add(deleted ? 1 : 0);
    }

    if (writePending != null) {
      if (argCount > 1) {
        talker.error('update: writePending shall only be set alone.\n${StackTrace.current}');
        return null;
      }
      if (writePending) {
        talker.error('update: writePending may only be cleared.\n${StackTrace.current}');
        return null;
      }
      setClauses.add('write_pending = ?');
      args.add(0);
    }

    if (timestamp != null) {
      setClauses.add('timestamp_ms = ?');
      args.add(BigInt.from(timestamp.millisecondsSinceEpoch));
      setClauses.add('timezone = ?');
      args.add(timestamp.location.name);
    } else if (timestampMs != null) {
      setClauses.add('timestamp_ms = ?');
      args.add(BigInt.from(timestampMs));
    }

    if (actionType != null) {
      setClauses.add('action_type = ?');
      args.add(actionType.value);
    }

    if (activityId != null) {
      setClauses.add('activity_id = ?');
      args.add(activityId);
    }

    if (setClauses.isEmpty) {
      talker.error('update: at least one field must be provided for entry "$id".');
      return null;
    }

    // Data changes are queued unless the flag was specified explicitly.
    if (writePending == null) {
      setClauses.add('write_pending = ?');
      args.add(1);
    }

    // Stamp the LWW timestamp and editing device on data changes only.
    final dataChanged =
        deleted != null || timestampMs != null || timestamp != null || actionType != null || activityId != null;
    if (dataChanged) {
      setClauses.add('updated_at = ?');
      args.add(BigInt.from(DateTime.now().toUtc().millisecondsSinceEpoch));
      setClauses.add('device_id = ?');
      args.add(deviceName);
    }

    args.add(id);
    final sql = 'UPDATE $tableName SET ${setClauses.join(', ')} WHERE id = ? RETURNING *';

    try {
      final rows = await select(sql, args);
      //talker.verbose('update: id=$id, sql=$sql, args=$args');
      final updated = TimeEntry.fromSQLiteListOfMaps(rows);
      if (updated.isEmpty) {
        talker.error('recvTimeEntry failed: INSERT INTO ... RETURNING * should return with a value');
        return null;
      }

      return updated.first;
    } catch (err) {
      talker.error('update failed: id=$id, $err');
      return null;
    }
  }

  Future<TimeEntry?> getById(String id) async {
    final List<Map<String, dynamic>> data = await select('SELECT * FROM $tableName WHERE id = ?', [id]);

    final existing = TimeEntry.fromSQLiteListOfMaps(data);
    if (existing.isEmpty) {
      return null;
    }

    return existing.first;
  }

  /// Time entries have no `name` column, so name-based lookup is unsupported.
  Future<TimeEntry?> getByName(String name) async {
    talker.error('getByName is not supported for time entries: $tableName has no name column (name="$name").');
    return null;
  }

  Future<List<TimeEntry>> get({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
  }) async {
    final conditions = <String>[];
    final args = <dynamic>[];

    // null => filter not applied
    if (deleted != null) {
      conditions.add('deleted = ?');
      args.add(deleted ? 1 : 0);
    }
    if (writePending != null) {
      conditions.add('write_pending = ?');
      args.add(writePending ? 1 : 0);
    }
    if (fromMs != null) {
      conditions.add('timestamp_ms >= ?');
      args.add(BigInt.from(fromMs));
    }
    if (toMs != null) {
      conditions.add('timestamp_ms < ?');
      args.add(BigInt.from(toMs));
    }

    var query = 'SELECT * FROM $tableName';
    if (conditions.isNotEmpty) {
      query += ' WHERE ${conditions.join(' AND ')}';
    }
    query += ' ORDER BY timestamp_ms ASC';

    final entries = TimeEntry.fromSQLiteListOfMaps(await select(query, args));
    var addedCarryOver = false;

    // Carry-over: the last valid stamp (check-in/check-out/break) before the report starts.
    if (revTimeStampMs != null && revTimeStampMs > 0 && fromMs != null) {
      final cutoff = BigInt.from(fromMs - revTimeStampMs);
      final stampTypes = [
        ActionType.checkIn.value,
        ActionType.checkOut.value,
        ActionType.breakStart.value,
        ActionType.breakEnd.value,
      ];
      final placeholders = List.filled(stampTypes.length, '?').join(', ');

      final carryConditions = <String>['action_type IN ($placeholders)', 'timestamp_ms >= ? AND timestamp_ms < ?'];
      final carryArgs = <dynamic>[...stampTypes, cutoff, BigInt.from(fromMs)];

      if (deleted != null) {
        carryConditions.add('deleted = ?');
        carryArgs.add(deleted ? 1 : 0);
      }

      final rows = await select(
        'SELECT * FROM $tableName WHERE ${carryConditions.join(' AND ')} '
        'ORDER BY timestamp_ms DESC LIMIT 1',
        carryArgs,
      );
      if (rows.isNotEmpty) {
        entries.add(TimeEntry.fromSQLiteListOfMaps([rows.first]).first);
        addedCarryOver = true;
      }
    }

    // Carry-over: the latest open trip (tripStart after the last tripEnd).
    if (revTripMs != null && revTripMs > 0 && fromMs != null) {
      final cutoff = BigInt.from(fromMs - revTripMs);
      final carryConditions = <String>['action_type IN (?, ?)', 'timestamp_ms >= ? AND timestamp_ms < ?'];
      final carryArgs = <dynamic>[ActionType.tripStart.value, ActionType.tripEnd.value, cutoff, BigInt.from(fromMs)];

      if (deleted != null) {
        carryConditions.add('deleted = ?');
        carryArgs.add(deleted ? 1 : 0);
      }

      final rows = await select(
        'SELECT * FROM $tableName WHERE ${carryConditions.join(' AND ')} '
        'ORDER BY timestamp_ms DESC LIMIT 1',
        carryArgs,
      );
      if (rows.isNotEmpty && rows.first['action_type'] == ActionType.tripStart.value) {
        entries.add(TimeEntry.fromSQLiteListOfMaps([rows.first]).first);
        addedCarryOver = true;
      }
    }

    if (addedCarryOver) {
      entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    }
    return entries;
  }
}
