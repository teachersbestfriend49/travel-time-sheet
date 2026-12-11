import 'package:timezone/timezone.dart' as tz;

import 'i_remote_db.dart';
import 'i_time_app.dart';

abstract interface class IHomePage {
  /// Triggered when the local database changes at the given [timestamp].
  void onLocalDbChanged(tz.TZDateTime timestamp);

  /// Pushes remote database connection state updates for UI display.
  void onRemoteDbState(RemoteDbState status);

  /// Pushes the latest locally observed, NTP, and Supabase times.
  void onTimeAvailable(TimesSnapshot snapshot);
}
