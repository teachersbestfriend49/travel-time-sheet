import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Handles fatal errors on Web/WASM by redirecting away from the failed session.
void doFatalExit() {
  web.window.location.href = 'https://google.com';
}

/// Direct filesystem writes are unsupported in browser environments.
Future<String> saveFileToDisk(Uint8List bytes, String fileName, {bool saveToPublicDownloads = false}) async {
  throw UnsupportedError('Direct file access is not available in the browser.');
}
