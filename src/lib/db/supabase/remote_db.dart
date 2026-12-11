import 'dart:async';

import '../../app_settings.dart';
import '../../connectivity_monitor.dart';
import '../database_schema.dart';
import '../db_description.dart';
import '../../inc/i_database_wrapper.dart';
import '../../inc/i_remote_db.dart';
import '../../inc/i_time_app.dart';
import '../../platform/platform.dart';
import '../../util.dart';

/// Thrown when a read/write operation targets the remote database before
/// the connection has reached [RemoteDbState.online].
class SyncBlockedException implements Exception {
  final String message;
  const SyncBlockedException(this.message);
  @override
  String toString() => 'SyncBlockedException: $message';
}

IRemoteDb newRemoteDb(ITimeApp iApp) => RemoteDb(iApp);

/// Manages access and lifecycle for the remote database (Supabase/PostgREST).
///
/// Uses dedicated client instances rather than `Supabase.initialize()` so
/// endpoint URLs and keys can be switched dynamically at runtime:
/// - **User client** (anon key): persistent client for sync operations.
/// - **Admin client** (service_role): transient client for DDL schema checks
///   and resets when a service key is configured.
class RemoteDb implements IRemoteDb {
  String _url = '';
  String _key = '';
  String _serviceKey = '';
  final String _email = '';
  final String _password = '';

  /// Cached setting indicating whether remote connections are enabled.
  bool _remoteDbEnabled = false;

  IDatabaseWrapperSupabase? _userClient;
  IDatabaseWrapperSupabase? get userClient => _userClient;

  // --- Connectivity ---
  /// Last known device network availability (`true` = online).
  /// Distinct from [isDbOnline], which tracks the remote database handshake state.
  bool _connectivityOnline = false;

  /// Re-entrancy guard preventing concurrent [_start] executions.
  bool _configuring = false;

  final StreamController<RemoteDbState> _statusController = StreamController<RemoteDbState>.broadcast();
  final StreamController<DateTime> _serverTimeController = StreamController<DateTime>.broadcast();

  RemoteDbState _currentStatus = RemoteDbState.none;

  /// Returns `true` only when the remote database connection and schema are
  /// verified and ready for read/write sync operations.
  @override
  bool get isDbOnline => _currentStatus == RemoteDbState.online;

  void _requireOnline() {
    if (_currentStatus != RemoteDbState.online) {
      throw SyncBlockedException(
        'RemoteDb is not online (status: $_currentStatus). '
        'Read/write access blocked.',
      );
    }
  }

  Future<void> _requireUserClient() async {
    if (_userClient == null) {
      throw const SyncBlockedException('_userClient is null');
    }
  }

  final StreamController<RealtimeEventType> _postgresChangesController =
      StreamController<RealtimeEventType>.broadcast();
  final StreamController<RemoteDbRequest> _requestController = StreamController<RemoteDbRequest>.broadcast();

  @override
  Stream<RealtimeEventType> get sigPostgresChanges => _postgresChangesController.stream;

  @override
  Stream<RemoteDbRequest> get sigRequests => _requestController.stream;

  // ignore: unused_field
  final ITimeApp _iApp;
  RemoteDb(ITimeApp app) : _iApp = app;

  // ================= Status & Streams =================

  @override
  Stream<RemoteDbState> get sigStatus => _statusController.stream;

  @override
  Stream<DateTime> get sigServerTimeAvailable => _serverTimeController.stream;

  // ================= Initialization =================

  @override
  Future<void> initialize() async {
    // Connection setup and schema validation are deferred to start().
  }

  // ================= Settings / Connectivity =================

  /// Re-establishes the remote connection if relevant settings change while online.
  @override
  Future<void> onSettingsChanged(SettingsChange settings) async {
    bool changed = false;
    switch (settings) {
      case SettingsChange.apiUrl:
        changed = AppSettings.apiUrl != _url;
        break;
      case SettingsChange.anonKey:
        changed = AppSettings.anonKey != _key;
        break;
      case SettingsChange.serviceRole:
        changed = AppSettings.serviceRole != _serviceKey;
        break;
      case SettingsChange.dbEnabled:
        changed = AppSettings.remoteDbEnabled != _remoteDbEnabled;
        break;
      case SettingsChange.email:
        changed = AppSettings.email != _email;
        break;
      case SettingsChange.password:
        changed = AppSettings.password != _password;
        break;
      case SettingsChange.userName:
      case SettingsChange.userId:
      case SettingsChange.geoLocationEnabled:
      case SettingsChange.geoLocationIntervals:
      case SettingsChange.geoLocationHighFrequencyRange:
      case SettingsChange.nominatimBaseUrl:
      case SettingsChange.reverseAddressResolutionEnabled:
      case SettingsChange.automaticStampingEnabled:
        return;
    }
    if (changed && _connectivityOnline) {
      _start(_connectivityOnline);
    }
  }

