import '../../db_entries/location_entry.dart';
import '../../util.dart';
import '../db_description.dart';
import 'sql_db.dart';

class SqlDbGeoLocationEntry extends SqlDb {
  static const String tableName = tableNameLocation;

  SqlDbGeoLocationEntry(super.db);

  Future<List<LocationEntry>> get({bool? deleted, bool? writePending, bool? addressMissing}) async {
    final conditions = <String>[];
    final args = <Object?>[];
    if (deleted != null) {
      conditions.add('deleted = ?');
      args.add(deleted ? 1 : 0);
    }
    if (writePending != null) {
      conditions.add('write_pending = ?');
      args.add(writePending ? 1 : 0);
    }
    if (addressMissing != null) {
      conditions.add(addressMissing ? 'address IS NULL' : 'address IS NOT NULL');
    }

    var query = 'SELECT * FROM $tableName';
    if (conditions.isNotEmpty) {
      query += ' WHERE ${conditions.join(' AND ')}';
    }
    query += ' ORDER BY name ASC';

    return LocationEntry.fromSQLiteListOfMaps(await select(query, args));
  }

  Future<LocationEntry?> getById(String id) async {
    final rows = await select('SELECT * FROM $tableName WHERE id = ?', [id]);
    final entries = LocationEntry.fromSQLiteListOfMaps(rows);
    return entries.isEmpty ? null : entries.first;
  }

  Future<LocationEntry?> getByName(String name) async {
    final rows = await select('SELECT * FROM $tableName WHERE name = ? LIMIT 1', [name]);
    final entries = LocationEntry.fromSQLiteListOfMaps(rows);
    return entries.isEmpty ? null : entries.first;
  }

