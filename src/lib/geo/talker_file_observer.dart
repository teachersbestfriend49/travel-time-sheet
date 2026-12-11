import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:talker_flutter/talker_flutter.dart';

const int _maxLogFileBytes = 1024 * 1024; // 1 MB max log size

class FileTalkerObserver extends TalkerObserver {
  FileTalkerObserver._(this._logFile);

  final File _logFile;
  Future<void> _writeQueue = Future<void>.value();

  static Future<FileTalkerObserver?> create({String fileName = 'geo_service.log'}) async {
    if (kIsWeb) return null;
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (!await file.exists()) {
        await file.create(recursive: true);
      }
      return FileTalkerObserver._(file);
    } catch (_) {
      return null;
    }
  }

  /// Lädt die letzten [maxLines] Zeilen nach einem App-Neustart zurück in Talker.
  Future<void> restoreToTalker(Talker targetTalker, {int maxLines = 200}) async {
    try {
      if (!await _logFile.exists()) return;
      final lines = await _logFile.readAsLines();
      if (lines.isEmpty) return;

      final recentLines = lines.length > maxLines ? lines.sublist(lines.length - maxLines) : lines;
      targetTalker.info('--- Restored ${recentLines.length} lines from ${_logFile.uri.pathSegments.last} ---');
      for (final line in recentLines) {
        if (line.trim().isNotEmpty) {
          targetTalker.info(line);
        }
      }
    } catch (_) {
      // Lesefehler beim Start ignorieren
    }
  }

  Future<String> readLogs() async {
    if (!await _logFile.exists()) return '';
    return _logFile.readAsString();
  }

  Future<void> clearLogs() async {
    if (await _logFile.exists()) {
      await _logFile.writeAsString('');
    }
  }

  void _enqueueWrite(String line) {
    _writeQueue = _writeQueue.then((_) async {
      try {
        if (await _logFile.exists() && await _logFile.length() > _maxLogFileBytes) {
          final backup = File('${_logFile.path}.old');
          if (await backup.exists()) await backup.delete();
          await _logFile.rename(backup.path);
        }
        await _logFile.writeAsString('$line\n', mode: FileMode.append, flush: true);
      } catch (_) {
        // Datei-Fehler im Logger dürfen niemals die App zum Absturz bringen
      }
    });
  }

  String _format(String level, String message) {
    return '[${DateTime.now().toIso8601String()}] [$level] $message';
  }

  @override
  void onLog(TalkerData log) {
    final msg = log.message?.toString() ?? log.displayMessage;
    if (msg.startsWith('[BG] ') || msg.startsWith('--- Restored ')) return;
    final level = (log.logLevel?.name ?? 'info').toUpperCase();
    _enqueueWrite(_format(level, msg));
  }

  @override
  void onError(TalkerError err) {
    final msg = err.message?.toString() ?? err.displayMessage;
    if (msg.startsWith('[BG] ')) return;
    _enqueueWrite(_format('ERROR', '$msg\n${err.stackTrace}'));
  }

  @override
  void onException(TalkerException err) {
    final msg = err.message?.toString() ?? err.displayMessage;
    if (msg.startsWith('[BG] ')) return;
    _enqueueWrite(_format('EXCEPTION', '$msg\n${err.stackTrace}'));
  }
}

/// Kombiniert File-Logging mit Live-Weiterleitung an den UI-Talker auf Android/iOS.
class BackgroundTalkerObserver extends TalkerObserver {
  BackgroundTalkerObserver(this._service, this._fileObserver);

  final ServiceInstance _service;
  final FileTalkerObserver? _fileObserver;

  @override
  void onLog(TalkerData log) {
    _fileObserver?.onLog(log);
    final msg = log.message?.toString() ?? log.displayMessage;
    _service.invoke('talkerLog', {'message': msg, 'level': log.logLevel?.name ?? 'info'});
  }

  @override
  void onError(TalkerError err) {
    _fileObserver?.onError(err);
    final msg = err.message?.toString() ?? err.displayMessage;
    _service.invoke('talkerLog', {'message': msg, 'level': 'error'});
  }

  @override
  void onException(TalkerException err) {
    _fileObserver?.onException(err);
    final msg = err.message?.toString() ?? err.displayMessage;
    _service.invoke('talkerLog', {'message': msg, 'level': 'error'});
  }
}
