import 'dart:convert';

import 'package:supabase/supabase.dart' as sb;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../database_schema.dart' as schema;
import '../db_description.dart';
import '../../inc/i_database_wrapper.dart';
import '../../inc/i_remote_db.dart';
import '../../util.dart';

IDatabaseWrapperSupabase newRemoteDatabase(String url, String key) => SupabaseSqlWrapper(url, key);

class SupabaseSqlWrapper implements IDatabaseWrapperSupabase {
  late final SupabaseClient _client;
  String _jwtRole = 'unknown';
  RealtimeChannel? _realtimeChannel;

  SupabaseSqlWrapper(String url, String key) {
    try {
      _client = sb.SupabaseClient(url, key);
    } catch (e, stackTrace) {
      talker.showError('Supabase: client initialization', '$e', stackTrace: stackTrace);
      throw StateError('Supabase client initialization failed. Ensure valid credentials are provided.');
    }
    _jwtRole = _readJwtRole(key);
  }

  bool get isServiceRole => _jwtRole == 'service_role';

  String _readJwtRole(String key) {
    if (key.startsWith('sb_secret_')) {
      return 'service_role';
    }
    if (key.startsWith('sb_publishable_')) {
      return 'anon';
    }
    try {
      final parts = key.split('.');
      if (parts.length != 3) return 'unknown';
      final payload = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        return decoded['role']?.toString() ?? 'unknown';
      }
    } catch (e, stackTrace) {
      talker.showError('Supabase: JWT role inspection', '$e', stackTrace: stackTrace);
    }
    return 'unknown';
  }

  SupabaseClient? get client => _client;

  @override
  Future<Set<String>> getRegisteredRpcFunctions() async {
    final available = <String>{};

    Future<void> probe(String rpcName, Future<dynamic> Function() call) async {
      try {
        await call();
        available.add(rpcName);
        //talker.verbose('Supabase RPC registered: $rpcName');
      } catch (e, stackTrace) {
        if (e is sb.PostgrestException && (e.code == 'PGRST202' || e.code == '42501')) {
          talker.showError('Supabase RPC verification: $rpcName', '$e', stackTrace: stackTrace);
          return;
        }
        rethrow;
      }
    }

    await probe('get_server_now', () => _client.rpc('get_server_now'));
    await probe('get_schema_table_names', () => _client.rpc('get_schema_table_names'));
    await probe(
      'get_schema_for_single_table',
      () => _client.rpc('get_schema_for_single_table', params: {'p_table_name': tableNameDevice}),
    );
    await probe('sql', () => _client.rpc('sql', params: {'sql': 'SELECT 1'}));
    return available;
  }

  @override
  String get dbFullPath => '';

  @override
  Future<void> initialize() async {
    debugLoginLevel(_client);
    //talker.info('Supabase client: JWT role $_jwtRole');
  }

  @override
  Future<void> execute(String sql, [List<Object?> arguments = const []]) async {
    try {
      await _client.rpc('sql', params: {'sql': _bindSqlArguments(sql, arguments)});
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: legacy sql execute', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> select(String sql, [List<Object?> arguments = const []]) async {
    try {
      final response = await _client.rpc('sql', params: {'sql': _bindSqlArguments(sql, arguments)});
      return (response as List<dynamic>).map((row) => Map<String, dynamic>.from(row as Map)).toList();
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: legacy sql select', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  String _bindSqlArguments(String sql, List<Object?> arguments) {
    var bound = sql;
    for (final argument in arguments) {
      bound = bound.replaceFirst('?', _toSqlLiteral(argument));
    }
    return bound;
  }

  String _toSqlLiteral(Object? argument) {
    if (argument == null) return 'NULL';
    if (argument is num) return argument.toString();
    if (argument is bool) return argument ? 'TRUE' : 'FALSE';
    return "'${argument.toString().replaceAll("'", "''")}'";
  }

  Future<dynamic> rpc(String cmd) async {
    return await _client.rpc(cmd);
  }

  Future<bool> _rowExists(String tableName, String id) async {
    final response = await _client.from(tableName).select('id').eq('id', id).limit(1);
    return (response as List<dynamic>).isNotEmpty;
  }

  @override
  Future<DateTime?> getServerTime() async {
    try {
      final result = await _client.rpc('get_server_now');
      return DateTime.parse(result as String);
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: get_server_now', '$e', stackTrace: stackTrace);
      return null;
    }
  }

  Future<List<String>> _getTableNames() async {
    try {
      final List<String> ret = [];
      final List<dynamic> response = await _client.rpc('get_schema_table_names');
      final entries = List<String>.from(response);
      for (final String entry in entries) {
        if (entry != 'v_database_schema_helper') {
          ret.add(entry);
        }
      }
      return ret;
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: get_schema_table_names', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<Set<schema.ColumnSchema>> _getTableSchema(String tableName) async {
    try {
      final Set<schema.ColumnSchema> set = {};
      final List<dynamic> response = await _client.rpc(
        'get_schema_for_single_table',
        params: {'p_table_name': tableName},
      );
      for (final dynamic entry in response) {
        String name = '';
        String type = '';
        bool notNull = false;
        String? defaultValue;
        bool isPrimaryKey = false;
        for (final pair in entry.entries) {
          switch (pair.key) {
            case 'name':
              name = pair.value;
            case 'type':
              type = pair.value;
            case 'notNull':
              notNull = pair.value;
            case 'defaultValue':
              defaultValue = pair.value;
            case 'isPrimaryKey':
              isPrimaryKey = pair.value;
            default:
              return {};
          }
        }
        set.add(
          schema.ColumnSchema(
            name: name,
            type: type,
            notNull: notNull,
            defaultValue: defaultValue,
            isPrimaryKey: isPrimaryKey,
          ),
        );
      }
      return set;
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: get_schema_for_single_table ($tableName)', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  @override
  Future<schema.DatabaseSchema> getFullSchema() async {
    final tables = await _getTableNames();
    final Set<schema.TableSchema> columnSet = {};
    for (final name in tables) {
      final columns = await _getTableSchema(name);
      columnSet.add(schema.TableSchema(name, columns));
    }
    return schema.DatabaseSchema.fromSet(columnSet);
  }

  @override
  Future<dynamic> dropTable(String tableName) async {
    if (!isServiceRole) {
      const message = 'Supabase drop-table RPC requires the service_role JWT.';
      talker.showError('Supabase admin: admin_drop_table ($tableName)', message, stackTrace: StackTrace.current);
      throw StateError(message);
    }
    //talker.info('Supabase admin: admin_drop_table ($tableName) using JWT role $_jwtRole');
    try {
      return await _client.rpc('admin_drop_table', params: {'p_table_name': tableName});
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: admin_drop_table ($tableName)', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  @override
  Future<dynamic> createTable(String tableName, String sql) async {
    if (!isServiceRole) {
      const message = 'Supabase create-table RPC requires the service_role JWT.';
      talker.showError('Supabase admin: admin_create_table ($tableName)', message, stackTrace: StackTrace.current);
      throw StateError(message);
    }
    //talker.info('Supabase admin: admin_create_table ($tableName) using JWT role $_jwtRole');
    try {
      return await _client.rpc('admin_create_table', params: {'table_name': tableName, 'column_definitions': sql});
    } catch (e, stackTrace) {
      talker.showError('Supabase RPC: admin_create_table ($tableName)', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() async {}

  void debugLoginLevel(SupabaseClient client) {
    final session = client.auth.currentSession;
    if (session == null) {
      final authHeader = client.headers['Authorization'] ?? '';
      if (authHeader.startsWith('Bearer ')) {
        final token = authHeader.substring(7);
        try {
          final parts = token.split('.');
          if (parts.length == 3) {
            final payload = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
            jsonDecode(payload);
          }
        } catch (e, stackTrace) {
          talker.showError('Supabase: login-level token inspection', '$e', stackTrace: stackTrace);
        }
      }
    }
  }

  @override
  Future<void> add<T extends DbEntry>(T entry) async {
    if (entry is DeviceEntry) {
      //   await _deviceEntryDb.add(entry);
      return;
    }
    if (entry is ActivityEntry) {
      //   await _noteEntryDb.add(entry);
      return;
    }
    if (entry is LocationEntry) {
      //   await _geoLocationEntryDb.add(entry);
      return;
    }
    if (entry is TimeEntry) {
      //  await _timeEntryDb.add(entry);
      return;
    }
    throw ArgumentError('Unsupported database entry type: ${StackTrace.current}');
  }

  @override
  Future<void> send<T extends DbEntry>(T entry) async {
    if (entry is DeviceEntry) {
      await _upsertDevice(entry);
      return;
    }
    if (entry is ActivityEntry) {
      await _upsertActivity(entry);
      return;
    }
    if (entry is! TimeEntry) {
      throw ArgumentError('Unsupported database entry type: ${StackTrace.current}');
    }
    try {
      final values = <String, dynamic>{
        'id': entry.id,
        'device_id': entry.deviceId,
        'activity_id': entry.activityId,
        'timestamp_ms': entry.timestamp.millisecondsSinceEpoch,
        'timezone': entry.timestamp.location.name,
        'action_type': entry.actionType.value,
        'deleted': entry.deleted,
      };
      if (await _rowExists(tableNameTime, entry.id)) {
        await _client.from(tableNameTime).update(values).eq('id', entry.id);
      } else {
        await _client.from(tableNameTime).insert(values);
      }
    } catch (e, stackTrace) {
      talker.showError('Supabase upsert: $tableNameTime\n$entry', '$e', stackTrace: stackTrace);
      markDisconnected();
      rethrow;
    }
  }

  Future<void> _upsertDevice(DeviceEntry device) async {
    try {
      final values = <String, dynamic>{'id': device.id, 'name': device.name};
      if (await _rowExists(tableNameDevice, device.id)) {
        await _client.from(tableNameDevice).update(values).eq('id', device.id);
      } else {
        await _client.from(tableNameDevice).insert(values);
      }
    } catch (e, stackTrace) {
      talker.showError('Supabase upsert: $tableNameDevice', '$e', stackTrace: stackTrace);
      markDisconnected();
      rethrow;
    }
  }

  Future<void> _upsertActivity(ActivityEntry activity) async {
    try {
      final values = <String, dynamic>{'id': activity.id, 'name': activity.name, 'color': activity.color};
      if (await _rowExists(tableNameInfo, activity.id)) {
        await _client.from(tableNameInfo).update(values).eq('id', activity.id);
      } else {
        await _client.from(tableNameInfo).insert(values);
      }
    } catch (e, stackTrace) {
      talker.showError('Supabase upsert: $tableNameInfo', '$e', stackTrace: stackTrace);
      markDisconnected();
      rethrow;
    }
  }

  Future<List<TimeEntry>> readNewEntries(DateTime readCursor) async {
    try {
      final startMs = readCursor.millisecondsSinceEpoch;
      final response =
          (await _client
                  .from(tableNameTime)
                  .select()
                  .filter('last_modified', 'gt', startMs)
                  .order('last_modified', ascending: true))
              .cast<Map<String, dynamic>>();

      final entries = TimeEntry.fromSQLiteListOfMaps(response);
      entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      return entries;
    } catch (e, stackTrace) {
      talker.showError('Supabase read: $tableNameTime', '$e', stackTrace: stackTrace);
      markDisconnected();
      rethrow;
    }
  }

  @override
  Future<List<T>> getEntries<T extends DbEntry>({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
  }) async {
    throw UnsupportedError('Remote entry reads are handled by RemoteDb.');
  }

  @override
  Future<T?> getEntry<T extends DbEntry>(String id) async {
    return null;
  }

  void markDisconnected() {}

  void subscribe() {
    _realtimeChannel = _client.channel('public:$tableNameTime');

    for (final event in [sb.PostgresChangeEvent.insert, sb.PostgresChangeEvent.update, sb.PostgresChangeEvent.delete]) {
      _realtimeChannel?.onPostgresChanges(
        event: event,
        schema: 'public',
        table: tableNameTime,
        callback: (pgEvent) => addPostgresChange(pgEvent.eventType.toDomain()),
      );
    }
    _realtimeChannel!.subscribe((status, error) {});
  }

  @override
  void unsubscribe() {
    _realtimeChannel?.unsubscribe();
    _realtimeChannel = null;
  }

  void addPostgresChange(RealtimeEventType type) {}
}

// --- Realtime Domain Mapping: SDK <-> Domain ---

extension RealtimeEventTypeMapper on RealtimeEventType {
  /// Maps domain [RealtimeEventType] to Supabase SDK [sb.PostgresChangeEvent].
  sb.PostgresChangeEvent toSdk() {
    switch (this) {
      case RealtimeEventType.all:
        return sb.PostgresChangeEvent.all;
      case RealtimeEventType.insert:
        return sb.PostgresChangeEvent.insert;
      case RealtimeEventType.update:
        return sb.PostgresChangeEvent.update;
      case RealtimeEventType.delete:
        return sb.PostgresChangeEvent.delete;
    }
  }
}

extension SdkEventMapper on sb.PostgresChangeEvent {
  /// Maps Supabase SDK [sb.PostgresChangeEvent] to domain [RealtimeEventType].
  RealtimeEventType toDomain() {
    switch (this) {
      case sb.PostgresChangeEvent.all:
        return RealtimeEventType.all;
      case sb.PostgresChangeEvent.insert:
        return RealtimeEventType.insert;
      case sb.PostgresChangeEvent.update:
        return RealtimeEventType.update;
      case sb.PostgresChangeEvent.delete:
        return RealtimeEventType.delete;
    }
  }
}
