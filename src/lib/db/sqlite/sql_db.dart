import '../../inc/i_database_wrapper.dart';
import '../../gui/gui_dialog_service.dart';
import '../../util.dart'; // talker.showError()

class SqlDb implements IDataBaseWrapperCmd {
  final IDataBaseWrapperCmd db;
  SqlDb(this.db);

  @override
  Future<List<Map<String, dynamic>>> select(String sql, [List<Object?> arguments = const []]) async {
    try {
      final result = await db.select(sql, arguments);
      return result.map((row) => Map<String, dynamic>.from(row)).toList();
    } catch (e) {
      await GuiDialogService.showMessage('SQL Error (1) - select:', '$e\n$arguments\n${StackTrace.current}');
    }
    return [];
  }

  @override
  Future<void> execute(String sql, [List<Object?> arguments = const []]) async {
    try {
      await db.execute(sql, arguments);
    } catch (e, stackTrace) {
      talker.showError(
        'SQL Error (2) - execute',
        'SQL: $sql\nArguments: $arguments\nError: $e\n${StackTrace.current}',
        stackTrace: stackTrace,
      );
      await GuiDialogService.showMessage(
        'SQL Error (3) - execute',
        '$e\nSQL: $sql\nArguments: $arguments\n${StackTrace.current}',
      );
    }
  }
}
