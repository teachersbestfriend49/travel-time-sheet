import 'dart:async';

import '../connectivity_monitor.dart';
import '../db_entries/db_entry.dart';
import '../app_settings.dart';

abstract interface class IRemoteDb {
  Future<void> start(bool isOnline);
  Future<void> initialize();
  void stop();

  bool get isDbOnline;
  Future<DateTime?> getServerTime();

  // Incoming external events:
  Future<void> onSettingsChanged(SettingsChange settings);
  void onConnectivityStateChanged(ConnectivityState state);

  // Outgoing status and change streams:
  Stream<RemoteDbState> get sigStatus;
  Stream<DateTime> get sigServerTimeAvailable;
  Stream<RealtimeEventType> get sigPostgresChanges;
  Stream<RemoteDbRequest> get sigRequests;

  Future<List<T>> getEntries<T extends DbEntry>({
    bool? deleted,
    bool? writePending,
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
  });

  Future<T?> getEntry<T extends DbEntry>(String id);

  Future<void> add<T extends DbEntry>(T entry);

  /// Sends a database entry to the remote server.
  Future<void> send<T extends DbEntry>(T entry);
}

/// Connection state of the remote database (Supabase/PostgREST).
enum RemoteDbState {
  /// Initial uninitialized state.
  none,

  /// Local-only mode: no configuration or client available.
  disconnected,

  /// Configured and establishing connection (executing RPC 'get_server_now').
  connecting,

  /// Server time received via RPC 'get_server_now'.
  serverTimeReceived,

  /// Connected, but the remote table schema is invalid (sync disabled).
  schemaInvalid,

  /// Connected with a valid remote table schema.
  online,

  /// Authentication failure (invalid key) or permanent configuration error.
  error,
}

/// Domain enum representing realtime change events on `time_entry`.
/// Decoupled from the Supabase SDK so higher layers do not depend on it.
enum RealtimeEventType { all, insert, update, delete }

enum RemoteDbRequestType { schemaMismatch, information }

/// Signal emitted when the remote layer needs a UI decision or notification.
class RemoteDbRequest {
  final RemoteDbRequestType type;
  final String message;
  final Completer<bool> _decision = Completer<bool>();

  RemoteDbRequest.schemaMismatch(this.message) : type = RemoteDbRequestType.schemaMismatch;

  RemoteDbRequest.information(this.message) : type = RemoteDbRequestType.information;

  Future<bool> get decision => _decision.future;

  void resolve(bool value) {
    if (!_decision.isCompleted) _decision.complete(value);
  }
}
