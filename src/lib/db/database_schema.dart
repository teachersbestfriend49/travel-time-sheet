import 'package:characters/characters.dart';
import 'package:collection/collection.dart';

// ==========================================================================
// 1. DATA MODELS (Immutable schema definitions with const support)
// ==========================================================================

class ColumnSchema {
  final String name;
  final String type;
  final bool notNull;
  final String? defaultValue;
  final bool isPrimaryKey;

  const ColumnSchema({
    required this.name,
    required this.type,
    this.notNull = false,
    this.defaultValue,
    this.isPrimaryKey = false,
  });

  String toSqliteString() =>
      '$name $type${isPrimaryKey ? " PRIMARY KEY" : ""}${notNull && !isPrimaryKey ? " NOT NULL" : ""}${defaultValue != null ? " DEFAULT $defaultValue" : ""}';

  String toPostgresString() =>
      '"$name" ${isPrimaryKey && type.toUpperCase() == "INTEGER" ? "SERIAL" : type}${isPrimaryKey ? " PRIMARY KEY" : ""}${notNull && !isPrimaryKey ? " NOT NULL" : ""}${defaultValue != null ? " DEFAULT $defaultValue" : ""}';

  @override
  String toString() {
    return '$name, $type, $notNull, $defaultValue, $isPrimaryKey\n';
  }
}

class TableSchema {
  final String name;
  final Set<ColumnSchema> columns;

  const TableSchema(this.name, this.columns);

  String toSqliteString() {
    final definitions = <String>[];

    for (final col in columns) {
      definitions.add('  ${col.toSqliteString()}');
    }

    return 'CREATE TABLE IF NOT EXISTS $name (\n${definitions.join(',\n')}\n) STRICT';
  }

  /// Generates PostgreSQL column DDL, skipping system-managed columns
  /// (`uuid`, `id`, `last_modified`, `last_modified_ms`).
  String toPostgresString() {
    String ret = '';
    for (final col in columns) {
      switch (col.name) {
        case 'uuid':
        case 'id':
        case 'last_modified':
        case 'last_modified_ms':
          continue;
        default:
          ret += '  ${col.toPostgresString()},\n';
          break;
      }
    }

    ret = ret.characters.skipLast(2).toString();
    return ret;
  }

  @override
  String toString() {
    return '$name,\n$columns\n';
  }
}

class DatabaseSchema {
  final Set<TableSchema> tables;

  // 1. Constant constructor for compile-time schema definitions.
  const DatabaseSchema(this.tables);

  // 2. Runtime constructor.
  // Set.unmodifiable protects the set from later modification.
  DatabaseSchema.fromSet(Set<TableSchema> set) : tables = Set<TableSchema>.unmodifiable(set);

  String getSqliteString(String name) {
    for (final table in tables) {
      if (table.name == name) {
        return table.toSqliteString();
      }
    }
    return '';
    //  final String sql1b = sql1.split('\n').map((line) => line.trim()).join('\n');
  }

  bool isEmpty() {
    return tables.isEmpty;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DatabaseSchema) return false;
    if (tables.length != other.tables.length) return false;

    for (final expectedTable in tables) {
      final currentTable = other.tables.firstWhereOrNull((t) => t.name == expectedTable.name);
      if (currentTable == null) return false;
      if (expectedTable.columns.length != currentTable.columns.length) return false;

      for (final expectedCol in expectedTable.columns) {
        final currentCol = currentTable.columns.firstWhereOrNull((c) => c.name == expectedCol.name);
        if (currentCol == null) return false;

        if (currentCol.type != expectedCol.type ||
            currentCol.notNull != expectedCol.notNull ||
            currentCol.defaultValue != expectedCol.defaultValue ||
            currentCol.isPrimaryKey != expectedCol.isPrimaryKey) {
          return false;
        }
      }
    }
    return true;
  }

  @override
  int get hashCode {
    final names = tables.map((t) => t.name).toList()..sort();
    return Object.hashAll(names);
  }

  @override
  String toString() {
    String caption = 'DatabaseSchema: Size(${tables.length})\nTables:\n';
    for (final table in tables) {
      caption += '- ${table.name}\n';
    }
    caption += '$tables\n';
    return caption;
  }

  String mapSqliteToPostgresSafe(String sqliteDefinitions) {
    String pg = sqliteDefinitions;

    // Replace only the standalone "TEXT" word, regardless of letter case.
    pg = pg.replaceAll(RegExp(r'\bTEXT\b', caseSensitive: false), 'text');

    // Replace only "INTEGER" with "int4" (PostgreSQL standard).
    pg = pg.replaceAll(RegExp(r'\bINTEGER\b', caseSensitive: false), 'int4');

    // Replace only "REAL" with "float8".
    pg = pg.replaceAll(RegExp(r'\bREAL\b', caseSensitive: false), 'float8');

    return pg;
  }

  String mapPostgresToSqliteSafe(String postgresDefinitions) {
    String sqlite = postgresDefinitions;

    // Map types using regex; word boundaries prevent changing column names.
    sqlite = sqlite.replaceAll(RegExp(r'\buuid\b', caseSensitive: false), 'TEXT');
    sqlite = sqlite.replaceAll(RegExp(r'\btext\b', caseSensitive: false), 'TEXT');
    sqlite = sqlite.replaceAll(RegExp(r'\bvarchar\b', caseSensitive: false), 'TEXT');

    // Map PostgreSQL numeric types to SQLite INTEGER.
    sqlite = sqlite.replaceAll(RegExp(r'\b(int4|int8|bigint|integer)\b', caseSensitive: false), 'INTEGER');

    // Map booleans and JSON values to INTEGER or TEXT.
    sqlite = sqlite.replaceAll(RegExp(r'\bboolean\b', caseSensitive: false), 'INTEGER');
    sqlite = sqlite.replaceAll(RegExp(r'\bjsonb?\b', caseSensitive: false), 'TEXT');

    // Floating-point numbers.
    sqlite = sqlite.replaceAll(RegExp(r'\b(float8|numeric|real)\b', caseSensitive: false), 'REAL');

    return sqlite;
  }

  // void main() {
  //   // A mix of variable names and capitalization (for example, camelCase).
  //   String mixedPostgres = "userId uuid, textContent text, userAge int4, isActive boolean";

  //   String safeSqlite = mapPostgresToSqliteSafe(mixedPostgres);

  //   // Output: userId TEXT, textContent TEXT, userAge INTEGER, isActive INTEGER
  //   // The variable names (userId, textContent, etc.) remain unchanged.
  // }
}

// ==========================================================================
// 2. CONSTANT SCHEMA DEFINITION
// ==========================================================================
/*
const DatabaseSchema expectedDatabaseSchema = DatabaseSchema({
  TableSchema('users', {
    ColumnSchema(name: 'id', type: 'INTEGER', notNull: true, isPrimaryKey: true),
    ColumnSchema(name: 'name', type: 'TEXT'),
    ColumnSchema(name: 'email', type: 'TEXT', notNull: true),
  }),
  TableSchema('products', {
    ColumnSchema(name: 'id', type: 'INTEGER', notNull: true, isPrimaryKey: true),
    ColumnSchema(name: 'title', type: 'TEXT', notNull: true),
    ColumnSchema(name: 'price', type: 'REAL', notNull: true),
  }),
});
*/
