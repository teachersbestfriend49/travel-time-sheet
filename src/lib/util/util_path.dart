import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../app_talker.dart';

//TODO: consider using platform_native.dart

enum PathLocation { pathApp, pathDocuments, pathDatabase }


class UtilPath {
  UtilPath._();

  static bool get _isWindows => defaultTargetPlatform == TargetPlatform.windows;

  /// Resolves a cross-platform database directory accessible via USB from a PC:
  /// - Android: /storage/emulated/0/Android/data/_package_/files (USB MTP)
  /// - iOS: _App_Home_/Documents (Finder/iTunes via UIFileSharingEnabled)
  /// - Desktop: Standard user Documents folder
  static Future<Directory> getDir({PathLocation pathLocation = PathLocation.pathApp}) async {
    switch (pathLocation) {
      case PathLocation.pathApp:
        final extDir = _isWindows ? '' : await getExternalStorageDirectory();
        final appDocDir = await getApplicationDocumentsDirectory();
        final appDownloadDir= await getDownloadsDirectory();
        talker.verbose(
          "getExternalStorageDirectory(): $extDir\n"
          "getApplicationDocumentsDirectory(): $appDocDir\n"
          "getDownloadsDirectory()(): $appDownloadDir",
        );
        return appDownloadDir!;

      default:
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          final externalDir = await getExternalStorageDirectory();
          if (externalDir != null) return externalDir;
        }
        return getApplicationDocumentsDirectory();
    }
  }
}
