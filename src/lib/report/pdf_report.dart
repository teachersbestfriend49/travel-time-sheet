import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../l10n/app_localizations.dart';
import '../stamp_status.dart';
import 'report_model.dart';

/// Generates a multi-page A4 PDF report containing two sections:
/// 1. Working hours timesheet (grouped by month and day)
/// 2. Trip report (`tripStart` to `tripEnd` segments)
Future<Uint8List> generatePdf(ExportReport report, TripExportReport tripReport, AppLocalizations l10n) async {
  // Load Unicode-capable TrueType fonts.
  final regularTtf = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
  final boldTtf = await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
  final font = pw.Font.ttf(regularTtf);
  final fontBold = pw.Font.ttf(boldTtf);

  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      header: (c) => pw.Paragraph(
        text: l10n.pdfHeaderTitle,
        style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700),
      ),
      footer: (c) => pw.Paragraph(
        text: l10n.pdfPageNumber(c.pageNumber),
        style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700),
      ),
      build: (c) => [
        // --- Title ---
        pw.Paragraph(
          text: l10n.pdfReportTitle,
          style: pw.TextStyle(font: fontBold, fontSize: 18),
        ),
        pw.SizedBox(height: 4),
        pw.Paragraph(
          text: l10n.pdfPeriodLabel(_formatDate(report.from), _formatDate(report.to)),
          style: pw.TextStyle(font: font, fontSize: 10),
        ),
        pw.SizedBox(height: 2),
        pw.Paragraph(
          text: l10n.pdfDeviceLabel(report.deviceName),
          style: pw.TextStyle(font: font, fontSize: 10),
        ),
        pw.SizedBox(height: 2),
        pw.Paragraph(
          text: l10n.pdfUserNameLabel(report.userName),
          style: pw.TextStyle(font: font, fontSize: 10),
        ),
        pw.SizedBox(height: 2),
        pw.Paragraph(
          text: l10n.pdfUserIdLabel(report.userId),
          style: pw.TextStyle(font: font, fontSize: 10),
        ),
        pw.SizedBox(height: 16),

        // --- Working Hours ---
        for (final month in report.months) ...[..._monthSection(month, font, fontBold, l10n), pw.SizedBox(height: 24)],

        // --- Trips ---
        if (tripReport.months.isNotEmpty) ...[
          pw.Paragraph(
            text: l10n.pdfTripReportTitle,
            style: pw.TextStyle(font: fontBold, fontSize: 18),
          ),
          pw.SizedBox(height: 16),
          for (final month in tripReport.months) ...[
            ..._tripMonthSection(month, font, fontBold, l10n),
            pw.SizedBox(height: 24),
          ],
        ],
      ],
    ),
  );
  return doc.save();
}

// ================= Working Hours =================

List<pw.Widget> _monthSection(MonthReport m, pw.Font font, pw.Font fontBold, AppLocalizations l10n) {
  final monthLabel = _monthName(m.month, l10n);
  return [
    pw.Paragraph(
      text: '$monthLabel ${m.year}',
      style: pw.TextStyle(font: fontBold, fontSize: 13),
    ),
    pw.SizedBox(height: 8),
    _dayTable(m, font, fontBold, l10n),
    pw.SizedBox(height: 12),
    pw.Paragraph(
      text: l10n.pdfNotesInMonth(monthLabel),
      style: pw.TextStyle(font: fontBold, fontSize: 11),
    ),
    pw.SizedBox(height: 4),
    _activityTable(m, font, fontBold, l10n),
  ];
}

// Columns: Day | Start | End | Break | Work | R | S | F | Notes
const _dayCols = 8;

