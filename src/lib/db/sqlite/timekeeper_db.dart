import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter/foundation.dart';

import '../database_schema.dart';
import '../db_description.dart';
import '../../action_type.dart';
import '../../inc/i_database_wrapper.dart';
import '../../inc/i_timekeeper_db.dart';
import '../../inc/i_time_app.dart';
import '../../platform/platform.dart';
import '../../util.dart';
import '../../l10n/app_caption.dart' as cap;
import '../../stamp_status.dart';
import '../../app_tz_date_time.dart';

import 'sql_db_time_entry.dart';
import 'sql_db_device_entry.dart';
import 'sql_db_geo_location_entry.dart';
import 'sql_db_note_entry.dart';
import 'migrate_local_db.dart';

ITimekeeperDb newTimekeeperDb(String deviceName) => TimekeeperDb(deviceName: deviceName);

class TimekeeperDb implements ITimekeeperDb {
  late IDatabaseWrapperSqlite _db;
  late SqlDbTimeEntry _timeEntryDb;
  late SqlDbDeviceEntry _deviceEntryDb;
  late SqlDbGeoLocationEntry _geoLocationEntryDb;
  late SqlDbNoteEntry _noteEntryDb;

  @override
  final String fileName;
  final String deviceName;

  TimekeeperDb({required this.deviceName, this.fileName = cap.defaultDatabaseFileName});

  DbCheckResult _valid = DbCheckResult.none;
  @override
  DbCheckResult get isValid => _valid;

  @override
  Future<void> initialize() async {}

  final _sigDbChanged = StreamController<tz.TZDateTime>.broadcast();
  @override
  Stream<tz.TZDateTime> get sigDbChanged => _sigDbChanged.stream;

  /// Opens the local database, validates its schema, and seeds defaults if empty.
  @override
  Future<DatabaseStartupResult> open() async {
    try {
      _db = await openLocalDatabase(fileName); // REVIEW: name or path?
      _timeEntryDb = SqlDbTimeEntry(_db, deviceName);
      _deviceEntryDb = SqlDbDeviceEntry(_db);
      _geoLocationEntryDb = SqlDbGeoLocationEntry(_db);
      _noteEntryDb = SqlDbNoteEntry(_db);

      await _db.initialize();
      return await _validateAndPrepare();
    } catch (error, stackTrace) {
      return DatabaseStartupFailed(error, stackTrace);
    }
  }

  @override
  Future<DatabaseStartupResult> recover(DatabaseRecoveryAction action) async {
    if (action == DatabaseRecoveryAction.abort) {
      _valid = DbCheckResult.schemaAborted;
      return const DatabaseStartupAborted();
    }

    try {
      final localTables = await getFullSchema();
      for (final table in localTables.tables) {
        await _db.execute('DROP TABLE IF EXISTS ${table.name}');
      }
      return await _validateAndPrepare();
    } catch (error, stackTrace) {
      _valid = DbCheckResult.resetFailed;
      return DatabaseStartupFailed(error, stackTrace);
    }
  }

  Future<DatabaseStartupResult> _validateAndPrepare() async {
    DatabaseSchema localTables = await getFullSchema();
    bool schemaEmpty = localTables.isEmpty();
    bool schemaValid = DbDescription.localSchema == localTables;

    //talker.verbose('dbgetEntries: localTables:$localTables, schemaEmpty:$schemaEmpty, schemaValid:$schemaValid,\n${StackTrace.current}');

    if (!schemaEmpty && !schemaValid) {
      try {
        if (await _runMigration(localTables)) {
          localTables = await getFullSchema();
          schemaEmpty = localTables.isEmpty();
          schemaValid = DbDescription.localSchema == localTables;
        }
      } catch (error) {
        //talker.verbose('dbgetEntries(106): localTables:$localTables, schemaEmpty:$schemaEmpty, schemaValid:$schemaValid');
        return DatabaseStartupRecoveryRequired(
          reason: DatabaseRecoveryReason.migrationFailed,
          message: '${cap.DatabaseStartupMessages.migrationFailed}: $error',
        );
      }

      if (!schemaEmpty && !schemaValid) {
        //talker.verbose('dbgetEntries(107): localTables:$localTables, schemaEmpty:$schemaEmpty, schemaValid:$schemaValid');
        return const DatabaseStartupRecoveryRequired(
          reason: DatabaseRecoveryReason.schemaMismatch,
          message: cap.DatabaseStartupMessages.schemaMismatch,
        );
      }
    }

    if (schemaEmpty) {
      for (final table in DbDescription.localSchema.tables) {
        await _db.execute(table.toSqliteString());
      }

      localTables = await getFullSchema();
      schemaValid = DbDescription.localSchema == localTables;
      if (!schemaValid) {
        //talker.verbose('dbgetEntries(127): localTables:$localTables, schemaEmpty:$schemaEmpty, schemaValid:$schemaValid');
        return const DatabaseStartupRecoveryRequired(
          reason: DatabaseRecoveryReason.schemaCreationFailed,
          message: cap.DatabaseStartupMessages.schemaCreationFailed,
        );
      }
    }

    //talker.verbose('dbgetEntries(135): localTables:$localTables, schemaEmpty:$schemaEmpty, schemaValid:$schemaValid');
    await _deviceEntryDb.ensureDevice(deviceName);
    await _noteEntryDb.seedActivitiesIfNeeded();
    _valid = DbCheckResult.ok;
    return const DatabaseStartupReady();
  }

