class UtilTime {
  UtilTime._();
  /*
  /// Returns the device's IANA timezone identifier, falling back to `Europe/Berlin`.
  static Future<String> getIdentifier() async {
    try {
      return (await FlutterTimezone.getLocalTimezone()).identifier;
    } catch (_) {
      // Device timezone unavailable (e.g., on Web); retain fallback.
    }
    return 'Europe/Berlin';
  }

  static Future<tz.Location> getLocation() async {
    return tz.getLocation(await getIdentifier());
  }

  static Future<tz.TZDateTime> getTZDateTimeNow() async {
    return tz.TZDateTime.now(await getLocation());
  }

  static Future<tz.TZDateTime> getTZDateTime(DateTime date) async {
    return tz.TZDateTime.from(date, await getLocation());
  }
*/
}

/// TODO: extend TZDateTime; how to ensure 'tz.' is still required.
///
