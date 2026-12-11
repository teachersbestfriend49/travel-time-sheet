import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_localizations.dart';
import 'app_timezone.dart';
import 'dst_date_time_picker.dart';
import '../action_type.dart';
import '../db_entries/activity_entry.dart';
import '../inc/i_time_app.dart';
import '../stamp_status.dart';
import '../db_entries/time_entry.dart';
import '../app_tz_date_time.dart';

typedef StampedCallback = void Function(ActionType type, [String? activityId, tz.TZDateTime? stampTime]);

class StampWidget extends StatelessWidget {
  final ITimeApp iApp;
  final StampedCallback onStamped;
  final StampStatus status;
  final String? selectedActivityName;

  /// Target date for stamping (selected in the entry list).
  final DateTime date;

  const StampWidget({
    super.key,
    required this.iApp,
    required this.onStamped,
    required this.status,
    required this.selectedActivityName,
    required this.date,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.stampHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            _statusField(l10n),
            const SizedBox(height: 12),
            _activityField(l10n),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: () => _stamp(context, ActionType.checkIn),
                  icon: const Icon(Icons.login),
                  label: Text(l10n.checkInButton),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                ),
                ElevatedButton.icon(
                  onPressed: () => _stamp(context, ActionType.checkOut),
                  icon: const Icon(Icons.logout),
                  label: Text(l10n.checkOutButton),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.blue),
                ),
                ElevatedButton.icon(
                  onPressed: () => _stamp(context, ActionType.breakStart),
                  icon: const Icon(Icons.pause),
                  label: Text(l10n.breakStartButton),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                ),
                ElevatedButton.icon(
                  onPressed: () => _stamp(context, ActionType.breakEnd),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(l10n.breakEndButton),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                ),
                ElevatedButton.icon(
                  onPressed: () => _stamp(context, ActionType.tripStart),
                  icon: const Icon(Icons.trip_origin),
                  label: Text(l10n.tripStartButton),
                ),
                ElevatedButton.icon(
                  onPressed: () => _stamp(context, ActionType.tripEnd),
                  icon: const Icon(Icons.flag),
                  label: Text(l10n.tripEndButton),
                ),
                ElevatedButton.icon(
                  onPressed: () => _pickActivity(context),
                  icon: const Icon(Icons.edit),
                  label: Text(l10n.noteButton),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusField(AppLocalizations l10n) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: _statusColor(status), borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Icon(_statusIcon(status), color: Colors.white),
          const SizedBox(width: 8),
          Text(
            l10n.statusPrefix(_statusLabel(status, l10n)),
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _activityField(AppLocalizations l10n) {
    final name = selectedActivityName ?? l10n.nonePlain;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          const Icon(Icons.flag, color: Colors.black87),
          const SizedBox(width: 8),
          Text(l10n.notePrefix(name), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  // ================= Stamping Logic =================

  /// Records a stamp of the given [type].
  /// Uses the current time if [date] is today; otherwise opens a picker
  /// for retroactive entry.
  Future<void> _stamp(BuildContext context, ActionType type) async {
    final stampTime = await _resolveStampTime(context);
    if (stampTime != null) {
      onStamped(type, null, stampTime);
    }
  }

  /// Resolves the timestamp for a stamp action.
  /// - Today: returns the current timestamp in the active location.
  /// - Other dates: prompts the user for a time, defaulting to the last
  ///   recorded timestamp on that day.
  /// - Returns `null` if the picker is canceled.
  Future<tz.TZDateTime?> _resolveStampTime(BuildContext context) async {
    final now = DateTime.now();
    final isToday = date.year == now.year && date.month == now.month && date.day == now.day;
    if (isToday) {
      return tz.TZDateTime.from(now, await getLocation());
    }
    final initial = await _lastUsedTime();
    final initialDateTime = initial ?? DateTime(date.year, date.month, date.day, now.hour, now.minute);
    if (!context.mounted) return null;
    return pickDateTimeDSTSafe(context, AppTimezone.location, initialDate: initialDateTime);
  }

  /// Returns the timestamp of the last entry on [date], or `null` if none exist.
  Future<DateTime?> _lastUsedTime() async {
    try {
      final tzDate = await getTZDateTime(date);
      final entries = await iApp.dbGetEntries<TimeEntry>(date: tzDate);
      if (entries.isEmpty) return null;
      return entries.last.timestamp;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickActivity(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final stampTime = await _resolveStampTime(context);
    if (stampTime == null) return;

    final activities = await _availableActivities();
    if (!context.mounted) return;
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.selectNoteTitle),
        content: SizedBox(
          width: 300,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: activities.length,
            itemBuilder: (context, index) {
              final a = activities[index];
              return ListTile(
                title: Text(a.name),
                subtitle: a.color.isNotEmpty ? Text(l10n.colorPrefix(a.color)) : null,
                onTap: () => Navigator.of(context).pop(a.id),
              );
            },
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancelButton))],
      ),
    );
    if (selected != null) {
      onStamped(ActionType.activityChange, selected, stampTime);
    }
  }

  Future<List<ActivityEntry>> _availableActivities() async {
    final activities = await iApp.dbGetEntries<ActivityEntry>();
    activities.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return activities;
  }

  Color _statusColor(StampStatus s) {
    switch (s) {
      case StampStatus.checkedIn:
        return Colors.green;
      case StampStatus.checkedOut:
        return Colors.blue;
      case StampStatus.paused:
        return Colors.orange;
      case StampStatus.notStamped:
        return Colors.grey;
      case StampStatus.unknown:
        return Colors.blue;
    }
  }

  IconData _statusIcon(StampStatus s) {
    switch (s) {
      case StampStatus.checkedIn:
        return Icons.login;
      case StampStatus.checkedOut:
        return Icons.logout;
      case StampStatus.paused:
        return Icons.pause;
      case StampStatus.notStamped:
        return Icons.schedule;
      case StampStatus.unknown:
        return Icons.logout;
    }
  }

  String _statusLabel(StampStatus s, AppLocalizations l10n) {
    switch (s) {
      case StampStatus.checkedIn:
        return l10n.stampStatusCheckedIn;
      case StampStatus.checkedOut:
        return l10n.stampStatusCheckedOut;
      case StampStatus.paused:
        return l10n.stampStatusPaused;
      case StampStatus.notStamped:
        return l10n.stampStatusNotStamped;
      case StampStatus.unknown:
        return l10n.stampStatusUnknown;
    }
  }
}
