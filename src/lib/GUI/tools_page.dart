import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../inc/i_time_app.dart';
import '../gui/gui_dialog_service.dart';
import '../app_settings.dart';
import '../OAuth/unified_google_auth.dart'; // GoogleDriveCancelledException
import 'stamp_location_setup_screen.dart';
import '../util.dart';
import '../talker_log_exporter.dart';

/// Diagnostic and utility page for NTP time checks, database status,
/// Talker log export, PDF export, and local database backups.
class ToolsPage extends StatefulWidget {
  final ITimeApp iApp;
  const ToolsPage({super.key, required this.iApp});

  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

enum _NtpStatus { initial, fetching, success, failed }

class _ToolsPageState extends State<ToolsPage> {
  bool _loading = false;
  bool _googleDriveLoading = false;
  bool _exportingLogs = false;
  _NtpStatus _ntpStatus = _NtpStatus.initial;
  String? _ntpTimeFormatted;

  ITimeApp get _iApp => widget.iApp;

  Future<void> _getNtpTime() async {
    setState(() {
      _loading = true;
      _ntpStatus = _NtpStatus.fetching;
    });
    try {
      final ntpTime = await _iApp.fetchNtpTime();
      if (mounted) {
        setState(() {
          _loading = false;
          _ntpStatus = _NtpStatus.success;
          _ntpTimeFormatted = ntpTime.toUtc().toString();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _ntpStatus = _NtpStatus.failed;
        });
      }
    }
  }

  Future<void> _exportPdf() async {
    await _iApp.exportPdf(context);
  }

  Future<void> _openAutoStampLocations() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StampLocationSetupScreen(iApp: _iApp)));
  }

  Future<bool> _confirmGoogleDriveAccess(String action) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Access Google Drive?'),
        content: Text('The app will connect to your Google Drive to $action the database backup.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Continue')),
        ],
      ),
    );
    return result ?? false;
  }

  void _showDriveSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _googleDriveBackup() async {
    if (AppSettings.googleDriveAlwaysAsk && !await _confirmGoogleDriveAccess('upload')) {
      _showDriveSnack('Google Drive backup cancelled.');
      return;
    }
    setState(() => _googleDriveLoading = true);
    try {
      await _iApp.backupToGoogleDrive();
      _showDriveSnack('Database backup uploaded to Google Drive.');
    } on GoogleDriveCancelledException {
      _showDriveSnack('Google Drive sign-in cancelled.');
    } catch (e) {
      _showDriveSnack('Backup failed: $e');
    } finally {
      if (mounted) setState(() => _googleDriveLoading = false);
    }
  }

  Future<void> _googleDriveRestore() async {
    if (AppSettings.googleDriveAlwaysAsk && !await _confirmGoogleDriveAccess('download')) {
      _showDriveSnack('Google Drive restore cancelled.');
      return;
    }
    setState(() => _googleDriveLoading = true);
    try {
      await _iApp.restoreFromGoogleDrive();
      _showDriveSnack('Database restored from Google Drive.');
    } on GoogleDriveCancelledException {
      _showDriveSnack('Google Drive sign-in cancelled.');
    } catch (e) {
      final message = '$e';
      if (message.contains('No backup named') || message.contains('No Google Drive backup folder')) {
        _showDriveSnack('No Google Drive backup was found.');
      } else {
        _showDriveSnack('Restore failed: $e');
      }
    } finally {
      if (mounted) setState(() => _googleDriveLoading = false);
    }
  }

  /// Creates a ZIP backup of the local database in the downloads directory.
  Future<void> _backupDb() async {
    final l10n = AppLocalizations.of(context)!;
    await GuiDialogService.showMessage(l10n.backupCreatingTitle, l10n.backupCreatingMessage);
    try {
      await _iApp.backupLocalDatabase();
      if (mounted) {
        await GuiDialogService.showMessage(l10n.backupCreatedTitle, l10n.backupCreatedMessage);
      }
    } catch (e) {
      if (mounted) {
        await GuiDialogService.showMessage(l10n.backupFailedTitle, '$e');
      }
    }
  }

  // ================= Talker Log Export =================

  /// Exports the current Talker log buffer to a ZIP file containing a
  /// human-readable `talker_logs.log` and a machine-readable
  /// `talker_logs.json`.
  Future<void> _exportTalkerLogs() async {
    if (_exportingLogs) return;
    setState(() => _exportingLogs = true);
    try {
      final result = await TalkerLogExporter.export();
      if (result == null) {
        await GuiDialogService.showMessage('Export', 'No Talker logs to export.');
        return;
      }

      await GuiDialogService.showMessage(
        'Talker logs exported',
        'Exported ${result.logCount} log(s) to:\n\n${result.path}',
      );
    } catch (e, stackTrace) {
      talker.error('Talker log export failed: $e', stackTrace);
      await GuiDialogService.showMessage('Export failed', '$e');
    } finally {
      if (mounted) setState(() => _exportingLogs = false);
    }
  }

  String _resolveNtpText(AppLocalizations l10n) {
    switch (_ntpStatus) {
      case _NtpStatus.initial:
        return l10n.ntpNotFetched;
      case _NtpStatus.fetching:
        return l10n.ntpFetching;
      case _NtpStatus.success:
        return l10n.ntpResult(_ntpTimeFormatted ?? '');
      case _NtpStatus.failed:
        return l10n.ntpFailed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.toolsTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24.0),
          children: [
            Text(l10n.ntpTimeHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(_resolveNtpText(l10n), style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loading ? null : _getNtpTime,
              child: _loading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l10n.fetchNtpButton),
            ),
            const SizedBox(height: 24),
            Text(l10n.databaseHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(l10n.dbNotTested, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 24),
            Text('Talker Logs', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text(
              'Exports the in-memory Talker log buffer as a ZIP file '
              '(readable log + JSON). Useful when the built-in log viewer '
              'misbehaves on some devices.',
              style: TextStyle(fontSize: 14, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _exportingLogs ? null : _exportTalkerLogs,
              icon: _exportingLogs
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.file_download),
              label: _exportingLogs ? const Text('Exporting…') : const Text('Export Talker Logs (ZIP)'),
            ),
            const SizedBox(height: 24),
            Text(l10n.exportHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _exportPdf, child: Text(l10n.pdfExportButton)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _backupDb, child: Text(l10n.createBackupButton)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _openAutoStampLocations,
              icon: const Icon(Icons.location_on),
              label: const Text('Automatic Stamp Locations'),
            ),
            const SizedBox(height: 24),
            Text('Google Drive', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _googleDriveLoading ? null : _googleDriveBackup,
              icon: const Icon(Icons.cloud_upload),
              label: _googleDriveLoading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Backup Now'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _googleDriveLoading ? null : _googleDriveRestore,
              icon: const Icon(Icons.cloud_download),
              label: const Text('Restore Backup'),
            ),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }
}
