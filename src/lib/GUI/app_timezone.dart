import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../app_tz_date_time.dart';

/// Central timezone configuration.
///
/// Detects the device timezone (IANA ID) during [init] and sets it as the
/// local timezone for the application. Falls back to [defaultRegionId] on
/// platforms where device timezone detection is unavailable (e.g., Web).
class AppTimezone {
  AppTimezone._();

  /// Fallback timezone used when the device timezone cannot be determined.
  static const String defaultRegionId = 'Europe/Berlin';

  /// Active timezone location. Populated after [init] completes.
  static tz.Location? _location;

  /// Initializes timezone data and detects the device timezone.
  /// Must be called asynchronously once before accessing [location].
  static Future<void> init() async {
    tzdata.initializeTimeZones();

    String regionId = defaultRegionId;
    try {
      final id = await getIdentifier();
      if (id.isNotEmpty) {
        regionId = id;
      }
    } catch (_) {
      // Device timezone unavailable (e.g., on Web); retain default.
    }

    _location = _safeLocation(regionId);
    if (_location != null) {
      tz.setLocalLocation(_location!);
    }
  }

  /// Resolves a [tz.Location] for the given IANA [regionId], returning `null`
  /// if the ID is not present in the timezone database.
  static tz.Location? _safeLocation(String regionId) {
    try {
      return tz.getLocation(regionId);
    } catch (_) {
      return null;
    }
  }

  /// Returns the configured timezone location (available after [init]).
  static tz.Location get location => _location ?? tz.getLocation(defaultRegionId);
}