  @override
  void onConnectivityStateChanged(ConnectivityState state) {
    final isOnline = state == ConnectivityState.online;
    if (isOnline == _connectivityOnline) return;
    _connectivityOnline = isOnline;

    if (isOnline) {
      if (_currentStatus != RemoteDbState.none && _currentStatus != RemoteDbState.online) {
        _start(_connectivityOnline);
      }
    } else {
      _teardownConnection();
      _emitStatus(RemoteDbState.disconnected);
    }
  }

  // ================= Lifecycle =================

  @override
  Future<void> start(bool isOnline) async {
    if (isOnline) {
      await _start(isOnline);
    } else {
      _emitStatus(RemoteDbState.disconnected);
    }
  }

  Future<void> _start(bool isOnline) async {
    if (_configuring) return;
    _configuring = true;

    try {
      _connectivityOnline = isOnline;
      _remoteDbEnabled = AppSettings.remoteDbEnabled;
      _url = AppSettings.apiUrl ?? '';
      _key = AppSettings.anonKey ?? '';
      _serviceKey = AppSettings.serviceRole ?? '';

      // Fall back to local-only mode if disabled or unconfigured.
      if (!_remoteDbEnabled || _url.isEmpty || _key.isEmpty) {
        _teardownConnection();
        _emitStatus(RemoteDbState.disconnected);
        return;
      }

      _teardownConnection();
      _userClient = openRemoteDatabaseSupabase(_url, _key);
      await _userClient?.initialize();
      final IDatabaseWrapperSupabase? adminClient = _serviceKey.isEmpty
          ? null
          : openRemoteDatabaseSupabase(_url, _serviceKey);
      await adminClient?.initialize();
      _emitStatus(RemoteDbState.connecting);

      try {
        final registeredRpcs = await _userClient!.getRegisteredRpcFunctions();
        const requiredRpcs = <String>{'get_server_now', 'get_schema_table_names', 'get_schema_for_single_table', 'sql'};
        final missingRpcs = requiredRpcs.difference(registeredRpcs).toList()..sort();
        //final availableRpcs = requiredRpcs.intersection(registeredRpcs).toList()
        //  ..sort();
        //talker.info(
        //   'Supabase RPC verification: '
        //   'available=${availableRpcs.join(', ')}; '
        //   'missing=${missingRpcs.isEmpty ? 'none' : missingRpcs.join(', ')}',
        // );
        if (missingRpcs.isNotEmpty) {
          final message =
              'Missing or inaccessible Supabase RPC functions: '
              '${missingRpcs.join(', ')}';
          AppSettings.remoteDbEnabled = false;
          talker.showError('Supabase: RPC registration verification', message, stackTrace: StackTrace.current);
          _emitRequest(RemoteDbRequest.information(message));
          _teardownConnection();
          _emitStatus(RemoteDbState.error);
          return;
        }
      } catch (e, stackTrace) {
        AppSettings.remoteDbEnabled = false;
        talker.showError('Supabase: RPC registration verification', '$e', stackTrace: stackTrace);
        _emitRequest(RemoteDbRequest.information('$e'));
        _teardownConnection();
        _emitStatus(RemoteDbState.error);
        return;
      }

      DatabaseSchema remoteTables = await _userClient!.getFullSchema();
      remoteTables = await _addMissingLocationAddressColumn(remoteTables, adminClient);

      final appTableNames = DbDescription.remoteSchema.tables.map((table) => table.name).toSet();
      DatabaseSchema appRemoteTables = DatabaseSchema.fromSet(
        remoteTables.tables.where((table) => appTableNames.contains(table.name)).toSet(),
      );

      bool bSchemaEmpty = appRemoteTables.isEmpty();
      bool bSchemaValid = DbDescription.remoteSchema == appRemoteTables;
      if (!bSchemaValid && (adminClient == null)) {
        _emitRequest(RemoteDbRequest.information('No service role is configured for remote schema management.'));
        return;
      }

      if (!bSchemaEmpty && !bSchemaValid) {
        await _userClient?.initialize();
        await adminClient?.initialize();
        final request = RemoteDbRequest.schemaMismatch('');
        _emitRequest(request);
        if (!await request.decision) {
          _emitStatus(RemoteDbState.error);
          AppSettings.remoteDbEnabled = false;
          throw Exception('Remote schema mismatch, Remote DB disabled');
        }

        for (final table in remoteTables.tables) {
          final String tableName = table.name;
          if (!appTableNames.contains(tableName)) continue;
          try {
            await adminClient!.dropTable(tableName);
          } catch (e, stackTrace) {
            talker.showError('Supabase: drop remote table "$tableName"', '$e', stackTrace: stackTrace);
            throw StateError('Failed to drop remote table "$tableName": $e');
          }
        }

        remoteTables = await _userClient!.getFullSchema();
        appRemoteTables = DatabaseSchema.fromSet(
          remoteTables.tables.where((table) => appTableNames.contains(table.name)).toSet(),
        );
        bSchemaEmpty = appRemoteTables.isEmpty();
        bSchemaValid = DbDescription.remoteSchema == appRemoteTables;
        if (!appRemoteTables.isEmpty()) {
          _emitRequest(RemoteDbRequest.information('The remote schema could not be removed.'));
          throw StateError('Schema drop failed.');
        }
      }

      if (bSchemaEmpty && (adminClient != null)) {
        for (final table in DbDescription.remoteSchema.tables) {
          final String tableName = table.name;
          final String sql = table.toPostgresString();
          try {
            await adminClient.createTable(tableName, sql);
          } catch (e, stackTrace) {
            talker.showError(
              'Supabase: create remote table "$tableName"',
              '$e\nColumn DDL:\n$sql',
              stackTrace: stackTrace,
            );
            throw StateError('Failed to create remote table "$tableName": $e');
          }
        }

        remoteTables = await _userClient!.getFullSchema();
        appRemoteTables = DatabaseSchema.fromSet(
          remoteTables.tables.where((table) => appTableNames.contains(table.name)).toSet(),
        );
        bSchemaEmpty = appRemoteTables.isEmpty();
        bSchemaValid = DbDescription.remoteSchema == appRemoteTables;
        if (!bSchemaValid) {
          final mismatch = _describeSchemaMismatch(appRemoteTables, DbDescription.remoteSchema);
          _emitRequest(RemoteDbRequest.information('The remote schema could not be created. $mismatch'));
          throw StateError('Schema creation failed. $mismatch');
        }
      }

      //talker.info(
      //   'Supabase: remote database schema is valid '
      //   '(${appRemoteTables.tables.length} application tables verified).',
      // );
      await _getServerTime();

      _emitStatus(RemoteDbState.serverTimeReceived);
      _emitStatus(RemoteDbState.online);
    } catch (e, stackTrace) {
      talker.showError('Supabase: remote database startup', '$e', stackTrace: stackTrace);
      if (_isAuthError(e)) {
        AppSettings.remoteDbEnabled = false;
        _emitRequest(RemoteDbRequest.information('$e'));
      } else {
        _emitRequest(RemoteDbRequest.information('$e'));
      }

      _teardownConnection();
      _emitStatus(RemoteDbState.error);
    } finally {
      _configuring = false;
      if (_currentStatus == RemoteDbState.error) {
        AppSettings.remoteDbEnabled = false;
      }
    }
  }

