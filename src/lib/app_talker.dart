import 'package:talker_flutter/talker_flutter.dart';

import 'GUI/gui_dialog_service.dart';

export 'package:talker_flutter/talker_flutter.dart';

extension TalkerServiceExtension on Talker {
  void service(String message) {
    logCustom(ServiceLog(message));
  }

  void reportError(String title, Object error, [StackTrace? stackTrace]) {
    this.error('$title: $error', stackTrace);
  }
}

/// Custom Talker log category for background service diagnostics.
class ServiceLog extends TalkerLog {
  ServiceLog(super.message);

  static const logKey = 'service_log_key';

  @override
  String get key => logKey;

  @override
  String get title => 'SERVICE';

  @override
  AnsiPen? get pen => AnsiPen()..xterm(39);
}

extension TalkerErrorDialogX on Talker {
  /// Reports an exception to Talker and triggers the registered [ErrorDialogObserver].
  void showError(String title, String description, {StackTrace? stackTrace}) {
    handle(Exception(description), stackTrace, title);
  }
}

/// Global Talker logger instance.
final talker = TalkerFlutter.init(settings: TalkerSettings(maxHistoryItems: 1000), observer: ErrorDialogObserver());

class ErrorDialogObserver extends TalkerObserver {
  @override
  void onError(TalkerError err) => _showDialog(err.message, err.error.toString());

  @override
  void onException(TalkerException err) => _showDialog(err.message, err.exception.toString());

  void _showDialog(String? title, String errorDetails) {
    title ??= '';
    GuiDialogService.showMessage(title, errorDetails);
  }
}
