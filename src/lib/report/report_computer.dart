import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import '../db_entries/time_entry.dart';
import '../db_entries/activity_entry.dart';
import '../db_entries/location_entry.dart';
import '../geo/location_name_resolver.dart';
import '../stamp_status.dart';
import 'report_model.dart';

class ReportComputer {
  static const Duration _restMin = Duration(hours: 11); // Minimum rest time ('R')

  ReportComputer();

  /// The entries include stamps from 24 hours before [from] to evaluate the
  /// preceding stamp status, including rest-time violations.
  /// If no stamps exist in that period, the status defaults to checked out.
  /// The latest trip, break, and check-in/check-out stamps are also supplied
  /// for status evaluation; missing values are passed as null.
  /// Creates the working-hours report grouped by month, day, and period.
  Future<ExportReport> compute({
    required String deviceId,
    required String userName,
    required String userId,
    required List<ActivityEntry> activities,
    List<LocationEntry> locations = const [],
    required List<TimeEntry> timeEntries,
    required DateTime from,
    required DateTime to,
    TimeEntry? lastStartStopBreak, // within 24h
    TimeEntry? lastTravelStart, // within 1 year if no trailing TravelStop
    String? deviceName,
    String? unknownDeviceLabel,
    String? noNoteLabel,
  }) async {
    // Include soft-deleted notes so historical report entries keep their names.
    final nameById = {for (final a in activities) a.id: a.name};
    final locationNameById = {for (final location in locations) location.id: location.name};

    timeEntries.sort((a, b) => a.timestamp.compareTo(b.timestamp));

    // Group by local calendar day at midnight.
    final byDay = <int, List<TimeEntry>>{};
    for (final e in timeEntries) {
      (byDay[e.timestamp.dayStart.millisecondsSinceEpoch] ??= []).add(e);
    }
    final sortedKeys = byDay.keys.toList()..sort();

    final startStatus = _deriveStartStatus(lastStartStopBreak, lastTravelStart);

    final dayReports = <int, DayReport>{};
    var first = true;
    for (final key in sortedKeys) {
      final dayEntries = byDay[key]!;
      final report = DayReport(dayEntries.first.timestamp.dayStart, deviceId, deviceName);
      report.statusAtStart = first ? startStatus : dayReports.values.last.statusAtEnd;
      first = false;
      _computeDayWork(report, dayEntries, nameById, locationNameById, noNoteLabel);

      // Pre-booking: a day without a valid period that starts checked in or
      // on a break (not travelling and not checked out).
      if (!report.hasWork &&
          (report.statusAtStart == StampStatus.checkedIn || report.statusAtStart == StampStatus.paused)) {
        report.incompletePreBooking = true;
        report.statusAtEnd = StampStatus.checkedOut; // Folgetag beginnt ausgestempelt
      }

      dayReports[key] = report;
    }

    // Rest-time violation ('R'): gap between the previous end and current start.
    final workingKeys = dayReports.keys.where((k) => dayReports[k]!.hasWork).toList()..sort();
    for (var i = 1; i < workingKeys.length; i++) {
      final prev = dayReports[workingKeys[i - 1]]!;
      final curr = dayReports[workingKeys[i]]!;
      if (prev.endTs != null && curr.beginTs != null && curr.beginTs!.difference(prev.endTs!) < _restMin) {
        curr.restViolation = true;
      }
    }

    // Sunday ('S').
    for (final r in dayReports.values) {
      if (r.hasWork && r.date.weekday == DateTime.sunday) {
        r.workedSunday = true;
      }
    }

    // Include geofence-only days so their location stamps appear in the report.
    final monthMap = <String, MonthReport>{};
    for (final r in dayReports.values.where((d) => d.hasWork || d.incompletePreBooking || d.geoStamps.isNotEmpty)) {
      final key = '${r.date.year}-${r.date.month.toString().padLeft(2, '0')}';
      final m = monthMap.putIfAbsent(key, () => MonthReport(r.date.year, r.date.month));
      m.addDay(r);
    }
    final months = monthMap.values.toList()
      ..sort((a, b) {
        final byYear = a.year.compareTo(b.year);
        if (byYear != 0) return byYear;
        return a.month.compareTo(b.month);
      });

    return ExportReport(userName, userId, deviceName ?? unknownDeviceLabel ?? '', from, to)..months.addAll(months);
  }

