import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import '../action_type.dart';
import '../db_entries/activity_entry.dart';
import '../db_entries/location_entry.dart';
import '../gui/gui_dialog_service.dart';
import '../inc/i_time_app.dart';
import '../db_entries/time_entry.dart';
import 'pdf_report.dart';
import 'report_computer.dart';

class Export {
  // Private constructor: utility class exposing only static methods.
  Export._();

  /// Returns `true` when running on Windows desktop.
  /// Share targets cannot be enumerated reliably on Windows, so the file
  /// is saved directly to the Documents directory instead.
  static bool get _isWindows => defaultTargetPlatform == TargetPlatform.windows;

  /// Generates the working hours timesheet as a PDF document.
  ///
  /// - Windows: saves the PDF to the Documents folder and displays its path.
  /// - Other platforms: opens the system share sheet.
  static Future<void> exportPdf(ITimeApp iApp, BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    var from = DateTime(now.year, now.month, 1);
    var to = DateTime(now.year, now.month, now.day);

    final pickedFrom = await showDatePicker(
      context: context,
      initialDate: from,
      firstDate: DateTime(2000),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (pickedFrom == null) return;
    from = pickedFrom;

    if (!context.mounted) return;
    final pickedTo = await showDatePicker(
      context: context,
      initialDate: to,
      firstDate: from,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (pickedTo == null) return;
    to = pickedTo;

    final deviceName = iApp.deviceName; // check for l10n.unknownDevice;
    final userName = iApp.userName.isEmpty ? l10n.unknownValue : iApp.userName;
    final userId = iApp.userId.isEmpty ? l10n.unknownValue : iApp.userId;

    // Fetch all notes (including soft-deleted ones) so historical entries
    // retain their original names in the report.
    final activities = await iApp.dbGetEntries<ActivityEntry>();
    final locations = await iApp.dbGetEntries<LocationEntry>();

    final fromMs = DateTime(from.year, from.month, from.day).millisecondsSinceEpoch;
    final toMs = DateTime(to.year, to.month, to.day, 23, 59, 59, 999).millisecondsSinceEpoch;

    final entries = await iApp.dbGetEntries<TimeEntry>(
      fromMs: fromMs,
      toMs: toMs,
      revTimeStamp: const Duration(hours: 24),
      revTrip: const Duration(days: 365),
    );

    final carryOver = entries.where((e) => e.timestamp.millisecondsSinceEpoch < fromMs).toList();
    final (lastStartStopBreak, lastTravelStart) = _extractCarryOver(carryOver);

    final workEntries = entries.where((e) => e.timestamp.millisecondsSinceEpoch >= fromMs).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    final report = await ReportComputer().compute(
      activities: activities,
      locations: locations,
      timeEntries: workEntries,
      userName: userName,
      userId: userId,
      deviceId: iApp.deviceName,
      from: from,
      to: to,
      lastStartStopBreak: lastStartStopBreak,
      lastTravelStart: lastTravelStart,
      deviceName: deviceName,
      unknownDeviceLabel: l10n.unknownDevice,
      noNoteLabel: l10n.noNoteLabel,
    );

    final tripEntries = entries
        .where((e) => e.actionType == ActionType.tripStart || e.actionType == ActionType.tripEnd)
        .toList();
    final tripReport = await ReportComputer().computeTrip(
      timeEntries: tripEntries,
      userName: userName,
      userId: userId,
      deviceId: iApp.deviceName,
      from: from,
      to: to,
      lastTravelStart: lastTravelStart,
      deviceName: deviceName,
      unknownDeviceLabel: l10n.unknownDevice,
    );

    final Uint8List bytes;
    try {
      bytes = await generatePdf(report, tripReport, l10n);
    } catch (e) {
      await GuiDialogService.showMessage(l10n.pdfCreationFailed, '$e');
      return;
    }

    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final fromDate = '${from.year}${from.month.toString().padLeft(2, '0')}${from.day.toString().padLeft(2, '0')}';
    final toDate = '${to.year}${to.month.toString().padLeft(2, '0')}${to.day.toString().padLeft(2, '0')}';
    final fileName = '${l10n.pdfFileNamePrefix}_${fromDate}_${l10n.pdfFileNameTo}_${toDate}_$stamp.pdf';

    if (_isWindows) {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final path = '${dir.path}/$fileName';
        await File(path).writeAsBytes(bytes);
        await GuiDialogService.showMessage(l10n.pdfSavedTitle, l10n.pdfSavedPath(path));
      } catch (e) {
        await GuiDialogService.showMessage(l10n.saveFailedTitle, '$e');
      }
    } else {
      try {
        final params = ShareParams(
          text: l10n.shareFileText,
          files: [XFile.fromData(bytes, name: fileName, mimeType: 'application/pdf')],
        );

        await SharePlus.instance.share(params);
      } catch (e) {
        await GuiDialogService.showMessage(l10n.shareFailedTitle, '$e');
      }
    }
  }

  /// Evaluates carry-over entries recorded prior to the report start date.
  static (TimeEntry?, TimeEntry?) _extractCarryOver(List<TimeEntry> carryOver) {
    TimeEntry? lastStamp;
    for (final e in carryOver) {
      switch (e.actionType) {
        case ActionType.checkIn:
        case ActionType.checkOut:
        case ActionType.breakStart:
        case ActionType.breakEnd:
          lastStamp = e;
          break;
        default:
          break;
      }
    }

    TimeEntry? lastTripStart;
    TimeEntry? lastTripEnd;
    for (final e in carryOver) {
      if (e.actionType == ActionType.tripStart) {
        lastTripStart = e;
      } else if (e.actionType == ActionType.tripEnd) {
        lastTripEnd = e;
      }
    }
    TimeEntry? openTrip =
        (lastTripStart != null && (lastTripEnd == null || lastTripStart.timestamp.isAfter(lastTripEnd.timestamp)))
        ? lastTripStart
        : null;

    return (lastStamp, openTrip);
  }
}
