import '../stamp_status.dart'; // StampStatus (existiert bereits)

/// Container for aggregated time-tracking entries.
/// Represents one working day in the report.

/// A work period (check-in to check-out), possibly with an open break.
class WorkPeriod {
  final DateTime start;
  DateTime? end; // null = open (no check-out)
  DateTime? breakStartTs; // null = no open break
  Duration workingTime = Duration.zero;
  Duration breakTime = Duration.zero;
  final String? activityName;
  bool incomplete = false; // >24 hours or open; excluded from totals

  WorkPeriod(this.start, {this.end, this.breakStartTs, this.activityName});
}

class DayReport {
  final DateTime date;
  final String deviceId;
  final String? deviceName;
  int? firstTs;
  int? lastTs;

  StampStatus statusAtStart = StampStatus.unknown;
  StampStatus statusAtEnd = StampStatus.unknown;

  List<WorkPeriod> periods = [];

  Duration workingTime = Duration.zero;
  Duration breakTime = Duration.zero;
  DateTime? beginTs;
  DateTime? endTs;

  bool restViolation = false;
  bool workedSunday = false;
  bool incompletePreBooking = false;
  bool hasWork = false;

  final Map<String, Duration> activityWork = {};

  /// Notes (activity changes) for the day, sorted by time.
  final List<NoteEntry> notes = [];
  final List<GeoStampReportEntry> geoStamps = [];

  DayReport(this.date, this.deviceId, this.deviceName);
}

/// A note (activity change) with a timestamp and name.
class NoteEntry {
  final DateTime time;
  final String name;

  NoteEntry(this.time, this.name);
}

/// A geofence arrival or departure recorded during the day.
class GeoStampReportEntry {
  final DateTime time;
  final String locationName;
  final bool isArrival;

  GeoStampReportEntry(this.time, this.locationName, this.isArrival);
}

class MonthReport {
  final int year;
  final int month;
  final List<DayReport> days = [];
  final Map<String, Duration> activityTotals = {};

  MonthReport(this.year, this.month);

  void addDay(DayReport day) {
    days.add(day);
    day.activityWork.forEach((actName, dur) {
      activityTotals[actName] = (activityTotals[actName] ?? Duration.zero) + dur;
    });
  }
}

class ExportReport {
  final String userName;
  final String userId;
  final String deviceName;
  final DateTime from;
  final DateTime to;
  final List<MonthReport> months = [];

  ExportReport(this.userName, this.userId, this.deviceName, this.from, this.to);
}

/// A trip from trip start to trip end, possibly spanning multiple days.
class TripSegment {
  final DateTime start;
  DateTime? end; // may be set later
  final List<TripDaySegment> days = [];

  TripSegment(this.start, this.end);
}

/// The part of a trip that falls within one day.
class TripDaySegment {
  final DateTime dayStart; // local midnight
  final DateTime begin; // trip start on this day, possibly day start
  final DateTime end; // trip end on this day, possibly day end
  final bool showBegin; // show begin (not 00:00)
  final bool showEnd; // show end (not 24:00)
  Duration duration = Duration.zero;

  TripDaySegment(this.dayStart, this.begin, this.end, this.showBegin, this.showEnd);
}

class TripMonthReport {
  final int year;
  final int month;
  final List<TripSegment> trips = [];

  TripMonthReport(this.year, this.month);

  void addTrip(TripSegment trip) {
    trips.add(trip);
  }
}

class TripExportReport {
  final String userName;
  final String userId;
  final String deviceName;
  final DateTime from;
  final DateTime to;
  final List<TripMonthReport> months = [];

  TripExportReport(this.userName, this.userId, this.deviceName, this.from, this.to);
}