pw.Widget _dayTable(MonthReport m, pw.Font font, pw.Font fontBold, AppLocalizations l10n) {
  final rows = <pw.TableRow>[
    pw.TableRow(
      children: [
        _text(l10n.pdfColDay, fontBold),
        _text(l10n.pdfColStart, fontBold),
        _text(l10n.pdfColEnd, fontBold),
        _text(l10n.pdfColBreak, fontBold),
        _text(l10n.pdfColWork, fontBold),
        _text('R', fontBold),
        _text('S', fontBold),
        _text('F', fontBold),
        _text(l10n.pdfColNotes, fontBold),
      ],
    ),
  ];

  for (final day in m.days) {
    // Carry-over status at the start of the day (displayed only if relevant).
    if (day.statusAtStart != StampStatus.checkedOut && day.statusAtStart != StampStatus.unknown) {
      rows.add(_detailRow('⤳ ${_statusLabel(day.statusAtStart, l10n)}', font, size: 6.5, color: PdfColors.grey600));
    }

    // Daily summary row (Start/End/Break/Work) + R/S/F flags + Notes.
    rows.add(
      pw.TableRow(
        children: [
          _text(_formatDay(day.date), font),
          _text(_formatTime(day.beginTs?.millisecondsSinceEpoch), font),
          _text(_formatTime(day.endTs?.millisecondsSinceEpoch), font),
          _text(_formatDuration(day.breakTime), font),
          _text(_formatDuration(day.workingTime), font),
          _text(day.restViolation ? 'R' : '', font),
          _text(day.workedSunday ? 'S' : '', font),
          _text(day.incompletePreBooking ? 'F' : '', font),
          _notesCell(day.notes, day.geoStamps, font, l10n),
        ],
      ),
    );

    // List individual work periods only when multiple complete periods exist.
    final completePeriods = day.periods.where((p) => !p.incomplete).toList();
    if (completePeriods.length > 1) {
      for (final p in completePeriods) {
        final start = _formatTime(p.start.millisecondsSinceEpoch);
        final end = p.end == null ? l10n.pdfOpenPeriod : _formatTime(p.end!.millisecondsSinceEpoch);
        final work = p.incomplete ? l10n.pdfIncompletePeriod : _formatDuration(p.workingTime);
        rows.add(
          pw.TableRow(
            children: [
              _text('•', font, size: 7),
              _text(start, font, size: 7),
              _text(end, font, size: 7),
              _text(_formatDuration(p.breakTime), font, size: 7),
              _text(work, font, size: 7),
              _empty,
              _empty,
              _empty,
              _empty,
            ],
          ),
        );
      }
    }
  }

  // Monthly total row.
  final workingTotal = _monthWorkingDuration(m);
  rows.add(
    pw.TableRow(
      children: [
        _text(l10n.pdfColTotal, fontBold),
        _empty,
        _empty,
        _empty,
        _text(_formatDuration(workingTotal), fontBold),
        _empty,
        _empty,
        _empty,
        _empty,
      ],
    ),
  );

  return pw.Table(
    border: pw.TableBorder.all(color: PdfColors.grey400),
    columnWidths: {
      0: const pw.FixedColumnWidth(45),
      1: const pw.FlexColumnWidth(),
      2: const pw.FlexColumnWidth(),
      3: const pw.FlexColumnWidth(),
      4: const pw.FlexColumnWidth(),
      5: const pw.FixedColumnWidth(18),
      6: const pw.FixedColumnWidth(18),
      7: const pw.FixedColumnWidth(18),
      8: const pw.FixedColumnWidth(110),
    },
    children: rows,
  );
}

/// Renders an indented carry-over status row spanning the table width.
pw.TableRow _detailRow(String text, pw.Font font, {double size = 7, PdfColor color = PdfColors.grey700}) => pw.TableRow(
  children: [
    pw.Padding(
      padding: const pw.EdgeInsets.only(left: 12, top: 1, bottom: 1),
      child: pw.Paragraph(
        text: text,
        style: pw.TextStyle(font: font, fontSize: size, color: color),
      ),
    ),
    for (var i = 1; i <= _dayCols; i++) _empty,
  ],
);

