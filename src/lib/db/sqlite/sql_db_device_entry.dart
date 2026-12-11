import '../../db_entries/device_entry.dart';
import '../../util.dart';
import '../db_description.dart';
import 'sql_db.dart';

class SqlDbDeviceEntry extends SqlDb {
  static const String tableName = tableNameDevice;

  SqlDbDeviceEntry(super.db);

  Future<List<DeviceEntry>> get({bool? deleted, bool? writePending}) async {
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
    return DeviceEntry.fromSQLiteListOfMaps(rows);
  }

  Future<DeviceEntry?> getById(String id) async {
    final rows = await select('SELECT * FROM $tableName WHERE id = ?', [id]);
    final entries = DeviceEntry.fromSQLiteListOfMaps(rows);
    return entries.isEmpty ? null : entries.first;
  }

  Future<DeviceEntry?> getByName(String name) async {
    final rows = await select('SELECT * FROM $tableName WHERE name = ? LIMIT 1', [name]);
    final entries = DeviceEntry.fromSQLiteListOfMaps(rows);
    return entries.isEmpty ? null : entries.first;
  }

  /// Creates a local device entry queued for synchronization.
  Future<DeviceEntry?> add(DeviceEntry entry) async {
    final id = Util.generateUuid();
    final updatedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, write_pending, updated_at, deleted, name) '
        'VALUES (?, 1, ?, 0, ?) RETURNING *',
        [id, BigInt.from(updatedAtMs), entry.name],
      );
      final created = DeviceEntry.fromSQLiteListOfMaps(rows);
      return created.isEmpty ? null : created.first;
    } catch (err) {
      talker.error('addDeviceEntry failed: id=$id, $err');
      return null;
    }
  }

  /// Applies a remote entry only when it is newer than the local row.
  Future<DeviceEntry?> recv(DeviceEntry entry) async {
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, name, deleted, updated_at, write_pending) '
        'VALUES (?, ?, ?, ?, 0) '
        'ON CONFLICT(id) DO UPDATE SET '
        'name = excluded.name, '
        'deleted = excluded.deleted, '
        'updated_at = excluded.updated_at, '
        'write_pending = 0 '
        'WHERE COALESCE($tableName.updated_at, -1) < COALESCE(excluded.updated_at, -1) '
        'RETURNING *',
        [entry.id, entry.name, entry.deleted ? 1 : 0, BigInt.from(entry.updatedAtMs)],
      );
      if (rows.isEmpty) {
        return await getById(entry.id);
      }
      return DeviceEntry.fromSQLiteListOfMaps(rows).first;
    } catch (err) {
      talker.error('recvDeviceEntry failed: id=${entry.id}, $err');
      return null;
    }
  }

  /// Updates a device entry and returns the resulting local row.
  Future<DeviceEntry?> update({required String id, bool? deleted, bool? writePending, String? name}) async {
    final setClauses = <String>[];
    final args = <Object?>[];
    final argCount = (deleted == null ? 0 : 1) + (writePending == null ? 0 : 1) + (name == null ? 0 : 1);

    if (id.isEmpty) {
      talker.error('updateDeviceEntry: id is empty.');
      return null;
    }
    if (deleted != null) {
      if (argCount > 1 || !deleted) {
        talker.error('updateDeviceEntry: deleted may only be set to true by itself.');
        return null;
      }
      setClauses.add('deleted = ?');
      args.add(1);
    }
    if (writePending != null) {
      if (argCount > 1 || writePending) {
        talker.error('updateDeviceEntry: writePending may only be cleared by itself.');
        return null;
      }
      setClauses.add('write_pending = ?');
      args.add(0);
    }
    if (name != null) {
      setClauses.add('name = ?');
      args.add(name);
    }
    if (setClauses.isEmpty) {
      talker.error('updateDeviceEntry: at least one field must be provided for entry "$id".');
      return null;
    }
    if (writePending == null) {
      setClauses.add('write_pending = ?');
      args.add(1);
    }
    if (deleted != null || name != null) {
      setClauses.add('updated_at = ?');
      args.add(BigInt.from(DateTime.now().toUtc().millisecondsSinceEpoch));
    }

    args.add(id);
    try {
      final rows = await select('UPDATE $tableName SET ${setClauses.join(', ')} WHERE id = ? RETURNING *', args);
      final updated = DeviceEntry.fromSQLiteListOfMaps(rows);
      if (updated.isEmpty) {
        talker.error('updateDeviceEntry failed: no row found for id=$id');
        return null;
      }
      return updated.first;
    } catch (err) {
      talker.error('updateDeviceEntry failed: id=$id, $err');
      return null;
    }
  }

  Future<String> ensureDevice(String deviceName) async {
    final existing = await select('SELECT id FROM $tableName LIMIT 1');
    if (existing.isNotEmpty) {
      return existing.first['id'] as String;
    }
    final id = Util.generateUuid();
    await execute('INSERT INTO $tableName (id, write_pending, name) VALUES (?, ?, ?)', [id, 1, deviceName]);
    return id;
  }
}
