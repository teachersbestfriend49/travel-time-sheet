// Conditional import pattern:
// - Mobile & Desktop (VM): dart.library.io
// - Web (WASM/JS): dart.library.js_interop

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../inc/i_database_wrapper.dart';
import '../db/sqlite/sqlite_database_wrapper.dart' if (dart.library.js_interop) '../web/web_database_alias.dart';
import '../db/supabase/supabase_sql_wrapper.dart';
import 'platform_native.dart' if (dart.library.js_interop) 'platform_web.dart';

void fatalExit() => doFatalExit();

Future<String> writeFileToDisk(Uint8List bytes, String fileName) => saveFileToDisk(bytes, fileName);

Future<String> savePdfToDisk(Uint8List bytes, String fileName) =>
    saveFileToDisk(bytes, fileName, saveToPublicDownloads: true);

/// Instantiates a remote database wrapper (Supabase).
IDatabaseWrapperSupabase openRemoteDatabaseSupabase(String url, String key) => newRemoteDatabase(url, key);

/// Instantiates a local database wrapper (SQLite native or SQLite-WASM on web).
Future<IDatabaseWrapperSqlite> openLocalDatabase(String path) => newLocalDatabase(path);

/// Creates a timestamped ZIP archive of the local SQLite database at [dbPath]
/// and writes it to the downloads directory.
Future<void> backupDatabase(String dbPath) async {
  final now = DateTime.now();
  final stamp =
      '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}'
      '_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

  final bytes = await File(dbPath).readAsBytes();

  final archive = Archive();
  archive.addFile(ArchiveFile(p.basename(dbPath), bytes.length, bytes));
  final zipBytes = ZipEncoder().encode(archive);

  await saveFileToDisk(Uint8List.fromList(zipBytes), 'timekeeper_backup_$stamp.zip');
}
