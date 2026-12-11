import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_localizations.dart';
import 'app_timezone.dart';
import 'dst_date_time_picker.dart';
import '../inc/i_time_app.dart';
import '../action_type.dart';
import '../db_entries/activity_entry.dart';
import '../db_entries/location_entry.dart';
import '../db_entries/time_entry.dart';
import '../app_tz_date_time.dart';
import '../geo/location_name_resolver.dart';

class EntryListWidget extends StatefulWidget {
  final ITimeApp iApp;
  final DateTime date;
  final ValueChanged<DateTime>? onDateChanged;

  const EntryListWidget({super.key, required this.iApp, required this.date, this.onDateChanged});

  @override
  State<EntryListWidget> createState() => EntryListWidgetState();
}

class EntryListWidgetState extends State<EntryListWidget> {
  List<TimeEntry> _entries = [];
  List<ActivityEntry> _activities = [];
  Map<String, String> _locationNameById = {};
  bool _loading = false;

  static const double listHeight = 300;

  ITimeAppLocalDb get _iApp => widget.iApp;

  @override
  void initState() {
    super.initState();
    _loadEntries();
  }

  @override
  void didUpdateWidget(covariant EntryListWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.date != oldWidget.date) {
      _loadEntries();
    }
  }

  Future<void> _loadEntries() async {
    setState(() => _loading = true);
    final List<TimeEntry> timeEntries = await _iApp.dbGetEntries<TimeEntry>(date: await getTZDateTime(widget.date));
    final List<ActivityEntry> activityEntries = await _iApp.dbGetEntries<ActivityEntry>();
    final List<LocationEntry> locations = await _iApp.dbGetEntries<LocationEntry>();
    _entries = timeEntries.reversed.toList();
    _activities = (activityEntries.isEmpty) ? [] : activityEntries;
    _locationNameById = {for (final location in locations) location.id: location.name};
    if (mounted) setState(() => _loading = false);
  }

  void reload() => _loadEntries();

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && picked != widget.date) {
      widget.onDateChanged?.call(picked);
    }
  }

  Future<void> _editEntry(TimeEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final type = entry.actionType;

    // entry.timestamp is already a tz.TZDateTime in the configured app timezone.
    tz.TZDateTime time = entry.timestamp;
    var newType = type;
    String? newActivity = entry.activityId;
    final activities = _activities;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(l10n.editEntryTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(l10n.timeLabel),
                    const SizedBox(width: 16),
                    InkWell(
                      onTap: () async {
                        // Only the time is modified; the date remains fixed.
                        final picked = await pickTimeDSTSafe(
                          context,
                          AppTimezone.location,
                          widget.date,
                          TimeOfDay.fromDateTime(time),
                        );
                        if (picked == null) return;
                        setDialogState(() => time = picked);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8.0),
                        child: Text(
                          '${DateFormat('HH:mm').format(time)} ${time.timeZoneName}',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(l10n.actionLabel),
                DropdownButton<ActionType>(
                  value: newType,
                  onChanged: (v) {
                    setDialogState(() => newType = v!);
                  },
                  items: ActionType.values
                      .map((t) => DropdownMenuItem(value: t, child: Text(_actionLabel(t, l10n))))
                      .toList(),
                ),
                if (newType == ActionType.activityChange) ...[
                  const SizedBox(height: 8),
                  Text(l10n.noteLabel),
                  DropdownButton<String>(
                    value: newActivity,
                    onChanged: (v) => setDialogState(() => newActivity = v),
                    items: [
                      DropdownMenuItem<String>(value: null, child: Text(l10n.noneOption)),
                      ...activities.map((a) => DropdownMenuItem<String>(value: a.id, child: Text(a.name))),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                _iApp.dbUpdate<TimeEntry>(id: entry.id, deleted: true);
                Navigator.of(context).pop();
                reload();
              },
              child: Text(l10n.deleteButton, style: const TextStyle(color: Colors.red)),
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancelButton)),
            ElevatedButton(
              onPressed: () async {
                await _iApp.dbUpdate<TimeEntry>(
                  id: entry.id,
                  timestamp: time,
                  actionType: newType,
                  activityId: newType == ActionType.activityChange ? newActivity : null,
                );
                if (context.mounted) Navigator.of(context).pop();
                reload();
              },
              child: Text(l10n.saveButton),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(tz.TZDateTime t) {
    return '${DateFormat('HH:mm').format(t)} ${t.timeZoneName}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                ElevatedButton.icon(
                  onPressed: _selectDate,
                  icon: const Icon(Icons.calendar_today),
                  label: Text(DateFormat('dd.MM.yyyy').format(widget.date)),
                ),
                IconButton(icon: const Icon(Icons.refresh), onPressed: _loading ? null : _loadEntries),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: listHeight,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _entries.isEmpty
                  ? Padding(padding: const EdgeInsets.symmetric(vertical: 16.0), child: Text(l10n.noEntriesForDay))
                  : ListView.builder(
                      itemCount: _entries.length,
                      itemBuilder: (context, index) {
                        final entry = _entries[index];
                        final type = entry.actionType;
                        final idx = _activities.indexWhere((a) => a.id == entry.activityId);
                        final activity = idx >= 0 ? _activities[idx] : ActivityEntry.none();
                        final activityName = _activityName(entry, activity, _locationNameById);
                        return Dismissible(
                          key: Key(entry.id),
                          direction: DismissDirection.endToStart,
                          onDismissed: (_) {
                            _iApp.dbUpdate<TimeEntry>(id: entry.id, deleted: true);
                            reload();
                          },
                          background: Container(
                            color: Colors.red,
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: const Icon(Icons.delete, color: Colors.white),
                          ),
                          child: InkWell(
                            onTap: () => _editEntry(entry),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: _color(type),
                                child: Icon(_icon(type), color: Colors.white),
                              ),
                              title: Text(_formatTime(entry.timestamp)),
                              subtitle: Text('${_actionLabel(type, l10n)} · $activityName'),
                              trailing: Text('#${entry.id.substring(0, 8)}'),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Color _color(ActionType t) {
    switch (t) {
      case ActionType.checkIn:
        return Colors.green;
      case ActionType.checkOut:
        return Colors.blue;
      case ActionType.breakStart:
      case ActionType.breakEnd:
        return Colors.orange;
      case ActionType.activityChange:
        return Colors.purple;
      case ActionType.tripStart:
      case ActionType.tripEnd:
        return Colors.teal;
      case ActionType.geoIn:
      case ActionType.geoOut:
        return Colors.indigo;
    }
  }

  IconData _icon(ActionType t) {
    switch (t) {
      case ActionType.checkIn:
        return Icons.login;
      case ActionType.checkOut:
        return Icons.logout;
      case ActionType.breakStart:
        return Icons.pause;
      case ActionType.breakEnd:
        return Icons.play_arrow;
      case ActionType.activityChange:
        return Icons.flag;
      case ActionType.tripStart:
        return Icons.trip_origin;
      case ActionType.tripEnd:
        return Icons.flag;
      case ActionType.geoIn:
        return Icons.location_on;
      case ActionType.geoOut:
        return Icons.location_off;
    }
  }
}

String _activityName(TimeEntry entry, ActivityEntry activity, Map<String, String> locationNameById) {
  if (entry.actionType != ActionType.geoIn && entry.actionType != ActionType.geoOut) {
    return activity.name;
  }

  final locationName = resolveLocationName(entry.activityId, locationNameById);
  return locationName.isNotEmpty ? locationName : activity.name;
}

/// Resolves the localized display label for an [ActionType].
String _actionLabel(ActionType t, AppLocalizations l10n) {
  switch (t) {
    case ActionType.checkIn:
      return l10n.actionCheckIn;
    case ActionType.checkOut:
      return l10n.actionCheckOut;
    case ActionType.breakStart:
      return l10n.actionBreakStart;
    case ActionType.breakEnd:
      return l10n.actionBreakEnd;
    case ActionType.activityChange:
      return l10n.actionActivityChange;
    case ActionType.tripStart:
      return l10n.actionTripStart;
    case ActionType.tripEnd:
      return l10n.actionTripEnd;
    case ActionType.geoIn:
      return 'Geo in';
    case ActionType.geoOut:
      return 'Geo out';
  }
}
