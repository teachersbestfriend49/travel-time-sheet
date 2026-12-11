import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'platform/platform.dart';
import 'util.dart';

class TalkerLogExportResult {
  final String path;
  final int logCount;

  const TalkerLogExportResult({required this.path, required this.logCount});
}

class TalkerLogExporter {
  static Future<TalkerLogExportResult?> export({TalkerData? additionalLog}) async {
    final logs = List<TalkerData>.of(talker.history);
    if (additionalLog != null) logs.add(additionalLog);
    if (logs.isEmpty) return null;

    final now = DateTime.now();
    final stamp =
        '${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}'
        '_${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}'
        '_${now.millisecond.toString().padLeft(3, '0')}'
        '${now.microsecond.toString().padLeft(3, '0')}';

    final logBytes = utf8.encode(_formatLogs(logs, now));
    final jsonBytes = utf8.encode(jsonEncode(_logsToJson(logs)));
    final archive = Archive()
      ..addFile(ArchiveFile('talker_logs.log', logBytes.length, logBytes))
      ..addFile(ArchiveFile('talker_logs.json', jsonBytes.length, jsonBytes));
    final zipBytes = ZipEncoder().encode(archive);
    final path = await writeFileToDisk(Uint8List.fromList(zipBytes), 'talker_logs_$stamp.zip');
    return TalkerLogExportResult(path: path, logCount: logs.length);
  }

  static String _formatLogs(List<TalkerData> logs, DateTime exportedAt) {
    final buffer = StringBuffer()
      ..writeln('================ TALKER LOG EXPORT ================')
      ..writeln('Exported at: ${exportedAt.toIso8601String()}')
      ..writeln('Total logs:  ${logs.length}')
      ..writeln('===================================================')
      ..writeln();
    for (final log in logs) {
      buffer.writeln('[${log.time.toIso8601String()}] [${log.logLevel?.name ?? 'unknown'}] ${log.title ?? ''}');
      if (log.message != null) buffer.writeln('  ${log.message}');
      if (log.exception != null) buffer.writeln('  exception: ${log.exception}');
      if (log.error != null) buffer.writeln('  error: ${log.error}');
      final stack = log.stackTrace?.toString();
      if (stack != null && stack.isNotEmpty) buffer.writeln(stack);
      buffer.writeln();
    }
    return buffer.toString();
  }

  static List<Map<String, Object?>> _logsToJson(List<TalkerData> logs) {
    return logs.map((log) {
      final stack = log.stackTrace?.toString();
      return <String, Object?>{
        'timestamp': log.time.toIso8601String(),
        'title': log.title,
        'level': log.logLevel?.name ?? 'unknown',
        'message': log.message,
        if (log.exception != null) 'exception': '${log.exception}',
        if (stack != null && stack.isNotEmpty) 'stackTrace': stack,
        if (log.error != null) 'error': '${log.error}',
      };
    }).toList();
  }
}

void recordUnhandledTalkerError(Object error, StackTrace? stackTrace, {required String source}) {
  final message = 'Unhandled $source error: $error';
  final previousLog = talker.history.isEmpty ? null : talker.history.last;
  try {
    talker.error(message, stackTrace);
  } catch (loggingError, loggingStackTrace) {
    debugPrint('Could not record unhandled error in Talker: $loggingError\n$loggingStackTrace');
  }

  final currentLog = talker.history.isEmpty ? null : talker.history.last;
  final additionalLog = identical(previousLog, currentLog)
      ? TalkerData(
          message,
          logLevel: LogLevel.error,
          exception: error,
          error: error is Error ? error : null,
          stackTrace: stackTrace,
          title: 'UNHANDLED EXCEPTION',
        )
      : null;
  unawaited(_exportUnhandledError(additionalLog));
}

Future<void> _exportUnhandledError(TalkerData? additionalLog) async {
  try {
    await TalkerLogExporter.export(additionalLog: additionalLog);
  } catch (error, stackTrace) {
    debugPrint('Could not export Talker logs after an unhandled error: $error\n$stackTrace');
  }
}
