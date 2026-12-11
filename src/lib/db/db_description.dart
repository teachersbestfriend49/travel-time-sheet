import 'database_schema.dart';

/// Central schema definitions for the local client (SQLite) and remote server
/// (PostgreSQL/Supabase).
///
/// Key differences between client and server schemas:
/// - Client tables include a `write_pending` sync flag.
/// - Server tables use native `uuid` primary keys instead of `TEXT`.
/// - Client includes an additional `sync_state` metadata table.
/// LLM note: Keep every [ColumnSchema] invocation on one line.
/// Formatting convention: keep each [ColumnSchema] entry on exactly one line.

const String tableNameDb = 'db_info';
const String tableNameTime = 'entry_time';
const String tableNameDevice = 'entry_device';
const String tableNameLocation = 'entry_location';
const String tableNameInfo = 'entry_info';

class DbDescription {
  const DbDescription._();

  // ================= Client Schema (Local SQLite) =================

  static const DatabaseSchema localSchema = DatabaseSchema({
    TableSchema(tableNameDb, {
      ColumnSchema(name: 'id', type: 'TEXT', notNull: true, isPrimaryKey: true),
      ColumnSchema(name: 'schema_version', type: 'INTEGER', notNull: true, defaultValue: '0'),
    }),
    TableSchema(tableNameDevice, {
      ColumnSchema(name: 'id', type: 'TEXT', notNull: true, isPrimaryKey: true),
      ColumnSchema(name: 'write_pending', type: 'INTEGER', notNull: true, defaultValue: '1'),
      ColumnSchema(name: 'updated_at', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'deleted', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'name', type: 'TEXT', notNull: true),
    }),
    TableSchema(tableNameInfo, {
      ColumnSchema(name: 'id', type: 'TEXT', notNull: true, isPrimaryKey: true),
      ColumnSchema(name: 'write_pending', type: 'INTEGER', notNull: true, defaultValue: '1'),
      ColumnSchema(name: 'updated_at', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'deleted', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'name', type: 'TEXT', notNull: true),
      ColumnSchema(name: 'color', type: 'TEXT'),
    }),
    TableSchema(tableNameTime, {
      ColumnSchema(name: 'id', type: 'TEXT', notNull: true, isPrimaryKey: true),
      ColumnSchema(name: 'write_pending', type: 'INTEGER', notNull: true, defaultValue: '1'),
      ColumnSchema(name: 'updated_at', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'deleted', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'timestamp_ms', type: 'INTEGER', notNull: true),
      ColumnSchema(name: 'timezone', type: 'TEXT', notNull: true),
      ColumnSchema(name: 'device_id', type: 'TEXT', notNull: true),
      ColumnSchema(name: 'activity_id', type: 'TEXT'),
      ColumnSchema(name: 'action_type', type: 'INTEGER', notNull: true),
    }),
    TableSchema(tableNameLocation, {
      ColumnSchema(name: 'id', type: 'TEXT', notNull: true, isPrimaryKey: true),
      ColumnSchema(name: 'write_pending', type: 'INTEGER', notNull: true, defaultValue: '1'),
      ColumnSchema(name: 'updated_at', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'deleted', type: 'INTEGER', notNull: true, defaultValue: '0'),
      ColumnSchema(name: 'name', type: 'TEXT', notNull: true),
      ColumnSchema(name: 'address', type: 'TEXT'),
      ColumnSchema(name: 'type', type: 'TEXT', notNull: true),
      ColumnSchema(name: 'latitude', type: 'REAL', notNull: true),
      ColumnSchema(name: 'longitude', type: 'REAL', notNull: true),
      ColumnSchema(name: 'enterRadiusMeters', type: 'REAL', notNull: true, defaultValue: '60.0'),
      ColumnSchema(name: 'exitRadiusMeters', type: 'REAL', notNull: true, defaultValue: '180.0'),
      ColumnSchema(name: 'wifiSsid', type: 'TEXT'),
      ColumnSchema(name: 'requireWifiVerification', type: 'INTEGER', notNull: true, defaultValue: '1'),
    }),
  });

  // ================= Server Schema (Remote PostgreSQL) =================

  // last_modified: set as being commited in Supabase
  // updated_at: last write wins.

  static const DatabaseSchema remoteSchema = DatabaseSchema({
    TableSchema(tableNameDevice, {
      ColumnSchema(name: 'id', type: 'uuid', notNull: true, defaultValue: 'gen_random_uuid()', isPrimaryKey: true),
      ColumnSchema(name: 'updated_at', type: 'bigint'),
      ColumnSchema(name: 'last_modified', type: 'bigint'),
      ColumnSchema(name: 'deleted', type: 'boolean', notNull: true, defaultValue: 'false'),
      ColumnSchema(name: 'name', type: 'text', notNull: true),
    }),
    TableSchema(tableNameInfo, {
      ColumnSchema(name: 'id', type: 'uuid', notNull: true, defaultValue: 'gen_random_uuid()', isPrimaryKey: true),
      ColumnSchema(name: 'updated_at', type: 'bigint'),
      ColumnSchema(name: 'last_modified', type: 'bigint'),
      ColumnSchema(name: 'deleted', type: 'boolean', notNull: true, defaultValue: 'false'),
      ColumnSchema(name: 'name', type: 'text', notNull: true),
      ColumnSchema(name: 'color', type: 'text'),
    }),
    TableSchema(tableNameTime, {
      ColumnSchema(name: 'id', type: 'uuid', notNull: true, defaultValue: 'gen_random_uuid()', isPrimaryKey: true),
      ColumnSchema(name: 'updated_at', type: 'bigint'),
      ColumnSchema(name: 'last_modified', type: 'bigint'),
      ColumnSchema(name: 'deleted', type: 'boolean', notNull: true, defaultValue: 'false'),
      ColumnSchema(name: 'timestamp_ms', type: 'bigint', notNull: true),
      ColumnSchema(name: 'timezone', type: 'text'),
      ColumnSchema(name: 'device_id', type: 'text', notNull: true),
      ColumnSchema(name: 'activity_id', type: 'text'),
      ColumnSchema(name: 'action_type', type: 'integer', notNull: true),
    }),
    TableSchema(tableNameLocation, {
      ColumnSchema(name: 'id', type: 'uuid', notNull: true, defaultValue: 'gen_random_uuid()', isPrimaryKey: true),
      ColumnSchema(name: 'updated_at', type: 'bigint'),
      ColumnSchema(name: 'last_modified', type: 'bigint'),
      ColumnSchema(name: 'deleted', type: 'boolean', notNull: true, defaultValue: 'false'),
      ColumnSchema(name: 'name', type: 'text', notNull: true),
      ColumnSchema(name: 'address', type: 'text'),
      ColumnSchema(name: 'type', type: 'text', notNull: true),
      ColumnSchema(name: 'latitude', type: 'double precision', notNull: true),
      ColumnSchema(name: 'longitude', type: 'double precision', notNull: true),
      ColumnSchema(name: 'enter_radius_meters', type: 'double precision', notNull: true, defaultValue: '60.0'),
      ColumnSchema(name: 'exit_radius_meters', type: 'double precision', notNull: true, defaultValue: '180.0'),
      ColumnSchema(name: 'wifi_ssid', type: 'text'),
      ColumnSchema(name: 'require_wifi_verification', type: 'boolean', notNull: true, defaultValue: 'true'),
    }),
  });

  /// Current database schema version used for future migrations.
  static const int currentSchemaVersion = 1;
}
