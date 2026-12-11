import 'dart:async';

import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import '../app_settings.dart';
import '../db_entries/activity_entry.dart';
import '../db_entries/device_entry.dart';
import '../db_entries/time_entry.dart';
import '../inc/i_remote_db.dart';
import '../inc/i_sync_service.dart' as sync_iface;
import '../inc/i_timekeeper_db.dart';
import '../util.dart';

sync_iface.ISyncService newSyncService(ITimekeeperDb db, IRemoteDb remote) => SyncService(db, remote);

Future<T> _retryPostgresSchemaCache<T>(Future<T> Function() operation) async {
  const maxAttempts = 25;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      return await operation();
    } catch (error, stackTrace) {
      final message = error.toString().toLowerCase();
      if (!message.contains('pgrst205') && !message.contains('pgrst204')) {
        talker.showError('Supabase sync: PostgREST operation', '$error', stackTrace: stackTrace);
        rethrow;
      }
      if (attempt == maxAttempts - 1) {
        talker.showError('Supabase sync: schema cache retry exhausted', '$error', stackTrace: stackTrace);
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
  throw StateError('PostgREST schema-cache retry attempts exhausted.');
}

/// Coordinates bidirectional synchronization between the local database and
/// remote Supabase backend.
///
/// Reacts exclusively to [IRemoteDb] status/realtime signals and local
/// database change notifications ([onLocalDbChanged]).
///
/// Uses a two-tier online guard:
/// 1. Early-exit checks on [IRemoteDb.isDbOnline] before issuing network calls.
/// 2. Server-side guards inside [IRemoteDb] throwing [SyncBlockedException].
class SyncService implements sync_iface.ISyncService {
  final ITimekeeperDb db;
  final IRemoteDb remote;

  SyncService(this.db, this.remote);

  Timer? _syncTimer;
  Timer? _syncDebouncer;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> open() async {}

  // ================= Triggers =================

  @override
  void onRemoteStatusChanged(RemoteDbState status) {
    switch (status) {
      case RemoteDbState.online:
        _startSyncEngine();
        break;
      case RemoteDbState.none:
      case RemoteDbState.disconnected:
      case RemoteDbState.error:
      case RemoteDbState.connecting:
      case RemoteDbState.serverTimeReceived:
      case RemoteDbState.schemaInvalid:
        _stopSyncEngine();
        break;
    }
  }

  // ================= Engine Lifecycle =================

  void _startSyncEngine() {
    if (_syncTimer != null) return;
    startPolling();
    syncAllRemoteWithRetry();
    _flushPending();
  }

  void _stopSyncEngine() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _syncDebouncer?.cancel();
    _syncDebouncer = null;
  }

  @override
  void dispose() {
    _stopSyncEngine();
  }

  /// Debounces incoming realtime change notifications before triggering a pull.
  @override
  void onPostgresChanges(RealtimeEventType rtEvent) {
    _syncDebouncer?.cancel();
    _syncDebouncer = Timer(const Duration(milliseconds: 200), () {
      _syncDebouncer = null;
      syncAllRemoteWithRetry();
    });
  }

  // ================= Local Changes =================

  /// Flushes pending local writes whenever local syncable records are modified.
  @override
  void onLocalDbChanged(tz.TZDateTime timestamp) {
    _flushPending().catchError((Object e, StackTrace stackTrace) {
      talker.showError('Supabase sync: flush after local database change', '$e', stackTrace: stackTrace);
    });
  }

  // ================= Polling =================

  /// Starts periodic fallback synchronization using [AppSettings.pollingInterval].
  void startPolling() {
    _syncTimer?.cancel();
    final interval = Duration(seconds: AppSettings.pollingInterval);
    _syncTimer = Timer.periodic(interval, (_) async {
      await syncAllRemoteWithRetry();
      await _flushPending();
    });
  }

  // ================= Synchronization =================

  /// Pushes unsynced local entries (`write_pending = 1`) to the remote backend.
  Future<void> _flushPending() async {
    if (!remote.isDbOnline) return;
    final pending = await db.getEntries<TimeEntry>(writePending: true);
    for (final entry in pending) {
      if (entry.actionType == ActionType.activityChange) continue;
      final id = entry.id;
      try {
        await remote.send(entry);
        final _ = await db.update<TimeEntry>(id: id, writePending: false);
      } catch (e, stackTrace) {
        talker.showError('Supabase sync: pending time entry ($id)', '$e', stackTrace: stackTrace);
      }
    }
  }

  /// Pushes all local device, activity, and time entries to the remote backend.
  Future<void> syncAllLocal() async {
    if (!remote.isDbOnline) return;
    final devices = await db.getEntries<DeviceEntry>();
    if (devices.isNotEmpty) {
      final device = devices.first;
      try {
        await remote.send(device);
      } catch (e, stackTrace) {
        talker.showError('Supabase sync: upsert device (${device.id})', '$e', stackTrace: stackTrace);
      }
    }

    for (final a in (await db.getEntries<ActivityEntry>())) {
      try {
        await remote.send(a);
      } catch (e, stackTrace) {
        talker.showError('Supabase sync: upsert activity (${a.id})', '$e', stackTrace: stackTrace);
      }
    }

    for (final entry in (await db.getEntries<TimeEntry>())) {
      if (entry.actionType == ActionType.activityChange) continue;
      final id = entry.id;
      try {
        await remote.send(entry);
        final _ = await db.update<TimeEntry>(id: id, writePending: false);
      } catch (e, stackTrace) {
        talker.showError('Supabase sync: local time entry ($id)', '$e', stackTrace: stackTrace);
      }
    }
  }

  /// Pulls remote entries modified since the last read cursor into local storage.
  Future<void> syncAllRemote() async {
    try {
      if (!remote.isDbOnline) return;
      final devices = await db.getEntries<DeviceEntry>();
      if (devices.isEmpty) return;

      final serverTime = await remote.getServerTime();
      if (serverTime == null) return; // server is not available
      final readCursor = AppSettings.getReadCursor() ?? serverTime.toUtc();

      final remoteEntries = await remote.getEntries<TimeEntry>(fromMs: readCursor.millisecondsSinceEpoch);

      for (final e in remoteEntries) {
        final _ = await db.recv<TimeEntry>(e);
      }

      AppSettings.setReadCursor(serverTime);
    } catch (e, stackTrace) {
      talker.showError('Supabase sync: pull remote time entries', '$e', stackTrace: stackTrace);
      rethrow;
    }
  }

  /// Executes [syncAllRemote] wrapped in PostgREST schema-cache retry logic.
  Future<void> syncAllRemoteWithRetry() async {
    await _retryPostgresSchemaCache(syncAllRemote);
  }
}
