import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import '../db_entries/db_entry.dart';
import '../stamp_status.dart';
import '../inc/i_time_app.dart';

/// UI-facing data store interface for time tracking.
///
/// Implemented by both native SQLite storage and web clients so widgets
/// can interact with either backend uniformly.
abstract interface class ITimekeeperDb {
  String get fileName;
  Future<DatabaseStartupResult> open();
  Future<DatabaseStartupResult> recover(DatabaseRecoveryAction action);
  Future<void> initialize();
  Future<void> close();

  Future<void> backupDatabase();

  Stream<tz.TZDateTime> get sigDbChanged;

  DbCheckResult get isValid;

  // ---- Device and Activities ----
  Future<List<T>> getEntries<T extends DbEntry>({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
    bool? addressMissing,
  });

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
  });

  Future<T?> add<T extends DbEntry>(T entry);
  Future<T?> recv<T extends DbEntry>(T entry);
  Future<T?> getById<T extends DbEntry>(String id);
  Future<T?> getByName<T extends DbEntry>(String name);

  Future<StampStatus> getStampStatus({required tz.TZDateTime date});
  Future<StampState> getStampState({required tz.TZDateTime date});
}

/// Result of opening and validating the local database.
abstract class DatabaseStartupResult {
  const DatabaseStartupResult();
}

class DatabaseStartupReady extends DatabaseStartupResult {
  const DatabaseStartupReady();
}

class DatabaseStartupRecoveryRequired extends DatabaseStartupResult {
  final DatabaseRecoveryReason reason;
  final String message;

  const DatabaseStartupRecoveryRequired({required this.reason, required this.message});
}

class DatabaseStartupAborted extends DatabaseStartupResult {
  const DatabaseStartupAborted();
}

class DatabaseStartupFailed extends DatabaseStartupResult {
  final Object error;
  final StackTrace stackTrace;

  const DatabaseStartupFailed(this.error, this.stackTrace);
}

enum DatabaseRecoveryReason { migrationFailed, schemaMismatch, schemaCreationFailed }

enum DatabaseRecoveryAction { reset, abort }

/// Outcome of the local database integrity and schema check.
enum DbCheckResult {
  none,

  /// Check passed without issues.
  ok,

  /// Integrity check failed and the user aborted recovery.
  integrityAborted,

  /// Failed to rebuild the database after an integrity error.
  rebuildFailed,

  /// Schema mismatch detected and the user aborted reset.
  schemaAborted,

  /// Failed to reset the database after a schema mismatch.
  resetFailed,
}

/*
    final entries = TimeEntry.fromSQLiteListOfMaps(response);
    entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return entries.cast<T>();
*/
