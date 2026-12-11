import '../database_schema.dart';
import '../db_description.dart';
import '../../inc/i_database_wrapper.dart';

class MigrateLocalDb {
  late IDatabaseWrapperSqlite db;

  MigrateLocalDb(this.db);

  static Future<void> runMigration(IDatabaseWrapperSqlite db, DatabaseSchema currentSchema) async {
    final hasLegacyTimeEntry = currentSchema.tables.any((t) => t.name == 'time_entry');
    if (hasLegacyTimeEntry) {
      final migration = MigrateLocalDb(db);
      await migration.migrateToStrictTables(currentSchema, DbDescription.localSchema);
    }
  }

  Future<void> migrateToStrictTables(DatabaseSchema currentSchema, DatabaseSchema localSchema) async {
    // Tables to drop and recreate empty (no data copied)
    const dropAndRecreateMappings = <({String source, String destination})>[
      (source: 'sync_state', destination: tableNameDb),
      (source: 'StampLocations', destination: tableNameLocation),
    ];

    // Tables to migrate data from legacy -> new STRICT schema
    const dataMigrationMappings = <({String source, String destination})>[
      (source: 'device', destination: tableNameDevice),
      (source: 'activity', destination: tableNameInfo),
      (source: 'time_entry', destination: tableNameTime),
    ];

    // Columns to ignore from legacy tables so SQLite applies their DEFAULT values
    const resetToDefaultCols = {'write_pending', 'updated_at'};

    //talker.verbose('Begin: MigrateLocalDb.migrateToStrictTables');

    db.execute('PRAGMA foreign_keys = OFF;');
    db.execute('BEGIN TRANSACTION;');

    try {
      // 1. Drop and recreate `sync_state` -> `db_info` and `StampLocations` -> `entry_location`
      for (final mapping in dropAndRecreateMappings) {
        final targetTable = localSchema.tables.firstWhere(
          (t) => t.name == mapping.destination,
          orElse: () => throw StateError('Target schema not found for ${mapping.destination}'),
        );

        final defs = targetTable.columns.map((c) => '  ${c.toSqliteString()}').join(',\n');
        //talker.verbose('Recreating ${mapping.source} -> ${mapping.destination}');

        db.execute('DROP TABLE IF EXISTS ${mapping.source};');
        db.execute('CREATE TABLE IF NOT EXISTS ${mapping.destination} (\n$defs\n) STRICT;');
      }

      // 2. Migrate data for `device`, `activity`, and `time_entry`
      for (final mapping in dataMigrationMappings) {
        final sourceTables = currentSchema.tables.where((t) => t.name == mapping.source).toList();
        if (sourceTables.isEmpty) continue;
        final sourceTable = sourceTables.first;

        final targetTable = localSchema.tables.firstWhere(
          (t) => t.name == mapping.destination,
          orElse: () => throw StateError('Target schema not found for ${mapping.destination}'),
        );

        final defs = targetTable.columns.map((c) => '  ${c.toSqliteString()}').join(',\n');
        final tempName = '${mapping.destination}_new';
        //talker.verbose('src: ${mapping.source}, dst: ${mapping.destination}, temp: $tempName');

        // Create the new STRICT table under a temporary name
        db.execute('CREATE TABLE $tempName (\n$defs\n) STRICT;');

        // Copy only columns that exist in the source table AND are not in `resetToDefaultCols`.
        // Omitted columns (`write_pending`, `updated_at`, or any missing legacy columns)
        // will automatically receive their schema DEFAULT values.
        final existingColNames = sourceTable.columns.map((c) => c.name).toSet();
        final colsToCopy = targetTable.columns
            .where((c) => existingColNames.contains(c.name) && !resetToDefaultCols.contains(c.name))
            .toList();

        if (colsToCopy.isNotEmpty) {
          final insertCols = colsToCopy.map((c) => c.name).join(', ');
          final selectCols = colsToCopy.map((c) => _buildSelectExpression(c)).join(', ');

          // For `time_entry`, keep only ActionType 0..6 (drop geoIn=7, geoOut=8)
          final whereClause = mapping.source == 'time_entry' && existingColNames.contains('action_type')
              ? 'WHERE CAST(action_type AS INTEGER) BETWEEN 0 AND 6'
              : '';

          db.execute('''
            INSERT INTO $tempName ($insertCols)
            SELECT $selectCols FROM ${mapping.source}
            $whereClause;
          ''');
        }

        // Drop the old source table and rename the new STRICT table to destination
        db.execute('DROP TABLE ${mapping.source};');
        db.execute('ALTER TABLE $tempName RENAME TO ${mapping.destination};');
      }

      db.execute('COMMIT;');
    } catch (e) {
      db.execute('ROLLBACK;');
      rethrow;
    } finally {
      db.execute('PRAGMA foreign_keys = ON;');
    }

    //talker.verbose('Done: MigrateLocalDb.migrateToStrictTables');
  }

  /// Builds a safe SELECT expression for a column to satisfy STRICT typing and NOT NULL constraints.
  String _buildSelectExpression(ColumnSchema col) {
    final upperType = col.type.toUpperCase();

    String expr = switch (upperType) {
      'INTEGER' || 'INT' => 'CAST(${col.name} AS INTEGER)',
      'REAL' => 'CAST(${col.name} AS REAL)',
      'TEXT' => 'CAST(${col.name} AS TEXT)',
      _ => col.name,
    };

    // Protect against legacy NULL rows if target column is NOT NULL with a default value
    if (col.notNull && col.defaultValue != null) {
      expr = 'COALESCE($expr, ${col.defaultValue})';
    }

    return expr;
  }

  Future<void> addMissingColumns(DatabaseSchema currentSchema, DatabaseSchema localSchema) async {
    for (final expectedTable in localSchema.tables) {
      TableSchema? currentTable;
      for (final table in currentSchema.tables) {
        if (table.name == expectedTable.name) {
          currentTable = table;
          break;
        }
      }
      if (currentTable == null) continue;

      for (final expectedColumn in expectedTable.columns) {
        final exists = currentTable.columns.any((column) => column.name == expectedColumn.name);
        if (!exists) {
          await db.execute(
            'ALTER TABLE ${expectedTable.name} '
            'ADD COLUMN ${expectedColumn.toSqliteString()}',
          );
        }
      }
    }
  }
}
