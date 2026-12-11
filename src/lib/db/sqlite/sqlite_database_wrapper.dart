import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../gui/gui_dialog_service.dart';
import '../../inc/i_database_wrapper.dart';
import '../../util.dart';
import '../../util/util_path.dart';

Future<IDatabaseWrapperSqlite> newLocalDatabase(String fileName) async {
  final docDir = await UtilPath.getDir(); //  await getDownloadsDirectory();
  final dbPath = p.join(docDir.path, fileName);
  talker.verbose('dbPath: $dbPath');

  final rawDb = sqlite3.open(dbPath);
  rawDb.execute('PRAGMA busy_timeout = 5000;');
  rawDb.execute('PRAGMA journal_mode = WAL;');
  rawDb.execute('PRAGMA foreign_keys = ON;');

  return SqliteDatabaseWrapper(rawDb, dbPath);
}

class SqliteDatabaseWrapper implements IDatabaseWrapperSqlite, IDataBaseWrapperCmd {
  final Database _db;
  final String _dbPath;

  SqliteDatabaseWrapper(this._db, this._dbPath);

  @override
  String get dbFullPath => _dbPath;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> close() async {
    _db.close();
  }

  @override
  Future<void> dispose() async {
    await close();
  }

  @override
  void unsubscribe() {
    // Local SQLite does not use a realtime subscription channel.
  }

  // ================= Execute / Select =================

  @override
  Future<void> execute(String sql, [List<Object?> arguments = const []]) async {
    try {
      _db.execute(sql, arguments);
    } catch (e, stackTrace) {
      talker.showError(
        'SQL Error (4) - execute',
        'SQL: $sql\nArguments: $arguments\nError: $e\n${StackTrace.current}',
        stackTrace: stackTrace,
      );
      await GuiDialogService.showMessage(
        'SQL Error (5) - execute',
        '$e\nSQL: $sql\nArguments: $arguments\n${StackTrace.current}',
      );
    }
  }

  @override
  Future<List<Map<String, dynamic>>> select(String sql, [List<Object?> arguments = const []]) async {
    try {
      final result = _db.select(sql, arguments);
      return result.map((row) => Map<String, dynamic>.from(row)).toList();
    } catch (e) {
      await GuiDialogService.showMessage('SQL Error (6)  - select:', '$e\n$arguments\n${StackTrace.current}');
    }
    return [];
  }

  // ================= Schema / Remote Helpers =================

  @override
  Future<dynamic> dropTable(String tableName) async {
    await execute('DROP TABLE IF EXISTS "$tableName"');
    return null;
  }
}