  @override
  Future<void> close() async {
    await _db.close();
  }

  /// Creates a timestamped ZIP archive of the local SQLite database in the
  /// downloads directory.
  @override
  Future<void> backupDatabase() async {
    String dbPath = _db.dbFullPath;
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}'
        '_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

    final bytes = await File(dbPath).readAsBytes();

    final archive = Archive();
    archive.addFile(ArchiveFile(p.basename(dbPath), bytes.length, bytes));
    final zipBytes = ZipEncoder().encode(archive);

    await writeFileToDisk(Uint8List.fromList(zipBytes), '${cap.backupFilePrefix}$stamp.zip');
  }

  /// Performs a backup before schema migration on existing databases.
  Future<bool> _runMigration(DatabaseSchema current) async {
    await backupDatabase();
    await MigrateLocalDb.runMigration(_db, current);
    final migratedSchema = await getFullSchema();
    await MigrateLocalDb(_db).addMissingColumns(migratedSchema, DbDescription.localSchema);
    return true;
  }

  @override
  Future<List<T>> getEntries<T extends DbEntry>({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
    bool? addressMissing,
  }) async {
    try {
      switch (T) {
        case DeviceEntry:
          return (await _deviceEntryDb.get(deleted: deleted, writePending: writePending)).cast<T>();
        case ActivityEntry:
          return (await _noteEntryDb.get(deleted: deleted, writePending: writePending)).cast<T>();
        case LocationEntry:
          final entries = await _geoLocationEntryDb.get(
            deleted: deleted,
            writePending: writePending,
            addressMissing: addressMissing,
          );
          return entries.cast<T>();
        case TimeEntry:
          return (await _timeEntryDb.get(
            deleted: deleted,
            writePending: writePending,
            fromMs: fromMs,
            toMs: toMs,
            revTimeStampMs: revTimeStampMs,
            revTripMs: revTripMs,
          )).cast<T>();
        default:
          talker.error('Unsupported database entry type: ${StackTrace.current}');
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace);
    }

    return [];
  }

  /// When updating a database entry, the `writePending` flag should automatically be set to `true`.
  @override
  Future<T?> update<T extends DbEntry>({
    required String id,
    bool? deleted,
    bool? writePending,
    String? name, // for notes
    String? address, // for locations
    bool clearAddress = false,
    double? latitude,
    double? longitude,
    double? enterRadiusMeters,
    double? exitRadiusMeters,
    String? color, // for notes
    tz.TZDateTime? timestamp, // for time entries
    ActionType? actionType, // for time entries
    String? activityId, // for time entries
  }) async {
    T? ret;
    if (id.isEmpty) {
      talker.showError('SQLite dbUpdateEntry<T> failed', 'id is empty', stackTrace: StackTrace.current);
      return null;
    }
    try {
      switch (T) {
        case DeviceEntry:
          ret = await _deviceEntryDb.update(id: id, deleted: deleted, writePending: writePending, name: name) as T?;
          break;
        case ActivityEntry:
          ret = await _noteEntryDb.update(
            id: id,
            deleted: deleted,
            writePending: writePending,
            name: name,
            color: color,
          ) as T?;
          break;
        case LocationEntry:
          ret = await _geoLocationEntryDb.update(
            id: id,
            deleted: deleted,
            writePending: writePending,
            name: name,
            address: address,
            clearAddress: clearAddress,
            latitude: latitude,
            longitude: longitude,
            enterRadiusMeters: enterRadiusMeters,
            exitRadiusMeters: exitRadiusMeters,
          ) as T?;
          break;
        case TimeEntry:
          ret = await _timeEntryDb.update(
            id: id,
            deleted: deleted,
            writePending: writePending,
            timestamp: timestamp,
            actionType: actionType,
            activityId: activityId,
          ) as T?;
          break;
        default:
          talker.showError('dbGetEntries()', 'Unsupported database entry type', stackTrace: StackTrace.current);
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace);
    }

    if (ret != null) {
      _sigDbChanged.addIfOpen(timestamp ?? await getTZDateTimeNow());
    } else {
      talker.showError('SQLite update<T> failed', 'update<T>', stackTrace: StackTrace.current);
    }

    return ret;
  }

  // ---------- Debugging / Schema Inspection ----------

  /// Fragt das komplette Schema aller lokalen Tabellen ab.
  Future<DatabaseSchema> getFullSchema() async {
    // 1. Alle Tabellen
    final tables = await _db.select(
      "SELECT name FROM sqlite_master "
      "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );

    final result = <TableSchema>[];
    for (final t in tables) {
      final name = t['name'] as String;

      // 2. Spalten
      final columns = await _db.select('PRAGMA table_info("$name")');
      final Set<ColumnSchema> columnSet = columns
          .map(
            (c) => ColumnSchema(
              name: c['name'] as String,
              type: (c['type'] as String?) ?? '',
              notNull: (c['notnull'] as int?) == 1,
              defaultValue: c['dflt_value'] as String?,
              isPrimaryKey: (c['pk'] as int?) == 1,
            ),
          )
          .toSet();

      result.add(TableSchema(name, columnSet));
    }

    return DatabaseSchema.fromSet(result.toSet());
  }

  @override
  Future<T?> add<T extends DbEntry>(T entry) async {
    T? ret;
    if (entry.id.isNotEmpty) {
      talker.showError('SQLite dbUpdateEntry<T> failed', 'id is not empty', stackTrace: StackTrace.current);
      return null;
    }

    final id = Util.generateUuid();
    final updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    final timestamp = await getTZDateTimeNow();
    //talker.verbose('dbAddEntry: $T \n${StackTrace.current}');
    try {
      switch (T) {
        case DeviceEntry:
          //talker.verbose('dbAddEntry (310): $T');
          ret = await _deviceEntryDb.add(entry as DeviceEntry) as T?;
          if (ret != null) {
            _sigDbChanged.addIfOpen(timestamp);
          }
          break;
        case ActivityEntry:
          //talker.verbose('dbAddEntry (315): $T');
          ret = await _noteEntryDb.add(entry as ActivityEntry) as T?;
          if (ret != null) {
            _sigDbChanged.addIfOpen(timestamp);
          }
          break;
        case LocationEntry:
          //talker.verbose('dbAddEntry (321): $T');
          ret = await _geoLocationEntryDb.add(entry as LocationEntry) as T?;
          if (ret != null) {
            _sigDbChanged.addIfOpen(timestamp);
          }
          break;
        case TimeEntry:
          //talker.verbose('dbAddEntry (326): $T');
          if (await _allowAddTimeEntry((entry as TimeEntry).actionType)) {
            final timeEntry = (entry as TimeEntry).copyWith(id: id, updatedAtMs: updatedAtMs, timestamp: timestamp);

            ret = await _timeEntryDb.add(timeEntry) as T?;
            if (ret != null) {
              if ((timeEntry.actionType == ActionType.geoIn) || (timeEntry.actionType == ActionType.geoOut)) {
                talker.verbose('timeEntry = $timeEntry');
              }
              _sigDbChanged.addIfOpen(timestamp);
            }
          }
          break;
        default:
          talker.showError('dbGetEntries()', 'Unsupported database entry type', stackTrace: StackTrace.current);
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace);
    }

    return ret;
  }

  Future<bool> _allowAddTimeEntry(ActionType actionType) async {
    final state = await getStampStatus(date: await getTZDateTimeNow());
    if (state == StampStatus.notStamped) {
      return true;
    }

    switch (actionType) {
      case ActionType.checkIn:
        return (state == StampStatus.notStamped) || (state == StampStatus.checkedOut);
      case ActionType.checkOut:
        return (state == StampStatus.notStamped) || (state == StampStatus.checkedIn);
      case ActionType.breakStart:
        return (state == StampStatus.notStamped) || (state == StampStatus.checkedIn);
      case ActionType.breakEnd:
        return (state == StampStatus.notStamped) || (state == StampStatus.paused);
      default:
        return true;
    }
  }

  StampStatus _getState(List<TimeEntry> entries) {
    var state = StampStatus.notStamped;

    for (final e in entries) {
      switch (e.actionType) {
        case ActionType.checkIn:
          if (state == StampStatus.notStamped || state == StampStatus.checkedOut) {
            state = StampStatus.checkedIn;
          }
          break;

        case ActionType.checkOut:
          if (state == StampStatus.notStamped || state == StampStatus.checkedIn) {
            state = StampStatus.checkedOut;
          }
          break;

        case ActionType.breakStart:
          if (state == StampStatus.notStamped || state == StampStatus.checkedIn) {
            state = StampStatus.paused;
          }
          break;

        case ActionType.breakEnd:
          if (state == StampStatus.notStamped || state == StampStatus.paused) {
            state = StampStatus.checkedIn;
          }
          break;

        default:
          break;
      }
    }

    return state;
  }

  @override
  Future<StampState> getStampState({required tz.TZDateTime date}) async {
    try {
      final fromMs = DateTime(date.year, date.month, date.day).millisecondsSinceEpoch;
      final toMs = DateTime(date.year, date.month, date.day, 23, 59, 59, 999).millisecondsSinceEpoch;
      final entries = await getEntries<TimeEntry>(fromMs: fromMs, toMs: toMs, deleted: false);
      final activities = await getEntries<ActivityEntry>();

      var status = StampStatus.notStamped;
      String? activityName;

      for (final e in entries) {
        if (e.actionType == ActionType.activityChange) {
          if (e.activityId != ActivityEntry.noneId) {
            activityName = _resolveActivity(e.activityId, activities);
          }
          continue;
        }

        switch (e.actionType) {
          case ActionType.checkIn:
            status = StampStatus.checkedIn;
            break;
          case ActionType.checkOut:
            status = StampStatus.checkedOut;
            break;
          case ActionType.breakStart:
            status = StampStatus.paused;
            break;
          case ActionType.breakEnd:
            status = StampStatus.checkedIn;
            break;
          default:
            break;
        }
      }

      return StampState(status: status, activityName: activityName);
    } catch (e, st) {
      await Util.showError(cap.getStampStateErrorTitle, '$e', stackTrace: st);
      return const StampState(status: StampStatus.notStamped);
    }
  }

  String? _resolveActivity(String? id, List<ActivityEntry> activities) {
    if (id == null) return null;
    for (final a in activities) {
      if (a.id == id) return a.name;
    }
    return id;
  }

  @override
  Future<T?> recv<T extends DbEntry>(T entry) async {
    T? ret;
    if (entry.id.isEmpty) {
      talker.showError('SQLite dbUpdateEntry<T> failed', 'id is empty', stackTrace: StackTrace.current);
      return null;
    }
    try {
      switch (T) {
        case DeviceEntry:
          ret = await _deviceEntryDb.recv(entry as DeviceEntry) as T?;
          break;
        case ActivityEntry:
          ret = await _noteEntryDb.recv(entry as ActivityEntry) as T?;
          break;
        case LocationEntry:
          ret = await _geoLocationEntryDb.recv(entry as LocationEntry) as T?;
          break;
        case TimeEntry:
          ret = await _timeEntryDb.recv(entry as TimeEntry) as T?;
          break;
        default:
          talker.showError('dbGetEntries()', 'Unsupported database entry type', stackTrace: StackTrace.current);
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace);
    }

    return ret;
  }

  @override
  Future<T?> getById<T extends DbEntry>(String id) async {
    T? ret;
    if (id.isEmpty) {
      talker.showError('SQLite dbUpdateEntry<T> failed', 'id is empty', stackTrace: StackTrace.current);
      return null;
    }
    try {
      switch (T) {
        case DeviceEntry:
          ret = await _deviceEntryDb.getById(id) as T?;
          break;
        case ActivityEntry:
          ret = await _noteEntryDb.getById(id) as T?;
          break;
        case LocationEntry:
          ret = await _geoLocationEntryDb.getById(id) as T?;
          break;
        case TimeEntry:
          ret = await _timeEntryDb.getById(id) as T?;
          break;
        default:
          talker.showError('dbGetEntries()', 'Unsupported database entry type', stackTrace: StackTrace.current);
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace);
    }
    return ret;
  }

  @override
  Future<T?> getByName<T extends DbEntry>(String name) async {
    T? ret;
    if (name.isEmpty) {
      talker.showError('SQLite dbUpdateEntry<T> failed', 'name is empty', stackTrace: StackTrace.current);
      return null;
    }
    try {
      switch (T) {
        case DeviceEntry:
          ret = await _deviceEntryDb.getByName(name) as T?;
          break;
        case ActivityEntry:
          ret = await _noteEntryDb.getByName(name) as T?;
          break;
        case LocationEntry:
          ret = await _geoLocationEntryDb.getByName(name) as T?;
          break;
        case TimeEntry:
          ret = await _timeEntryDb.getByName(name) as T?;
          break;
        default:
          talker.showError('dbGetEntries()', 'Unsupported database entry type', stackTrace: StackTrace.current);
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace);
    }
    return ret;
  }

  @override
  Future<StampStatus> getStampStatus({required tz.TZDateTime date}) async {
    final fromMs = DateTime(date.year, date.month, date.day).millisecondsSinceEpoch;
    final toMs = DateTime(date.year, date.month, date.day, 23, 59, 59, 999).millisecondsSinceEpoch;
    final dbEntries = await _timeEntryDb.get(deleted: false, fromMs: fromMs, toMs: toMs);
    final state = _getState(dbEntries);
    //talker.verbose('getStampStatus: state=$state\ndbEntries=$dbEntries');
    return state;
  }
}