  /// Creates the trip report grouped by month and trip.
  ///
  /// Each trip is represented as one trip group (trip start to trip end).
  /// The part of each trip on every day is calculated:
  ///   - a trip starting before the day runs until 24:00
  ///   - a trip ending after the day starts at 00:00
  /// Neither 00:00 nor 24:00 is displayed in the table.
  Future<TripExportReport> computeTrip({
    required String deviceId,
    required String userName,
    required String userId,
    required List<TimeEntry> timeEntries,
    required DateTime from,
    required DateTime to,
    TimeEntry? lastTravelStart,
    String? deviceName,
    String? unknownDeviceLabel,
  }) async {
    // Keep trip stamps only.
    final stamps =
        timeEntries.where((e) => e.actionType == ActionType.tripStart || e.actionType == ActionType.tripEnd).toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    // Pair trip stamps: trip start ... trip end.
    final trips = <TripSegment>[];
    TripSegment? current;
    for (final e in stamps) {
      if (e.actionType == ActionType.tripStart) {
        current = TripSegment(e.timestamp, null);
        trips.add(current);
      } else if (e.actionType == ActionType.tripEnd) {
        if (current != null) {
          current.end = e.timestamp;
          current = null;
        }
      }
    }

    // Expand each trip into days through the report end.
    for (final trip in trips) {
      _addTripDays(trip, from, to);
    }

    // Group by month.
    final monthMap = <String, TripMonthReport>{};
    for (final trip in trips) {
      for (final day in trip.days) {
        final key = '${day.dayStart.year}-${day.dayStart.month.toString().padLeft(2, '0')}';
        final m = monthMap.putIfAbsent(key, () => TripMonthReport(day.dayStart.year, day.dayStart.month));
        if (!m.trips.any((t) => t.start == trip.start)) {
          m.addTrip(trip);
        }
      }
    }
    final months = monthMap.values.toList()
      ..sort((a, b) {
        final byYear = a.year.compareTo(b.year);
        if (byYear != 0) return byYear;
        return a.month.compareTo(b.month);
      });

    return TripExportReport(userName, userId, deviceName ?? unknownDeviceLabel ?? '', from, to)..months.addAll(months);
  }

  void _addTripDays(TripSegment trip, DateTime from, DateTime to) {
    final start = trip.start;
    final end = trip.end; // may be null (open)

    var day = tz.TZDateTime(tz.local, start.year, start.month, start.day);
    final reportStartDay = tz.TZDateTime(tz.local, from.year, from.month, from.day);
    final reportEndDay = tz.TZDateTime(tz.local, to.year, to.month, to.day);

    while (day.isBefore(reportEndDay) || day.isAtSameMomentAs(reportEndDay)) {
      // Skip days before the report starts.
      if (day.isAfter(reportStartDay) || day.isAtSameMomentAs(reportStartDay)) {
        final dayStart = day;
        final dayEnd = day.add(const Duration(days: 1));

        // Trip start on this day.
        final begin = start.isBefore(dayStart) ? dayStart : start;

        // Trip end on this day.
        DateTime tripEnd;
        if (end == null) {
          tripEnd = dayEnd; // open -> day end (24:00)
        } else if (end.isBefore(dayStart)) {
          tripEnd = dayStart; // trip already ended
        } else if (end.isAfter(dayEnd)) {
          tripEnd = dayEnd; // trip continues
        } else {
          tripEnd = end; // trip ends today
        }

        final showBegin = !begin.isAtSameMomentAs(dayStart);
        final showEnd = !tripEnd.isAtSameMomentAs(dayEnd);

        final duration = tripEnd.difference(begin);

        // Store the duration in the segment.
        final seg = TripDaySegment(dayStart, begin, tripEnd, showBegin, showEnd);
        seg.duration = duration;
        trip.days.add(seg);

        // Stop when the trip ends today or has already ended.
        if (end != null && !end.isAfter(dayEnd)) {
          break;
        }
      }
      day = day.add(const Duration(days: 1));
    }
  }

  StampStatus _deriveStartStatus(TimeEntry? lastSSB, TimeEntry? lastTravel) {
    final s = lastSSB;
    if (s != null) {
      switch (s.actionType) {
        case ActionType.checkIn:
        case ActionType.breakEnd:
          return StampStatus.checkedIn;
        case ActionType.checkOut:
          return StampStatus.checkedOut;
        case ActionType.breakStart:
          return StampStatus.paused;
        case ActionType.tripStart:
        case ActionType.tripEnd:
        case ActionType.activityChange:
        case ActionType.geoIn:
        case ActionType.geoOut:
          return StampStatus.unknown;
      }
    }
    return StampStatus.checkedOut; // Vortag fehlt → Reset
  }

