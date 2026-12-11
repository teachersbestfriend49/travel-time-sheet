import 'package:timezone/timezone.dart' as tz;

import 'i_remote_db.dart';

abstract interface class ISyncService {
  Future<void> open();
  Future<void> initialize();
  void dispose();

  // Signals from the remote database:
  void onRemoteStatusChanged(RemoteDbState status);
  void onPostgresChanges(RealtimeEventType rtEvent);

  // Signals from the local database:
  /// Invoked when local syncable entries have been modified.
  void onLocalDbChanged(tz.TZDateTime timestamp);
}
