import 'dart:async';

import '../db/database_schema.dart';
import '../db_entries/db_entry.dart';
export '../db_entries/db_entry.dart';
export '../db_entries/time_entry.dart';
export '../db_entries/device_entry.dart';
export '../db_entries/activity_entry.dart';
export '../db_entries/location_entry.dart';

/// Abstraction layer for local (SQLite/WASM) and remote (Supabase) database
/// backends.
abstract class IDatabaseWrapper extends IDataBaseWrapperCmd {
  String get dbFullPath;

  /// managing library
  Future<void> initialize();
  Future<void> close();
  Future<void> dispose();
  void unsubscribe();

  /// managing database
  //  Future<DatabaseSchema> getFullSchema();
  Future<dynamic> dropTable(String tableName);
  //  Future<dynamic> createTable(String tableName, String sql);
}

abstract class IDataBaseWrapperCmd {
  Future<void> execute(String sql, [List<Object?> arguments = const []]);
  Future<List<Map<String, dynamic>>> select(String sql, [List<Object?> arguments = const []]);
}

abstract class IDatabaseWrapperSqlite extends IDatabaseWrapper {
  //Future<void> recv<T extends DbEntry>(T entry);
}

abstract class IDatabaseWrapperSupabase extends IDatabaseWrapper {
  Future<List<T>> getEntries<T extends DbEntry>({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
  });

  Future<T?> getEntry<T extends DbEntry>(String id);

  Future<void> add<T extends DbEntry>(T entry);

  Future<DatabaseSchema> getFullSchema();
  //  Future<dynamic> dropTable(String tableName);
  Future<dynamic> createTable(String tableName, String sql);

  Future<DateTime?> getServerTime();
  Future<Set<String>> getRegisteredRpcFunctions();
  Future<void> send<T extends DbEntry>(T entry);
}

/*
void switchCase(){
    try{
      switch (T) {
        case DeviceEntry:
          // _deviceEntryDb.delete(id);
        case ActivityEntry:
          // _noteEntryDb.delete(id);
        case LocationEntry:
          // _geoLocationEntryDb.delete(id);
        case TimeEntry:
          // _timeEntryDb.delete(id);
        default:
          talker.showError('dbGetEntries()', 'Unsupported database entry type', stackTrace: StackTrace.current);
      }
    } catch (error, stackTrace) {
      talker.showError('SQLite dbGetEntries<LocationEntry> failed', '$error', stackTrace: stackTrace,
      );
    }

    return [];
}
*/