  /// Creates a local location entry queued for synchronization.
  Future<LocationEntry?> add(LocationEntry location) async {
    final id = Util.generateUuid();
    final updatedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, write_pending, updated_at, deleted, name, address, type, latitude, longitude, '
        'enterRadiusMeters, exitRadiusMeters, wifiSsid, requireWifiVerification) '
        'VALUES (?, 1, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING *',
        [
          id,
          BigInt.from(updatedAtMs),
          location.name,
          location.address,
          location.type,
          location.latitude,
          location.longitude,
          location.enterRadiusMeters,
          location.exitRadiusMeters,
          location.wifiSsid,
          location.requireWifiVerification ? 1 : 0,
        ],
      );
      final created = LocationEntry.fromSQLiteListOfMaps(rows);
      return created.isEmpty ? null : created.first;
    } catch (err) {
      talker.error('addGeoLocationEntry failed: id=$id, $err');
      return null;
    }
  }

  /// Applies a remote entry only when it is newer than the local row.
  Future<LocationEntry?> recv(LocationEntry location) async {
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, write_pending, updated_at, deleted, name, address, type, latitude, longitude, '
        'enterRadiusMeters, exitRadiusMeters, wifiSsid, requireWifiVerification) '
        'VALUES (?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET '
        'write_pending = 0, '
        'updated_at = excluded.updated_at, '
        'deleted = excluded.deleted, '
        'name = excluded.name, '
        'address = excluded.address, '
        'type = excluded.type, '
        'latitude = excluded.latitude, '
        'longitude = excluded.longitude, '
        'enterRadiusMeters = excluded.enterRadiusMeters, '
        'exitRadiusMeters = excluded.exitRadiusMeters, '
        'wifiSsid = excluded.wifiSsid, '
        'requireWifiVerification = excluded.requireWifiVerification '
        'WHERE COALESCE($tableName.updated_at, -1) < COALESCE(excluded.updated_at, -1) '
        'RETURNING *',
        [
          location.id,
          BigInt.from(location.updatedAtMs),
          location.deleted ? 1 : 0,
          location.name,
          location.address,
          location.type,
          location.latitude,
          location.longitude,
          location.enterRadiusMeters,
          location.exitRadiusMeters,
          location.wifiSsid,
          location.requireWifiVerification ? 1 : 0,
        ],
      );
      if (rows.isEmpty) {
        return await getById(location.id);
      }
      return LocationEntry.fromSQLiteListOfMaps(rows).first;
    } catch (err) {
      talker.error('recvGeoLocationEntry failed: id=${location.id}, $err');
      return null;
    }
  }

  /// Updates a location entry and returns the resulting local row.
  Future<LocationEntry?> update({
    required String id,
    bool? deleted,
    bool? writePending,
    String? name,
    String? address,
    bool clearAddress = false,
    String? type,
    double? latitude,
    double? longitude,
    double? enterRadiusMeters,
    double? exitRadiusMeters,
    String? wifiSsid,
    bool? requireWifiVerification,
  }) async {
    final setClauses = <String>[];
    final args = <Object?>[];
    final argCount =
        (deleted == null ? 0 : 1) +
        (writePending == null ? 0 : 1) +
        (name == null ? 0 : 1) +
        (address == null ? 0 : 1) +
        (clearAddress ? 1 : 0) +
        (type == null ? 0 : 1) +
        (latitude == null ? 0 : 1) +
        (longitude == null ? 0 : 1) +
        (enterRadiusMeters == null ? 0 : 1) +
        (exitRadiusMeters == null ? 0 : 1) +
        (wifiSsid == null ? 0 : 1) +
        (requireWifiVerification == null ? 0 : 1);

    if (id.isEmpty) {
      talker.error('updateGeoLocationEntry: id is empty.');
      return null;
    }
    if (clearAddress && address != null) {
      talker.error('updateGeoLocationEntry: address cannot be set and cleared together.');
      return null;
    }
    if (deleted != null) {
      if (argCount > 1 || !deleted) {
        talker.error('updateGeoLocationEntry: deleted may only be set to true by itself.');
        return null;
      }
      setClauses.add('deleted = ?');
      args.add(1);
    }
    if (writePending != null) {
      if (argCount > 1 || writePending) {
        talker.error('updateGeoLocationEntry: writePending may only be cleared by itself.');
        return null;
      }
      setClauses.add('write_pending = ?');
      args.add(0);
    }
    if (name != null) {
      setClauses.add('name = ?');
      args.add(name);
    }
    if (address != null) {
      setClauses.add('address = ?');
      args.add(address);
    }
    if (clearAddress) {
      setClauses.add('address = NULL');
    }
    if (type != null) {
      setClauses.add('type = ?');
      args.add(type);
    }
    if (latitude != null) {
      setClauses.add('latitude = ?');
      args.add(latitude);
    }
    if (longitude != null) {
      setClauses.add('longitude = ?');
      args.add(longitude);
    }
    if (enterRadiusMeters != null) {
      setClauses.add('enterRadiusMeters = ?');
      args.add(enterRadiusMeters);
    }
    if (exitRadiusMeters != null) {
      setClauses.add('exitRadiusMeters = ?');
      args.add(exitRadiusMeters);
    }
    if (wifiSsid != null) {
      setClauses.add('wifiSsid = ?');
      args.add(wifiSsid);
    }
    if (requireWifiVerification != null) {
      setClauses.add('requireWifiVerification = ?');
      args.add(requireWifiVerification ? 1 : 0);
    }
    if (setClauses.isEmpty) {
      talker.error('updateGeoLocationEntry: at least one field must be provided for entry "$id".');
      return null;
    }
    if (writePending == null) {
      setClauses.add('write_pending = ?');
      args.add(1);
    }

    final dataChanged =
        deleted != null ||
        name != null ||
        address != null ||
        clearAddress ||
        type != null ||
        latitude != null ||
        longitude != null ||
        enterRadiusMeters != null ||
        exitRadiusMeters != null ||
        wifiSsid != null ||
        requireWifiVerification != null;
    if (dataChanged) {
      setClauses.add('updated_at = ?');
      args.add(BigInt.from(DateTime.now().toUtc().millisecondsSinceEpoch));
    }

    args.add(id);
    try {
      final rows = await select('UPDATE $tableName SET ${setClauses.join(', ')} WHERE id = ? RETURNING *', args);
      final updated = LocationEntry.fromSQLiteListOfMaps(rows);
      if (updated.isEmpty) {
        talker.error('updateGeoLocationEntry failed: no row found for id=$id');
        return null;
      }
      return updated.first;
    } catch (err) {
      talker.error('updateGeoLocationEntry failed: id=$id, $err');
      return null;
    }
  }

  Future<String> upsert(LocationEntry location) async {
    final id = location.id.isEmpty ? Util.generateUuid() : location.id;
    final updatedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      final rows = await select(
        'INSERT INTO $tableName '
        '(id, write_pending, updated_at, deleted, name, address, type, latitude, longitude, '
        'enterRadiusMeters, exitRadiusMeters, wifiSsid, requireWifiVerification) '
        'VALUES (?, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET '
        'write_pending = 1, '
        'updated_at = excluded.updated_at, '
        'deleted = excluded.deleted, '
        'name = excluded.name, '
        'address = excluded.address, '
        'type = excluded.type, '
        'latitude = excluded.latitude, '
        'longitude = excluded.longitude, '
        'enterRadiusMeters = excluded.enterRadiusMeters, '
        'exitRadiusMeters = excluded.exitRadiusMeters, '
        'wifiSsid = excluded.wifiSsid, '
        'requireWifiVerification = excluded.requireWifiVerification '
        'RETURNING id',
        [
          id,
          BigInt.from(updatedAtMs),
          location.deleted ? 1 : 0,
          location.name,
          location.address,
          location.type,
          location.latitude,
          location.longitude,
          location.enterRadiusMeters,
          location.exitRadiusMeters,
          location.wifiSsid,
          location.requireWifiVerification ? 1 : 0,
        ],
      );
      if (rows.isEmpty) {
        throw StateError('upsert returned no row for location "$id".');
      }
      return rows.first['id'] as String;
    } catch (err) {
      talker.error('upsertGeoLocationEntry failed: id=$id, $err');
      rethrow;
    }
  }
}