  void _computeDayWork(
    DayReport report,
    List<TimeEntry> dayEntries,
    Map<String, String> nameById,
    Map<String, String> locationNameById,
    String? noNoteLabel,
  ) {
    final sorted = List<TimeEntry>.from(dayEntries)..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    if (sorted.isEmpty) return;

    WorkPeriod? current;
    String? currentActivity;
    TimeEntry? lastEntry;

    for (final e in sorted) {
      lastEntry = e;
      // Truncate timestamps to full minutes so breaks and work are calculated
      // consistently in minutes.
      final stamp = _roundToMinute(e.timestamp);
      switch (e.actionType) {
        case ActionType.activityChange:
          currentActivity = _activityName(e, nameById);
          // Record a note only for a real, selected activity.
          if (e.activityId.isNotEmpty) {
            report.notes.add(NoteEntry(e.timestamp, currentActivity));
          }
          break;
        case ActionType.checkIn:
          current = WorkPeriod(stamp, activityName: currentActivity);
          break;
        case ActionType.breakStart:
          current?.breakStartTs = stamp;
          break;
        case ActionType.breakEnd:
          if (current != null && current.breakStartTs != null) {
            current.breakTime += stamp.difference(current.breakStartTs!);
            current.breakStartTs = null;
          }
          break;
        case ActionType.checkOut:
          if (current != null) {
            // If a break is open, close it at check-out.
            if (current.breakStartTs != null) {
              current.breakTime += stamp.difference(current.breakStartTs!);
              current.breakStartTs = null;
            }
            current.end = stamp;
            current.workingTime = stamp.difference(current.start) - current.breakTime;
            final actName = current.activityName ?? noNoteLabel ?? '';
            report.activityWork[actName] = (report.activityWork[actName] ?? Duration.zero) + current.workingTime;
            if (current.workingTime + current.breakTime > const Duration(hours: 24)) {
              current.incomplete = true;
            }
            report.periods.add(current);
            current = null;
          }
          break;
        case ActionType.tripStart:
          break;
        case ActionType.tripEnd:
          break;
        case ActionType.geoIn:
        case ActionType.geoOut:
          report.geoStamps.add(
            GeoStampReportEntry(
              e.timestamp,
              resolveLocationName(e.activityId, locationNameById),
              e.actionType == ActionType.geoIn,
            ),
          );
          break;
      }
    }

    // Sort notes by time, then alphabetically for equal timestamps.
    report.notes.sort((a, b) {
      final byTime = a.time.compareTo(b.time);
      if (byTime != 0) return byTime;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    final openPeriod = current;
    if (openPeriod != null) {
      openPeriod.incomplete = true; // open = incomplete
      report.periods.add(openPeriod);
    }

    // Calculate totals from complete periods only.
    Duration working = Duration.zero;
    Duration brk = Duration.zero;
    DateTime? begin;
    DateTime? end;
    for (final p in report.periods) {
      if (!p.incomplete) {
        working += p.workingTime;
        brk += p.breakTime;
        if (begin == null || p.start.isBefore(begin)) begin = p.start;
        if (p.end != null && (end == null || p.end!.isAfter(end))) end = p.end;
      }
    }

    report.workingTime = working;
    report.breakTime = brk;
    report.beginTs = begin;
    report.endTs = end;
    report.hasWork = report.periods.isNotEmpty;
    report.statusAtEnd = _statusAtEnd(lastEntry, openPeriod != null);
  }

  StampStatus _statusAtEnd(TimeEntry? last, bool hasOpenPeriod) {
    if (last == null || hasOpenPeriod) return StampStatus.checkedOut;
    switch (last.actionType) {
      case ActionType.checkOut:
        return StampStatus.checkedOut;
      case ActionType.checkIn:
        return StampStatus.checkedIn;
      case ActionType.breakEnd:
        return StampStatus.checkedIn;
      case ActionType.breakStart:
        return StampStatus.paused;
      case ActionType.tripStart:
      case ActionType.tripEnd:
      case ActionType.activityChange:
      case ActionType.geoIn:
      case ActionType.geoOut:
        return StampStatus.unknown;
    }
  }

  String _activityName(TimeEntry e, Map<String, String> nameById) {
    final id = e.activityId;
    if (id.isEmpty) return '';
    return nameById[id] ?? '';
  }

  /// Truncates seconds and milliseconds instead of rounding.
  /// This keeps break and work calculations aligned to displayed minutes.
  tz.TZDateTime _roundToMinute(tz.TZDateTime t) {
    final roundedMs = t.millisecondsSinceEpoch ~/ 60000 * 60000; // truncate
    final dt = DateTime.fromMillisecondsSinceEpoch(roundedMs);
    return tz.TZDateTime(t.location, dt.year, dt.month, dt.day, dt.hour, dt.minute);
  }
}

extension DateTimeExt on DateTime {
  /// Returns a UTC day key for grouping.
  int get key => DateTime.utc(year, month, day).millisecondsSinceEpoch;
}

extension TZDateTimeExt on tz.TZDateTime {
  /// Returns a UTC day key for grouping.
  int get key => DateTime.utc(year, month, day).millisecondsSinceEpoch;

  /// Returns the local calendar day at midnight as a grouping key.
  tz.TZDateTime get dayStart => tz.TZDateTime(tz.local, year, month, day);
}
