import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _publicDownloadsChannel = MethodChannel('timekeeper/public_downloads');

/// Terminates the native process immediately with exit code 1 after a fatal error.
void doFatalExit() => exit(1);

Future<String> saveFileToDisk(Uint8List bytes, String fileName, {bool saveToPublicDownloads = false}) async {
  if (saveToPublicDownloads && Platform.isAndroid) {
    final publicPath = await _publicDownloadsChannel.invokeMethod<String>('saveToDownloads', {
      'bytes': bytes,
      'fileName': fileName,
      'subFolder': 'Timekeeper',
    });
    //talker.verbose('saveFileToDisk(public) - $publicPath');
    return publicPath ?? 'Download/Timekeeper/$fileName';
  }

  final docDir = await getDownloadsDirectory();
  if (docDir == null) {
    throw UnsupportedError('Downloads directory is not available.');
  }

  final path = p.join(docDir.path, fileName);
  //talker.verbose('saveFileToDisk(private) - $path');
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}
