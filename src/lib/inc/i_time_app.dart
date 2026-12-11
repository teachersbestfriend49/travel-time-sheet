import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../action_type.dart';
import '../app_settings.dart';
import '../db_entries/db_entry.dart';
import '../db_entries/location_entry.dart';
import '../geo/geo_fence_location_change.dart';
import '../geo/i_geo.dart';
import '../stamp_status.dart';
import 'i_home_page.dart';
import 'i_remote_db.dart';

/// Core application interface exposing state, database operations, and streams.
///
/// UI dialogs are intentionally excluded from this interface; the UI layer
/// invokes [GuiDialogService] statically.
abstract interface class ITimeApp
    implements ITimeAppInit, ITimeAppLocalDb, ITimeAppOther, ITimeAppNotUsed, ITimaAppSignals, ITimeAppBackground {}

abstract interface class ITimeAppInit {
  /// Runs the full application initialization sequence.
  Future<bool> initApp(BuildContext context);

  /// Registers the active home page. Pass `null` to unregister it.
  void setHomePage(IHomePage? iHomePage);
}

abstract interface class ITimeAppLocalDb {
  /// Returns all entries of the requested type from the local database.
  Future<List<T>> dbGetEntries<T extends DbEntry>({
    //  bool? deleted, - used in sync, but not needed in UI
    //  bool? writePending, - used in sync, but not needed in UI
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
    bool? addressMissing,
    tz.TZDateTime? date,
    Duration? revTimeStamp,
    Duration? revTrip,
  });

  Future<void> dbUpdate<T extends DbEntry>({
    required String id,
    bool? deleted,
    //  bool? writePending, - used in sync, but not needed in UI
    String? name, // for notes
    String? address, // for locations
    bool clearAddress = false,
    double? latitude,
    double? longitude,
    double? enterRadiusMeters,
    double? exitRadiusMeters,
    String? color, // for notes
    tz.TZDateTime? timestamp, // for time entries
    ActionType? actionType, // for time entries
    String? activityId, // for time entries
  });

  /// Adds a database entry to the local database.
  Future<void> dbAdd<T extends DbEntry>(T entry);

  /*
  /// Sends a database entry to the remote server.
  Future<void> dbSend<T extends DbEntry>(T entry);

  /// Receives a database entry from the remote server.
  Future<void> dbRecv<T extends DbEntry>(T entry);
*/

  /// Returns the status of a stamp for the given date.
  //  Future<StampStatus> dbGetStampStatus({required tz.TZDateTime date});
  Future<StampState> dbGetStampState({required tz.TZDateTime date});
}

abstract interface class ITimeAppBackground {
  /// Read-only settings available to background-safe modules.
  IReadOnlyAppSettings get settings;

  /// Adds a database entry to the local database.
  Future<void> dbAdd<T extends DbEntry>(T entry);

  Future<List<T>> dbGetEntries<T extends DbEntry>({
    //  bool? deleted, - used in sync, but not needed in UI
    //  bool? writePending, - used in sync, but not needed in UI
    int? fromMs,
    int? toMs,
    int? revTimeStampMs,
    int? revTripMs,
    bool? addressMissing,
    tz.TZDateTime? date,
    Duration? revTimeStamp,
    Duration? revTrip,
  });
}

abstract interface class ITimeAppOther {
  /// Subscribes to [stream] and routes listener failures to the application
  /// error logger. With no [owner], the subscription lives until app shutdown.
  /// When [owner] is supplied, call [unsubscribe] from that owner's dispose
  /// method so its subscriptions are cancelled with its lifecycle.
  void subscribe<T>({
    required Stream<T> stream,
    required void Function(T event) onData,
    Object? owner,
    Function? onError,
  });

  /// Subscribes without keeping [owner] alive through the listener wrapper.
  ///
  /// The callback must use its passed [owner] parameter and must not capture
  /// the owner (`this`) from an outer scope, or that closure can prevent
  /// garbage collection. If the owner has been collected when an event arrives,
  /// the subscription is cancelled automatically.
  void subscribeWeak<T, O extends Object>({
    required O owner,
    required Stream<T> stream,
    required void Function(O owner, T event) onData,
    Function? onError,
  });

  /// Cancels every subscription registered to [owner].
  void unsubscribe(Object owner);

  /// Returns the current device position.
  Future<GeoPosition> getCurrentPosition({GeoPositionEventSource? source});

  /// Opens Windows location settings and reads the current device position.
  //Future<Position> getWindowsLocation({LocationSettings? locationSettings});

  /// Checks whether device location services are enabled.
  Future<bool> isLocationServiceEnabled();

  /// Returns the current Wi-Fi SSID when available.
  Future<String?> getWifiSsid();

  String getCurrenLocationDebugMessage();

  /// Returns the shared device position stream.
  Stream<({GeoPosition position, GeoPositionEventSource source})> get positionStream;

  /// Resolves an address from the supplied device position.
  //Future<void> getAddressFromLatLng(Position position);

  /// Resolves and logs coordinates for an address.
  //Future<void> getCoordinatesFromAddress(String address);

  /// Forwards network changes to the location service.
  void onLocationConnectivityChanged({required bool hasNetwork, required bool wifiConnected});

  /// Returns the last known network connectivity snapshot.
  /// `false` if offline or server unreachable; `true` when connected.
  bool isOnline();

  /// Reloads geofences after saved automatic-stamp locations change.
  Future<void> resyncAutoStampLocations({LocationEntry? newlyRegisteredLocation});

  /// Returns the DeviceName.
  String get deviceName;

  /// User identity used in exported reports.
  String get userName;
  String get userId;

  /// Fetches the current NTP time and returns the offset-corrected local time.
  /// possible usage:
  /// try {
  ///   await _iApp.fetchNtpTime();
  /// } catch (_) {}
  Future<DateTime> fetchNtpTime();

  /// Generates and exports a PDF report.
  Future<void> exportPdf(BuildContext context);

  Future<void> backupLocalDatabase();
  Future<void> backupToGoogleDrive();
  Future<void> restoreFromGoogleDrive();
}

abstract interface class ITimeAppNotUsed {
  /// Returns the application version string (e.g., "1.0.0-web").
  String getTimeAppVersion();
}

abstract interface class ITimaAppSignals {
  /// Emits when local syncable entries change (stamps, updates, deletions, or sync completion).
  Stream<void> get sigLocalDbChanges;

  /// Emits device internet connectivity status (`true` = online, `false` = offline).
  /// Reflects device network availability rather than remote DB state.
  Stream<bool> get sigOnline;

  /// Emits remote database (Supabase) connection state transitions.
  Stream<RemoteDbState> get sigRemoteDbState;

  /// Emits accepted geofence enter/exit changes with the saved location position.
  Stream<GeoFenceLocationChange> get geoFenceLocationChanges;
}

/// Reports timestamps that became available after network connectivity.
class TimesSnapshot {
  final DateTime local;
  final DateTime? ntp;
  final DateTime? server;

  const TimesSnapshot({required this.local, required this.ntp, required this.server});
}

class StampState {
  final StampStatus status;
  final String? activityName;
  const StampState({required this.status, this.activityName});
}
