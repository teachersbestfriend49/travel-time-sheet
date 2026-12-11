import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

/// Returns the device's IANA timezone identifier, falling back to `Europe/Berlin`.
Future<String> getIdentifier() async {
  try {
    return (await FlutterTimezone.getLocalTimezone()).identifier;
  } catch (_) {
    // Device timezone unavailable (e.g., on Web); retain fallback.
  }
  return 'Europe/Berlin';
}

Future<tz.Location> getLocation() async {
  return tz.getLocation(await getIdentifier());
}

Future<tz.TZDateTime> getTZDateTimeNow() async {
  return tz.TZDateTime.now(await getLocation());
}

Future<tz.TZDateTime> getTZDateTime(DateTime date) async {
  return tz.TZDateTime.from(date, await getLocation());
}
