import '../../db_entries/activity_entry.dart';
import '../../util.dart';
import 'sql_db.dart';
import '../db_description.dart';

class SqlDbNoteEntry extends SqlDb {
  static const String tableName = tableNameInfo;

  SqlDbNoteEntry(super.db);

  Future<List<ActivityEntry>> get({bool? deleted, bool? writePending}) async {
    //talker.verbose('SqlDbNoteEntry.get: deleted=$deleted, writePending=$writePending,\n${StackTrace.current}');
    final conditions = <String>[];
    final args = <dynamic>[];

    if (deleted != null) {
      conditions.add('deleted = ?');
      args.add(deleted ? 1 : 0);
    }
    if (writePending != null) {
      conditions.add('write_pending = ?');
      args.add(writePending ? 1 : 0);
    }

    var query = 'SELECT * FROM $tableName';
    if (conditions.isNotEmpty) {
      query += ' WHERE ${conditions.join(' AND ')}';
    }
    query += ' ORDER BY name ASC';

    final rows = await select(query, args);
    return ActivityEntry.fromSQLiteListOfMaps(rows);
  }

  Future<ActivityEntry?> getById(String id) async {
    final rows = await select('SELECT * FROM $tableName WHERE id = ?', [id]);
    final entries = ActivityEntry.fromSQLiteListOfMaps(rows);
    return entries.isEmpty ? null : entries.first;
  }

  Future<ActivityEntry?> getByName(String name) async {
    final rows = await select('SELECT * FROM $tableName WHERE name = ? LIMIT 1', [name]);
    final entries = ActivityEntry.fromSQLiteListOfMaps(rows);
    return entries.isEmpty ? null : entries.first;
  }

  /// Creates a local activity entry queued for synchronization.
  Future<ActivityEntry?> add(ActivityEntry entry) async {
    final id = Util.generateUuid();
    final updatedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, write_pending, updated_at, deleted, name, color) '
        'VALUES (?, 1, ?, 0, ?, ?) RETURNING *',
        [id, BigInt.from(updatedAtMs), entry.name, entry.color],
      );
      final created = ActivityEntry.fromSQLiteListOfMaps(rows);
      return created.isEmpty ? null : created.first;
    } catch (err) {
      talker.error('addActivityEntry failed: id=$id, $err');
      return null;
    }
  }

  /// Applies a remote entry only when it is newer than the local row.
  Future<ActivityEntry?> recv(ActivityEntry entry) async {
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, name, color, deleted, updated_at, write_pending) '
        'VALUES (?, ?, ?, ?, ?, 0) '
        'ON CONFLICT(id) DO UPDATE SET '
        'name = excluded.name, '
        'color = excluded.color, '
        'deleted = excluded.deleted, '
        'updated_at = excluded.updated_at, '
        'write_pending = 0 '
        'WHERE COALESCE($tableName.updated_at, -1) < COALESCE(excluded.updated_at, -1) '
        'RETURNING *',
        [entry.id, entry.name, entry.color, entry.deleted ? 1 : 0, BigInt.from(entry.updatedAtMs)],
      );
      if (rows.isEmpty) {
        return await getById(entry.id);
      }
      return ActivityEntry.fromSQLiteListOfMaps(rows).first;
    } catch (err) {
      talker.error('recvActivityEntry failed: id=${entry.id}, $err');
      return null;
    }
  }

  /// Updates an activity entry and returns the resulting local row.
  Future<ActivityEntry?> update({
    required String id,
    bool? deleted,
    bool? writePending,
    String? name,
    String? color,
  }) async {
    final setClauses = <String>[];
    final args = <Object?>[];
    final argCount =
        (deleted == null ? 0 : 1) + (writePending == null ? 0 : 1) + (name == null ? 0 : 1) + (color == null ? 0 : 1);

    if (id.isEmpty) {
      talker.error('updateActivityEntry: id is empty.');
      return null;
    }
    if (deleted != null) {
      if (argCount > 1 || !deleted) {
        talker.error('updateActivityEntry: deleted may only be set to true by itself.');
        return null;
      }
      setClauses.add('deleted = ?');
      args.add(1);
    }
    if (writePending != null) {
      if (argCount > 1 || writePending) {
        talker.error('updateActivityEntry: writePending may only be cleared by itself.');
        return null;
      }
      setClauses.add('write_pending = ?');
      args.add(0);
    }
    if (name != null) {
      setClauses.add('name = ?');
      args.add(name);
    }
    if (color != null) {
      setClauses.add('color = ?');
      args.add(color);
    }
    if (setClauses.isEmpty) {
      talker.error('updateActivityEntry: at least one field must be provided for entry "$id".');
      return null;
    }
    if (writePending == null) {
      setClauses.add('write_pending = ?');
      args.add(1);
    }

    if (deleted != null || name != null || color != null) {
      setClauses.add('updated_at = ?');
      args.add(BigInt.from(DateTime.now().toUtc().millisecondsSinceEpoch));
    }

    args.add(id);
    try {
      final rows = await select('UPDATE $tableName SET ${setClauses.join(', ')} WHERE id = ? RETURNING *', args);
      final updated = ActivityEntry.fromSQLiteListOfMaps(rows);
      if (updated.isEmpty) {
        talker.error('updateActivityEntry failed: no row found for id=$id');
        return null;
      }
      return updated.first;
    } catch (err) {
      talker.error('updateActivityEntry failed: id=$id, $err');
      return null;
    }
  }

  Future<void> seedActivitiesIfNeeded() async {
    final defaults = <Map<String, dynamic>>[
      {'name': 'Office', 'color': '#4CAF50'},
      {'name': 'Off-site', 'color': '#2196F3'},
      {'name': 'Vacation', 'color': '#FF9800'},
      {'name': 'Sick Leave', 'color': '#F44336'},
    ];
    final activities = await get(deleted: false);
    if (activities.length < 3) {
      for (final activity in defaults) {
        final name = activity['name'] as String;
        final rows = await select('SELECT id FROM $tableName WHERE name = ? AND deleted = 0', [name]);
        if (rows.isEmpty) {
          await add(ActivityEntry(name: name, color: activity['color'] as String));
        }
      }
    }
  }
}
