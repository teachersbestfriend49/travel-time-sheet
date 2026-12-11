import 'dart:async';
import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import '../app_talker.dart';
import '../app_navigator_key.dart';

import '../l10n/app_localizations.dart';
//import '../time_app.dart'; // Provides materialNavigatorKey for lazy context lookup.
import '../platform/platform.dart';

//import '../util.dart';

AppLocalizations? _getL10n() {
  final ctx = getGlobalContext();
  if (ctx == null) return null;
  return AppLocalizations.of(ctx);
}

/// Stateless GUI service for displaying application-wide dialogs.
///
/// Retrieves [BuildContext] lazily from [materialNavigatorKey.currentContext]
/// so non-UI layers (app, local DB, remote DB, utilities) can trigger dialogs
/// without holding a widget context reference.
class GuiDialogService {
  GuiDialogService._();

  static const int _maxPendingDialogs = 5;
  static final Queue<_PendingDialog<Object?>> _dialogQueue = Queue<_PendingDialog<Object?>>();
  static bool _dialogActive = false;

  static Future<T?> _runDialog<T>(Future<T?> Function(BuildContext context) show) {
    final completer = Completer<T?>();
    if (_dialogQueue.length >= _maxPendingDialogs) {
      talker.verbose(
        'GUI dialog queue full: request dropped '
        '(maximum $_maxPendingDialogs pending dialogs).',
      );
      completer.complete(null);
      return completer.future;
    }
    final resultCompleter = Completer<Object?>();
    _dialogQueue.add(_PendingDialog<Object?>(run: (context) async => await show(context), completer: resultCompleter));
    resultCompleter.future.then((value) {
      completer.complete(value as T?);
    });
    _processDialogQueue();
    return completer.future;
  }

  static void _processDialogQueue() {
    if (_dialogActive || _dialogQueue.isEmpty) return;
    _dialogActive = true;
    final pending = _dialogQueue.removeFirst();
    final ctx = _context();
    if (ctx == null) {
      pending.completer.complete(null);
      pending.completer.future.whenComplete(() {
        _dialogActive = false;
        _processDialogQueue();
      });
      return;
    }
    pending
        .run(ctx)
        .then((value) {
          pending.completer.complete(value);
        })
        .catchError((Object error) {
          talker.verbose('GUI dialog error: $error\n${StackTrace.current}');
          pending.completer.complete(null);
        })
        .whenComplete(() {
          _dialogActive = false;
          _processDialogQueue();
        });
  }

  static Future<bool> dialogLocalDbSchemaMismatch(String message) async {
    final result = await _runDialog<bool>((ctx) async {
      final l10n = _getL10n(); //
      return showDialog<bool>(
        context: ctx,
        builder: (BuildContext context) {
          return AlertDialog(
            title: Text(l10n?.confirmTitle ?? 'Confirm'),
            content: Text(l10n?.confirmContinueMessage(message) ?? 'Continue? - $message'),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n?.okButton ?? 'OK')),
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n?.cancelButton ?? 'Cancel'),
              ),
            ],
          );
        },
      );
    });
    return result ?? false;
  }

  static Future<void> showConnectionError(Object error) async {
    await _runDialog<void>((ctx) async {
      final l10n = AppLocalizations.of(ctx);
      await showDialog(
        context: ctx,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(l10n?.connectionErrorTitle ?? 'Connection Error'),
          content: Text(
            l10n?.connectionErrorMessage('$error') ??
                'Could not connect to the remote database:\n\n$error\n\n'
                    'Synchronization is disabled.',
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n?.okButton ?? 'OK'))],
        ),
      );
    });
  }

  static Future<void> showInfo(String reason) async {
    await _runDialog<Object?>((ctx) async {
      final l10n = AppLocalizations.of(ctx);
      await showDialog(
        context: ctx,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(l10n?.infoTitle ?? 'Info:'),
          content: Text(reason),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: Text(l10n?.okButton ?? 'OK'),
            ),
          ],
        ),
      );
      return null;
    });
  }

  static Future<void> showFatal(String reason) async {
    await _runDialog<Object?>((ctx) async {
      final l10n = AppLocalizations.of(ctx);
      await showDialog(
        context: ctx,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(l10n?.fatalStartTitle ?? 'Application could not start'),
          content: Text(reason),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                fatalExit();
              },
              child: Text(l10n?.exitAppButton ?? 'Exit Application'),
            ),
          ],
        ),
      );
      return null;
    });
  }

  static Future<void> showMessage(String title, String message) async {
    await _runDialog<Object?>((ctx) async {
      final l10n = AppLocalizations.of(ctx);
      await showDialog(
        context: ctx,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n?.okButton ?? 'OK'))],
        ),
      );
      return null;
    });
  }

  /// Lazily fetches the active [BuildContext] from the global navigator key.
  static BuildContext? _context() => materialNavigatorKey.currentContext;
}

class _PendingDialog<T> {
  final Future<T?> Function(BuildContext context) run;
  final Completer<T?> completer;

  _PendingDialog({required this.run, required this.completer});
}

/// Fallback error screen displayed when the application fails during startup.
class TimeAppErrorScreen extends StatelessWidget {
  final Object error;
  final StackTrace stackTrace;
  const TimeAppErrorScreen({super.key, required this.error, required this.stackTrace});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (innerContext) {
          final l10n = AppLocalizations.of(innerContext);
          return Scaffold(
            appBar: AppBar(title: Text(l10n?.errorScreenTitle ?? 'Travel Time Sheet - Error')),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  l10n?.appStartFailedHeader ?? 'The app could not start:',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text('$error', style: const TextStyle(color: Colors.red)),
                const SizedBox(height: 16),
                Text(l10n?.stackHeader ?? 'Stack:', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('$stackTrace'),
              ],
            ),
          );
        },
      ),
    );
  }
}