/// Formats a note entry as `HH:mm <sanitized name>`, replacing control
/// whitespace characters (`\r`, `\n`, `\t`) with single spaces.
String _formatNote(NoteEntry n) {
  final name = n.name.replaceAll('\r', ' ').replaceAll('\n', ' ').replaceAll('\t', ' ').trim();
  return '${_formatTime(n.time.millisecondsSinceEpoch)} $name';
}

/// Renders each note entry on its own line without trailing newline padding.
pw.Widget _notesCell(List<NoteEntry> notes, List<GeoStampReportEntry> geoStamps, pw.Font font, AppLocalizations l10n) {
  if (notes.isEmpty && geoStamps.isEmpty) return _empty;
  return pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      for (final n in notes) pw.Text(_formatNote(n), style: pw.TextStyle(font: font, fontSize: 6.5)),
      for (final stamp in geoStamps)
        pw.Text(
          '${_formatTime(stamp.time.millisecondsSinceEpoch)} '
          '${_formatGeoStamp(stamp, l10n)}',
          style: pw.TextStyle(font: font, fontSize: 6.5, color: PdfColors.indigo700),
        ),
    ],
  );
}

String _formatGeoStamp(GeoStampReportEntry stamp, AppLocalizations l10n) {
  final locationName = stamp.locationName.isEmpty ? l10n.unknownValue : stamp.locationName;
  return stamp.isArrival ? l10n.pdfLocationArrival(locationName) : l10n.pdfLocationDeparture(locationName);
}

pw.Widget _activityTable(MonthReport m, pw.Font font, pw.Font fontBold, AppLocalizations l10n) {
  final total = _monthWorkingDuration(m);
  return pw.Table(
    border: pw.TableBorder.all(color: PdfColors.grey400),
    columnWidths: {0: const pw.FlexColumnWidth(), 1: const pw.FixedColumnWidth(90), 2: const pw.FixedColumnWidth(55)},
    children: [
      pw.TableRow(
        children: [
          _text(l10n.pdfColNote, fontBold),
          _text(l10n.pdfColTotal, fontBold),
          _text(l10n.pdfColShare, fontBold),
        ],
      ),
      for (final entry in m.activityTotals.entries)
        pw.TableRow(
          children: [
            _text(entry.key, font),
            _text(_formatDuration(entry.value), font),
            _text('${_percent(entry.value, total)}%', font),
          ],
        ),
    ],
  );
}

// ================= Trips =================

List<pw.Widget> _tripMonthSection(TripMonthReport m, pw.Font font, pw.Font fontBold, AppLocalizations l10n) => [
  pw.Paragraph(
    text: '${_monthName(m.month, l10n)} ${m.year}',
    style: pw.TextStyle(font: fontBold, fontSize: 13),
  ),
  pw.SizedBox(height: 8),
  _tripTable(m, font, fontBold, l10n),
];

pw.Widget _tripTable(TripMonthReport m, pw.Font font, pw.Font fontBold, AppLocalizations l10n) {
  final rows = <pw.TableRow>[
    pw.TableRow(
      children: [
        _text(l10n.pdfColDay, fontBold),
        _text(l10n.pdfColStart, fontBold),
        _text(l10n.pdfColEnd, fontBold),
        _text(l10n.pdfColDuration, fontBold),
      ],
    ),
  ];

  for (final trip in m.trips) {
    if (trip.days.isEmpty) continue;
    final firstDay = trip.days.first.dayStart;

    // Trip summary row.
    rows.add(
      pw.TableRow(
        children: [
          _text(_formatDay(firstDay), font),
          _text(_formatTime(trip.start.millisecondsSinceEpoch), font),
          _text(trip.end != null ? _formatTime(trip.end!.millisecondsSinceEpoch) : '–', font),
          _text(_formatTripDuration(_tripTotalDuration(trip), l10n), font),
        ],
      ),
    );

    // Per-day breakdown rows for the trip.
    for (final d in trip.days) {
      rows.add(
        pw.TableRow(
          children: [
            _text('•', font, size: 7),
            _text(d.showBegin ? _formatTime(d.begin.millisecondsSinceEpoch) : '–', font, size: 7),
            _text(d.showEnd ? _formatTime(d.end.millisecondsSinceEpoch) : '–', font, size: 7),
            _text(_formatTripDuration(d.duration, l10n), font, size: 7),
          ],
        ),
      );
    }
  }

  return pw.Table(
    border: pw.TableBorder.all(color: PdfColors.grey400),
    columnWidths: {
      0: pw.FixedColumnWidth(45),
      1: pw.FlexColumnWidth(),
      2: pw.FlexColumnWidth(),
      3: pw.FlexColumnWidth(),
    },
    children: rows,
  );
}

