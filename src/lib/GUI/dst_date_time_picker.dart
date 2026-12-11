import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_localizations.dart';
import '../util.dart';

/// Prompts the user to pick a date and time, resolving ambiguous timestamps
/// during Daylight Saving Time transitions (summer to winter time).
///
/// Returns a [tz.TZDateTime] with an explicit offset, or `null` if canceled.
Future<tz.TZDateTime?> pickDateTimeDSTSafe(BuildContext context, tz.Location location, {DateTime? initialDate}) async {
  final DateTime? pickedDate = await showDatePicker(
    context: context,
    initialDate: initialDate ?? DateTime.now(),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );
  if (pickedDate == null) return null;

  if (!context.mounted) return null;
  final TimeOfDay? pickedTime = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(pickedDate));
  if (pickedTime == null) return null;

  final resolver = TimeZoneConflictResolver(location);
  final List<tz.TZDateTime> conflicts = resolver.checkForDSTConflict(
    year: pickedDate.year,
    month: pickedDate.month,
    day: pickedDate.day,
    hour: pickedTime.hour,
    minute: pickedTime.minute,
  );

  if (conflicts.isNotEmpty) {
    if (!context.mounted) return null;
    final l10n = AppLocalizations.of(context)!;
    final tz.TZDateTime? selectedOption = await showDialog<tz.TZDateTime>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(l10n.dstConflictTitle),
          content: Text(l10n.dstConflictMessage(pickedTime.format(dialogContext))),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(conflicts[0]), child: Text(l10n.dstFirstPass)),
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(conflicts[1]), child: Text(l10n.dstSecondPass)),
          ],
        );
      },
    );
    return selectedOption;
  }

  return tz.TZDateTime(location, pickedDate.year, pickedDate.month, pickedDate.day, pickedTime.hour, pickedTime.minute);
}

/// Prompts the user to pick a time on a fixed [day], resolving ambiguous
/// timestamps during Daylight Saving Time transitions (summer to winter time).
///
/// Returns a [tz.TZDateTime] with an explicit offset, or `null` if canceled.
Future<tz.TZDateTime?> pickTimeDSTSafe(
  BuildContext context,
  tz.Location location,
  DateTime day,
  TimeOfDay? initialTime,
) async {
  final TimeOfDay? pickedTime = await showTimePicker(context: context, initialTime: initialTime ?? TimeOfDay.now());
  if (pickedTime == null) return null;

  final resolver = TimeZoneConflictResolver(location);
  final List<tz.TZDateTime> conflicts = resolver.checkForDSTConflict(
    year: day.year,
    month: day.month,
    day: day.day,
    hour: pickedTime.hour,
    minute: pickedTime.minute,
  );

  if (conflicts.isNotEmpty) {
    if (!context.mounted) return null;
    final l10n = AppLocalizations.of(context)!;
    final tz.TZDateTime? selectedOption = await showDialog<tz.TZDateTime>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(l10n.dstConflictTitle),
          content: Text(l10n.dstConflictMessage(pickedTime.format(dialogContext))),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(conflicts[0]), child: Text(l10n.dstFirstPass)),
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(conflicts[1]), child: Text(l10n.dstSecondPass)),
          ],
        );
      },
    );
    return selectedOption;
  }

  return tz.TZDateTime(location, day.year, day.month, day.day, pickedTime.hour, pickedTime.minute);
}
