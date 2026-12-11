import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'unified_google_auth.dart';

typedef CloseDatabase = Future<void> Function();
typedef OpenDatabase = Future<void> Function();

class GoogleDriveBackupService {
  GoogleDriveBackupService({
    required this.databasePath,
    required this.closeDatabase,
    required this.openDatabase,
    required this.rememberPermission,
  });

  final String databasePath;
  final CloseDatabase closeDatabase;
  final OpenDatabase openDatabase;
  final bool rememberPermission;

  static const backupFileName = 'timekeeper_backup.zip';

  Future<void> backup() async {
    final client = await UnifiedGoogleAuth.authenticatedClient();
    if (client == null) {
      throw const GoogleDriveAuthenticationException();
    }
    try {
      final appName = await _getAppName();
      final api = drive.DriveApi(client);
      final folderId = await _findOrCreateFolder(api, appName);

      await closeDatabase();
      try {
        final temp = await getTemporaryDirectory();
        final backupDir = Directory(p.join(temp.path, 'google_drive_backup'));
        if (await backupDir.exists()) {
          await backupDir.delete(recursive: true);
        }
        await backupDir.create(recursive: true);

        final dbFile = File(databasePath);
        if (!await dbFile.exists()) {
          throw StateError('The local SQLite database file was not found.');
        }

        final archive = Archive();
        await _addArchiveFile(archive, dbFile, p.basename(databasePath));

        for (final suffix in <String>['-wal', '-shm']) {
          final sidecar = File('$databasePath$suffix');
          if (await sidecar.exists()) {
            await _addArchiveFile(archive, sidecar, p.basename(sidecar.path));
          }
        }

        final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
        final zipFile = File(p.join(backupDir.path, backupFileName));
        await zipFile.writeAsBytes(zipBytes, flush: true);

        final existing = await _findBackup(api, folderId);
        final metadata = drive.File()
          ..name = backupFileName
          ..parents = <String>[folderId];

        final media = drive.Media(Stream<List<int>>.fromIterable(<List<int>>[zipBytes]), zipBytes.length);

        if (existing != null) {
          await api.files.update(
            metadata,
            existing.id!,
            uploadMedia: media,
            uploadOptions: drive.UploadOptions.resumable,
          );
        } else {
          await api.files.create(metadata, uploadMedia: media, uploadOptions: drive.UploadOptions.resumable);
        }
      } finally {
        await openDatabase();
      }
    } finally {
      client.close();
    }
  }

  Future<void> restore() async {
    final client = await UnifiedGoogleAuth.authenticatedClient();
    if (client == null) {
      throw const GoogleDriveAuthenticationException();
    }
    try {
      final appName = await _getAppName();
      final api = drive.DriveApi(client);
      final folderId = await _findFolder(api, appName);
      if (folderId == null) {
        throw StateError('No Google Drive backup folder was found.');
      }

      final backup = await _findBackup(api, folderId);
      if (backup == null) {
        throw StateError('No backup named "$backupFileName" was found.');
      }

      final uri = Uri.parse('https://www.googleapis.com/drive/v3/files/${backup.id}?alt=media');
      final response = await client.get(uri);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Google Drive returned HTTP ${response.statusCode} while downloading.');
      }

      await closeDatabase();
      try {
        final temp = await getTemporaryDirectory();
        final restoreDir = Directory(p.join(temp.path, 'google_drive_restore'));
        if (await restoreDir.exists()) {
          await restoreDir.delete(recursive: true);
        }
        await restoreDir.create(recursive: true);

        final zipFile = File(p.join(restoreDir.path, backupFileName));
        await zipFile.writeAsBytes(response.bodyBytes, flush: true);

        final archive = ZipDecoder().decodeBytes(response.bodyBytes);
        final dbBaseName = p.basename(databasePath);
        ArchiveFile? databaseArchiveFile;
        final sidecars = <String, ArchiveFile>{};

        for (final file in archive.files) {
          if (!file.isFile) continue;
          final name = p.basename(file.name);
          if (name == dbBaseName) {
            databaseArchiveFile = file;
          } else if (name == '$dbBaseName-wal' || name == '$dbBaseName-shm') {
            sidecars[name] = file;
          }
        }

        if (databaseArchiveFile == null) {
          throw StateError('The backup does not contain "$dbBaseName".');
        }

        await _replaceLocalFile(databasePath, databaseArchiveFile);
        for (final entry in sidecars.entries) {
          await _replaceLocalFile('$databasePath${entry.key.substring(dbBaseName.length)}', entry.value);
        }

        for (final suffix in <String>['-wal', '-shm']) {
          if (!sidecars.containsKey('$dbBaseName$suffix')) {
            final stale = File('$databasePath$suffix');
            if (await stale.exists()) await stale.delete();
          }
        }
      } finally {
        await openDatabase();
      }
    } finally {
      client.close();
    }
  }

  Future<String> _getAppName() async {
    final package = await PackageInfo.fromPlatform();
    final name = package.appName.trim();
    return name.isEmpty ? 'Working Hours' : name;
  }

  Future<String> _findOrCreateFolder(drive.DriveApi api, String appName) async {
    final existing = await _findFolder(api, appName);
    if (existing != null) return existing;

    final folder = await api.files.create(
      drive.File()
        ..name = appName
        ..mimeType = 'application/vnd.google-apps.folder'
        ..parents = <String>['root'],
    );
    if (folder.id == null) {
      throw StateError('Google Drive did not return a folder ID.');
    }
    return folder.id!;
  }

  Future<String?> _findFolder(drive.DriveApi api, String appName) async {
    final escapedName = appName.replaceAll("'", r"\'");
    final response = await api.files.list(
      q:
          "mimeType='application/vnd.google-apps.folder' "
          "and name='$escapedName' and trashed=false",
      spaces: 'drive',
      $fields: 'files(id,name)',
    );
    if (response.files == null || response.files!.isEmpty) return null;
    return response.files!.first.id;
  }

  Future<drive.File?> _findBackup(drive.DriveApi api, String folderId) async {
    final response = await api.files.list(
      q:
          "'$folderId' in parents and name='$backupFileName' "
          'and trashed=false',
      spaces: 'drive',
      $fields: 'files(id,name)',
    );
    if (response.files == null || response.files!.isEmpty) return null;
    return response.files!.first;
  }

  Future<void> _addArchiveFile(Archive archive, File file, String archiveName) async {
    final bytes = await file.readAsBytes();
    archive.addFile(ArchiveFile(archiveName, bytes.length, bytes));
  }

  Future<void> _replaceLocalFile(String destinationPath, ArchiveFile archiveFile) async {
    final destination = File(destinationPath);
    await destination.parent.create(recursive: true);
    await destination.writeAsBytes(archiveFile.content as List<int>, flush: true);
  }
}