Duration _tripTotalDuration(TripSegment trip) {
  Duration total = Duration.zero;
  for (final d in trip.days) {
    total += d.duration;
  }
  return total;
}

/// Formats a duration with days when it exceeds one day.
String _formatTripDuration(Duration d, AppLocalizations l10n) {
  if (d.isNegative) return '–';
  final days = d.inDays;
  final remainder = d - Duration(days: days);
  final hours = remainder.inHours;
  final minutes = remainder.inMinutes % 60;
  if (days > 0) {
    return '$days${l10n.pdfDaysSuffix} ${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }
  return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
}

// ---------- Helpers ----------

final _empty = pw.SizedBox();

pw.Widget _text(String s, pw.Font font, {double size = 9}) => pw.Text(
  s,
  style: pw.TextStyle(font: font, fontSize: size),
);

Duration _monthWorkingDuration(MonthReport m) {
  Duration total = Duration.zero;
  for (final d in m.days) {
    total += d.workingTime;
  }
  return total;
}

String _formatDate(DateTime d) => '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';

String _formatDay(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.';

String _formatTime(int? ms) {
  if (ms == null) return '–';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

String _formatDuration(Duration d) {
  if (d.isNegative) return '–';
  final totalMinutes = d.inMinutes;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
}

String _percent(Duration part, Duration whole) {
  if (whole.inMilliseconds == 0) return '–';
  return '${(part.inMilliseconds / whole.inMilliseconds * 100).round()}';
}

String _monthName(int month, AppLocalizations l10n) {
  const names = [
    'monthJanuary',
    'monthFebruary',
    'monthMarch',
    'monthApril',
    'monthMay',
    'monthJune',
    'monthJuly',
    'monthAugust',
    'monthSeptember',
    'monthOctober',
    'monthNovember',
    'monthDecember',
  ];
  return switch (names[month - 1]) {
    'monthJanuary' => l10n.monthJanuary,
    'monthFebruary' => l10n.monthFebruary,
    'monthMarch' => l10n.monthMarch,
    'monthApril' => l10n.monthApril,
    'monthMay' => l10n.monthMay,
    'monthJune' => l10n.monthJune,
    'monthJuly' => l10n.monthJuly,
    'monthAugust' => l10n.monthAugust,
    'monthSeptember' => l10n.monthSeptember,
    'monthOctober' => l10n.monthOctober,
    'monthNovember' => l10n.monthNovember,
    'monthDecember' => l10n.monthDecember,
    _ => '',
  };
}

String _statusLabel(StampStatus s, AppLocalizations l10n) {
  switch (s) {
    case StampStatus.checkedIn:
      return l10n.pdfStatusCheckedIn;
    case StampStatus.checkedOut:
      return l10n.pdfStatusCheckedOut;
    case StampStatus.paused:
      return l10n.pdfStatusPaused;
    case StampStatus.notStamped:
      return l10n.pdfStatusNotStamped;
    case StampStatus.unknown:
      // default:
      return l10n.pdfStatusUnknown;
  }
}