  @override
  void stop() {
    _teardownConnection();
    _postgresChangesController.close();
    _requestController.close();
    _serverTimeController.close();
    _statusController.close();
  }

  // ================= Connection Helpers =================

  void _teardownConnection() {
    _userClient?.unsubscribe();
    _disposeUserClient();
  }

  void _disposeUserClient() {
    _userClient?.dispose();
    _userClient = null;
  }

  void _emitStatus(RemoteDbState status) {
    _currentStatus = status;
    _statusController.addIfOpen(status);
  }

  void _emitRequest(RemoteDbRequest request) {
    if (!_requestController.isClosed) _requestController.add(request);
  }

  /// Marks the remote connection as disconnected after a transport failure.
  void markDisconnected() => _emitStatus(RemoteDbState.disconnected);

  /// Forwards a realtime database event to [sigPostgresChanges].
  void addPostgresChange(RealtimeEventType type) => _postgresChangesController.addIfOpen(type);

  String _describeSchemaMismatch(DatabaseSchema actual, DatabaseSchema expected) {
    final mismatches = <String>[];

    for (final actualTable in actual.tables) {
      final exists = expected.tables.any((expectedTable) => expectedTable.name == actualTable.name);
      if (!exists) {
        mismatches.add('unexpected table "${actualTable.name}"');
      }
    }

    for (final expectedTable in expected.tables) {
      TableSchema? actualTable;
      for (final table in actual.tables) {
        if (table.name == expectedTable.name) {
          actualTable = table;
          break;
        }
      }

      if (actualTable == null) {
        mismatches.add('missing table "${expectedTable.name}"');
        continue;
      }

      for (final actualColumn in actualTable.columns) {
        final exists = expectedTable.columns.any((expectedColumn) => expectedColumn.name == actualColumn.name);
        if (!exists) {
          mismatches.add(
            'table "${expectedTable.name}" has unexpected column '
            '"${actualColumn.name}"',
          );
        }
      }

      for (final expectedColumn in expectedTable.columns) {
        ColumnSchema? actualColumn;
        for (final column in actualTable.columns) {
          if (column.name == expectedColumn.name) {
            actualColumn = column;
            break;
          }
        }

        if (actualColumn == null) {
          mismatches.add(
            'table "${expectedTable.name}" is missing column '
            '"${expectedColumn.name}"',
          );
          continue;
        }

        if (actualColumn.type != expectedColumn.type ||
            actualColumn.notNull != expectedColumn.notNull ||
            actualColumn.defaultValue != expectedColumn.defaultValue ||
            actualColumn.isPrimaryKey != expectedColumn.isPrimaryKey) {
          mismatches.add(
            'table "${expectedTable.name}" has mismatched column '
            '"${expectedColumn.name}" '
            '(actual: ${_describeColumn(actualColumn)}, '
            'expected: ${_describeColumn(expectedColumn)})',
          );
        }
      }
    }

    if (mismatches.isEmpty) {
      return 'No table or column difference was detected '
          '(actual has ${actual.tables.length} tables / '
          '${actual.tables.fold<int>(0, (count, table) => count + table.columns.length)} columns; '
          'expected has ${expected.tables.length} tables / '
          '${expected.tables.fold<int>(0, (count, table) => count + table.columns.length)} columns).';
    }
    return 'Mismatch: ${mismatches.join('; ')}.';
  }

