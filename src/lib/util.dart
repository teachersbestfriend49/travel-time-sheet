import 'dart:async';
import 'dart:math';

import 'package:timezone/timezone.dart' as tz;

import 'gui/gui_dialog_service.dart';
import 'platform/platform.dart';
import 'db_entries/time_entry.dart';
import 'app_talker.dart';

export 'app_talker.dart';

/// Stateless utility helpers for the application.
///
/// UI dialogs are intentionally excluded and reside in [GuiDialogService].
class Util {
  Util._();

  /// Returns `true` if [e] falls on the current local calendar day.
  static bool isToday(TimeEntry e) {
    final now = DateTime.now();
    return e.timestamp.year == now.year && e.timestamp.month == now.month && e.timestamp.day == now.day;
  }

  static String _hex2(int n) {
    const hex = '0123456789abcdef';
    return hex[n >> 4] + hex[n & 0x0f];
  }

  /// Generates a random RFC 4122 version 4 UUID string.
  static String generateUuid() {
    final rng = Random();
    final b = List<int>.generate(16, (_) => rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    return '${_hex2(b[0])}${_hex2(b[1])}${_hex2(b[2])}${_hex2(b[3])}-'
        '${_hex2(b[4])}${_hex2(b[5])}-'
        '${_hex2(b[6])}${_hex2(b[7])}-'
        '${_hex2(b[8])}${_hex2(b[9])}-'
        '${_hex2(b[10])}${_hex2(b[11])}${_hex2(b[12])}'
        '${_hex2(b[13])}${_hex2(b[14])}${_hex2(b[15])}';
  }

  static Future<void> showError(String title, String message, {StackTrace? stackTrace}) async {
    talker.error('$title: $message', stackTrace);
    try {
      await GuiDialogService.showMessage(title, message);
    } catch (dialogError) {
      //talker.info('${cap.errorDialogFailureMessage}: $dialogError\n$dialogStackTrace');
    }
  }

  static void reportError(String title, Object error, [StackTrace? stackTrace]) {
    talker.error('$title: $error', stackTrace);
  }

  static void closeApp() {
    fatalExit();
  }
}

extension StreamControllerGuard<T> on StreamController<T> {
  /// Adds [value] to the stream only if the controller has not been closed.
  void addIfOpen(T value) {
    if (!isClosed) add(value);
  }
}

/// Resolves potential Daylight Saving Time (DST) ambiguities during fall-back
/// transitions where a wall-clock time occurs twice on the same day.
class TimeZoneConflictResolver {
  final tz.Location location;

  TimeZoneConflictResolver(this.location);

  /// Returns a sorted list of matching [tz.TZDateTime] instances (`[DST, standard]`)
  /// if the given wall-clock time is ambiguous, or an empty list if unique.
  List<tz.TZDateTime> checkForDSTConflict({
    required int year,
    required int month,
    required int day,
    required int hour,
    required int minute,
  }) {
    final utcOptionA = DateTime.utc(year, month, day, hour, minute).subtract(const Duration(hours: 2));
    final utcOptionB = DateTime.utc(year, month, day, hour, minute).subtract(const Duration(hours: 1));

    final localA = tz.TZDateTime.from(utcOptionA, location);
    final localB = tz.TZDateTime.from(utcOptionB, location);

    if (localA.hour == hour &&
        localA.minute == minute &&
        localB.hour == hour &&
        localB.minute == minute &&
        localA.millisecondsSinceEpoch != localB.millisecondsSinceEpoch) {
      return localA.isBefore(localB) ? [localA, localB] : [localB, localA];
    }

    return [];
  }
}