  Future<DatabaseSchema> _addMissingLocationAddressColumn(
    DatabaseSchema remoteSchema,
    IDatabaseWrapperSupabase? adminClient,
  ) async {
    if (adminClient == null) return remoteSchema;
    TableSchema? locationTable;
    for (final table in remoteSchema.tables) {
      if (table.name == tableNameLocation) {
        locationTable = table;
        break;
      }
    }
    if (locationTable == null || locationTable.columns.any((column) => column.name == 'address')) {
      return remoteSchema;
    }

    await adminClient.execute('ALTER TABLE $tableNameLocation ADD COLUMN IF NOT EXISTS address text');
    return _userClient!.getFullSchema();
  }

  String _describeColumn(ColumnSchema column) {
    final parts = <String>['type=${column.type}', 'notNull=${column.notNull}', 'primaryKey=${column.isPrimaryKey}'];
    if (column.defaultValue != null) {
      parts.add('default=${column.defaultValue}');
    }
    return parts.join(', ');
  }

  bool _isAuthError(Object e) {
    final msg = e.toString().toLowerCase();
    return msg.contains('401') ||
        msg.contains('unauthorized') ||
        msg.contains('invalid api key') ||
        msg.contains('invalid login');
  }

  // ================= Delegated Operations =================

  @override
  Future<void> add<T extends DbEntry>(T entry) async {
    _requireOnline();
    await _requireUserClient();
    return _userClient!.add(entry);
  }

  @override
  Future<void> send<T extends DbEntry>(T entry) async {
    _requireOnline();
    await _requireUserClient();
    return _userClient!.send(entry);
  }

  /// Reads all device entries from the server.
  @override
  Future<List<T>> getEntries<T extends DbEntry>({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
  }) async {
    _requireOnline();
    _requireUserClient();
    return _userClient!.getEntries<T>();
  }

  @override
  Future<T?> getEntry<T extends DbEntry>(String id) async {
    _requireOnline();
    _requireUserClient();
    return await _userClient!.getEntry(id);
  }

  @override
  Future<DateTime?> getServerTime() async {
    _requireOnline();
    return await _getServerTime();
  }

  Future<DateTime?> _getServerTime() async {
    _requireUserClient();
    final result = await _userClient!.getServerTime();
    if (result != null) _serverTimeController.addIfOpen(result);
    return result;
  }
}
