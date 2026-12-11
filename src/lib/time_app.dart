import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:internet_connection_checker_plus/internet_connection_checker_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ntp/ntp.dart';
import 'package:timezone/timezone.dart' as tz;

import 'db_entries/db_entry.dart';
import 'db_entries/location_entry.dart';
import 'db_entries/time_entry.dart';
import 'db/sqlite/timekeeper_db.dart';
import 'db/sync_service.dart';
import 'db/supabase/remote_db.dart';
import 'geo/i_geo.dart';
import 'geo/geo_fence_location_change.dart';
import 'geo/nominatim_geocoder.dart';
import 'geo/geo_background_service.dart';
import 'gui/gui_dialog_service.dart';
import 'inc/i_home_page.dart';
import 'inc/i_remote_db.dart';
import 'inc/i_sync_service.dart';
import 'inc/i_time_app.dart';
import 'inc/i_timekeeper_db.dart';
import 'l10n/app_localizations.dart';
import 'l10n/app_caption.dart' as cap;
import 'OAuth/google_drive_backup_service.dart';
import 'report/export.dart';
import 'action_type.dart';
import 'app_settings.dart';
import 'connectivity_monitor.dart';
import 'stamp_status.dart';
import 'util.dart';
import 'stream_proxy.dart';
import 'talker_log_exporter.dart';

/// Global navigator key used for lazy dialog context resolution.
final GlobalKey<NavigatorState> materialNavigatorKey = GlobalKey<NavigatorState>();

class _PopRouteIntent extends Intent {
  const _PopRouteIntent();
}

/// Shared base widget for native and web application entry points.
abstract class TimeApp extends StatefulWidget {
  const TimeApp({super.key});

  @override
  TimeAppState createState() => TimeAppState();

  Widget buildPage(BuildContext context, ITimeApp iApp);
}

/// Core application state coordinating local database, remote backend,
/// synchronization engine, and connectivity monitoring.
class TimeAppState extends State<TimeApp> with WidgetsBindingObserver implements ITimeApp {
  BuildContext? _globalContext;
  ITimekeeperDb? _db;
  ISyncService? _sync;
  IRemoteDb? _remoteDb;
  ConnectivityMonitor? _connectivityMonitor;
  String _deviceName = '';
  Object? _error;
  StackTrace? _errorTrace;
  IHomePage? _homePage;
  bool _checkingMissingLocationAddresses = false;
  bool _shutdownLogExportStarted = false;
  bool _hasNetwork = false;
  bool _wifiConnected = false;

  final Set<StreamSubscription<dynamic>> _activeSubscriptions = <StreamSubscription<dynamic>>{};
  final Expando<List<StreamSubscription<dynamic>>> _subscriptionsByOwner = Expando<List<StreamSubscription<dynamic>>>(
    'app subscriptions by owner',
  );
  final Map<StreamSubscription<dynamic>, WeakReference<Object>> _subscriptionOwners =
      <StreamSubscription<dynamic>, WeakReference<Object>>{};
  bool _isDisposed = false;
  int _connectivityUpdateGeneration = 0;

  final StreamProxy<({GeoPosition position, GeoPositionEventSource source})> _proxyGeofencePosition =
      StreamProxy<({GeoPosition position, GeoPositionEventSource source})>();
  final StreamProxy<GeoFenceLocationChange> _proxyGeoFenceLocationChanges = StreamProxy<GeoFenceLocationChange>();
  final StreamProxy<SettingsChange> _proxySettingsChanged = StreamProxy<SettingsChange>();
  final StreamProxy<tz.TZDateTime> _proxyLocalDbChanged = StreamProxy<tz.TZDateTime>();
  final StreamProxy<RemoteDbState> _proxyRemoteDbState = StreamProxy<RemoteDbState>();
  final StreamProxy<DateTime> _proxyServerTimeAvailable = StreamProxy<DateTime>();
  final StreamProxy<RealtimeEventType> _proxyRemoteDbPostgresEvent = StreamProxy<RealtimeEventType>();
  final StreamProxy<RemoteDbRequest> _proxyRemoteDbRequests = StreamProxy<RemoteDbRequest>();
  final StreamProxy<ConnectivityState> _proxyConnectivityStateChanged = StreamProxy<ConnectivityState>();
  DateTime? _ntpTime;
  DateTime? _serverTime;

  @override
  Stream<void> get sigLocalDbChanges => _proxyLocalDbChanged.stream;

  @override
  Stream<RemoteDbState> get sigRemoteDbState => _proxyRemoteDbState.stream;

  @override
  Stream<GeoFenceLocationChange> get geoFenceLocationChanges => _proxyGeoFenceLocationChanges.stream;

  @override
  Stream<bool> get sigOnline =>
      _proxyConnectivityStateChanged.stream.map((state) => state == ConnectivityState.online).distinct();

  @override
  IReadOnlyAppSettings get settings => AppSettings.readOnly;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Defer heavy database initialization until the first frame has mounted
    // so materialNavigatorKey.currentContext is available.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _globalContext = materialNavigatorKey.currentContext;
      if (_globalContext != null) {
        _bootstrapApp(_globalContext!)
            .then((_) {
              if (mounted) setState(() {});
            })
            .catchError((e, st) {
              if (mounted) {
                setState(() {
                  _error = e;
                  _errorTrace = st;
                });
              }
            });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: materialNavigatorKey,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        AppLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en'), Locale('de')],
      locale: const Locale('en'),
      home: Scaffold(body: _buildAppContent(context)),
      builder: (context, child) => Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{SingleActivator(LogicalKeyboardKey.escape): _PopRouteIntent()},
        child: Actions(
          actions: <Type, Action<Intent>>{
            _PopRouteIntent: CallbackAction<Intent>(
              onInvoke: (_) {
                final navigator = materialNavigatorKey.currentState;
                if (navigator != null && navigator.canPop()) unawaited(navigator.maybePop());
                return null;
              },
            ),
          },
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) unawaited(_exportTalkerLogsOnShutdown());
  }

  @override
  void subscribe<T>({
    required Stream<T> stream,
    required void Function(T event) onData,
    Object? owner,
    Function? onError,
  }) {
    _ensureNotDisposed();
    final listenerDescription = owner == null ? 'app-lifetime listener' : '${owner.runtimeType} listener';
    late final StreamSubscription<T> subscription;
    subscription = stream.listen(
      (event) => _invokeListener(onData, <Object?>[event], listenerDescription),
      onError:
          onError ??
          (Object error, StackTrace stackTrace) {
            Util.reportError('$listenerDescription stream error', error, stackTrace);
          },
      onDone: () => _untrackSubscription(subscription),
    );
    _trackSubscription(subscription, owner);
  }

  @override
  void subscribeWeak<T, O extends Object>({
    required O owner,
    required Stream<T> stream,
    required void Function(O owner, T event) onData,
    Function? onError,
  }) {
    _ensureNotDisposed();
    final weakOwner = WeakReference<O>(owner);
    final listenerDescription = '${owner.runtimeType} weak listener';
    late final StreamSubscription<T> subscription;
    subscription = stream.listen(
      (event) {
        final target = weakOwner.target;
        if (target == null) {
          _cancelTrackedSubscription(subscription);
          return;
        }
        _invokeListener(onData, <Object?>[target, event], listenerDescription);
      },
      onError:
          onError ??
          (Object error, StackTrace stackTrace) {
            Util.reportError('$listenerDescription stream error', error, stackTrace);
          },
      onDone: () => _untrackSubscription(subscription),
    );
    _trackSubscription(subscription, owner);
  }

  @override
  void unsubscribe(Object owner) {
    final subscriptions = _subscriptionsByOwner[owner];
    if (subscriptions == null) return;
    for (final subscription in List<StreamSubscription<dynamic>>.of(subscriptions)) {
      _cancelTrackedSubscription(subscription);
    }
  }

  void _ensureNotDisposed() {
    if (_isDisposed) throw StateError('Cannot subscribe after TimeAppState is disposed.');
  }

  void _trackSubscription(StreamSubscription<dynamic> subscription, Object? owner) {
    _activeSubscriptions.add(subscription);
    if (owner == null) return;
    final subscriptions = _subscriptionsByOwner[owner] ?? <StreamSubscription<dynamic>>[];
    subscriptions.add(subscription);
    _subscriptionsByOwner[owner] = subscriptions;
    _subscriptionOwners[subscription] = WeakReference<Object>(owner);
  }

  void _untrackSubscription(StreamSubscription<dynamic> subscription) {
    _activeSubscriptions.remove(subscription);
    final owner = _subscriptionOwners.remove(subscription)?.target;
    if (owner == null) return;
    final subscriptions = _subscriptionsByOwner[owner];
    subscriptions?.remove(subscription);
    if (subscriptions != null && subscriptions.isEmpty) _subscriptionsByOwner[owner] = null;
  }

  void _cancelTrackedSubscription(StreamSubscription<dynamic> subscription) {
    _untrackSubscription(subscription);
    unawaited(_cancelSubscription(subscription));
  }

  void _invokeListener(Function listener, List<Object?> arguments, String description) {
    try {
      final result = Function.apply(listener, arguments);
      if (result is Future) {
        unawaited(
          result.then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              Util.reportError('$description failed', error, stackTrace);
            },
          ),
        );
      }
    } catch (error, stackTrace) {
      Util.reportError('$description failed', error, stackTrace);
    }
  }

  Widget _buildAppContent(BuildContext context) {
    if (_db == null) {
      if (_error != null) {
        return TimeAppErrorScreen(error: _error!, stackTrace: _errorTrace ?? StackTrace.current);
      }
      return const Center(child: CircularProgressIndicator());
    }
    return widget.buildPage(context, this);
  }

  Future<void> _bootstrapApp(BuildContext globalContext) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      _deviceName = await getDeviceName();

      await AppSettings.init();
      AppSettings.deviceName = _deviceName;
      final ITimekeeperDb db = newTimekeeperDb(_deviceName);
      final IRemoteDb remoteDb = newRemoteDb(this);
      final ISyncService sync = newSyncService(db, remoteDb);
      final deviceConnectivityChanges = Connectivity().onConnectivityChanged.asBroadcastStream();
      await GeoBackgroundService().initialize(iApp: this);
      subscribe<TimeEntry>(
        stream: GeoBackgroundService().backgroundTimeEntryStream,
        onData: (entry) => _proxyLocalDbChanged.add(entry.timestamp),
      );
      _proxyGeofencePosition.connect(GeoBackgroundService().positionStream);
      _proxyGeoFenceLocationChanges.connect(GeoBackgroundService().locationChangeStream);
      // subscribe<({GeoPosition position, GeoPositionEventSource source})>(
      //   stream: GeoBackgroundService().positionStream,
      //   onData: (event) {
      //     final position = event.position;
      //     talker.verbose(
      //       'GeoLocation event: ${event.source.name};\n'
      //       '(${position.latitude}, ${position.longitude}) accuracy=${position.accuracy}m.',
      //     );
      //   },
      // );

      final monitor = ConnectivityMonitor(
        healthCheck: () => InternetConnection().hasInternetAccess,
        networkAvailabilityChanges: deviceConnectivityChanges.map(_containsNetwork),
        checkNetworkAvailability: () async {
          final results = await Connectivity().checkConnectivity();
          final hasNetwork = _containsNetwork(results);
          onLocationConnectivityChanged(hasNetwork: hasNetwork, wifiConnected: _containsWifi(results));
          return hasNetwork;
        },
      );

      await Future.wait<void>([db.initialize(), remoteDb.initialize(), sync.initialize()]);

      subscribe<List<ConnectivityResult>>(
        stream: deviceConnectivityChanges,
        onData: (results) {
          onLocationConnectivityChanged(hasNetwork: _containsNetwork(results), wifiConnected: _containsWifi(results));
        },
      );

      // Settings -> RemoteDb
      _proxySettingsChanged.connect(AppSettings.onChange);
      subscribe<SettingsChange>(stream: _proxySettingsChanged.stream, onData: remoteDb.onSettingsChanged);
      subscribe<SettingsChange>(stream: _proxySettingsChanged.stream, onData: GeoBackgroundService().onSettingsChanged);

      // Local DB changes -> SyncService
      _proxyLocalDbChanged.connect(db.sigDbChanged);
      subscribe<tz.TZDateTime>(stream: _proxyLocalDbChanged.stream, onData: sync.onLocalDbChanged);

      // Remote DB status -> SyncService
      _proxyRemoteDbState.connect(remoteDb.sigStatus);
      subscribe<RemoteDbState>(stream: _proxyRemoteDbState.stream, onData: sync.onRemoteStatusChanged);
      _proxyServerTimeAvailable.connect(remoteDb.sigServerTimeAvailable);
      subscribe<DateTime>(
        stream: _proxyServerTimeAvailable.stream,
        onData: (time) {
          _serverTime = time;
          _emitTimeAvailable();
        },
      );

      // Realtime events -> SyncService
      _proxyRemoteDbPostgresEvent.connect(remoteDb.sigPostgresChanges);
      subscribe<RealtimeEventType>(stream: _proxyRemoteDbPostgresEvent.stream, onData: sync.onPostgresChanges);

      // RemoteDb -> UI request handling. RemoteDb remains UI-independent;
      // decisions and notifications are handled at the application boundary.
      _proxyRemoteDbRequests.connect(remoteDb.sigRequests);
      subscribe<RemoteDbRequest>(stream: _proxyRemoteDbRequests.stream, onData: _handleRemoteDbRequest);

      // Device connectivity -> RemoteDb
      _proxyConnectivityStateChanged.connect(monitor.controller);
      subscribe<ConnectivityState>(
        stream: _proxyConnectivityStateChanged.stream,
        onData: remoteDb.onConnectivityStateChanged,
      );
      subscribe<ConnectivityState>(stream: _proxyConnectivityStateChanged.stream, onData: onInternetStateChanged);

      monitor.start();

      DatabaseStartupResult startupResult = await db.open();
      while (startupResult is DatabaseStartupRecoveryRequired) {
        final shouldReset = await GuiDialogService.dialogLocalDbSchemaMismatch(startupResult.message);
        startupResult = await db.recover(shouldReset ? DatabaseRecoveryAction.reset : DatabaseRecoveryAction.abort);
      }

      if (startupResult is DatabaseStartupAborted) {
        await Util.showError(cap.databaseStartupTitle, cap.databaseRecoveryAbortedMessage);
        return;
      }
      if (startupResult is DatabaseStartupFailed) {
        await Util.showError(cap.databaseStartupTitle, '${startupResult.error}');
        return;
      }
      if (startupResult is! DatabaseStartupReady) {
        await Util.showError(cap.databaseStartupTitle, cap.databaseCouldNotOpenMessage);
        return;
      }

      await remoteDb.start(monitor.state == ConnectivityState.online);
      await sync.open();
      _db = db;
      _remoteDb = remoteDb;
      _sync = sync;
      _connectivityMonitor = monitor;
      onLocationConnectivityChanged(hasNetwork: _hasNetwork, wifiConnected: _wifiConnected);
      if (monitor.state == ConnectivityState.online) {
        onInternetStateChanged(ConnectivityState.online);
      }
      subscribe<SettingsChange>(
        stream: AppSettings.onChange,
        onData: (change) {
          if (change == SettingsChange.automaticStampingEnabled ||
              change == SettingsChange.geoLocationEnabled ||
              change == SettingsChange.geoLocationIntervals ||
              change == SettingsChange.geoLocationHighFrequencyRange) {
            unawaited(_configureAutomaticStamping());
          }
          if ((change == SettingsChange.nominatimBaseUrl || change == SettingsChange.reverseAddressResolutionEnabled) &&
              AppSettings.reverseAddressResolutionEnabled &&
              isOnline()) {
            unawaited(_resolveMissingLocationAddresses());
          }
        },
      );
      await _configureAutomaticStamping();
    } catch (e, st) {
      _error = e;
      _errorTrace = st;
      await Util.showError(cap.applicationStartupTitle, '$e', stackTrace: st);
    }
  }

  Future<void> _configureAutomaticStamping() async {
    try {
      if (AppSettings.geoLocationEnabled && AppSettings.automaticStampingEnabled) {
        await GeoBackgroundService().start();
      } else {
        await GeoBackgroundService().stop();
      }
    } catch (error, stackTrace) {
      await Util.showError('Automatic geolocation stamping', '$error', stackTrace: stackTrace);
    }
  }

  @override
  Future<void> resyncAutoStampLocations({LocationEntry? newlyRegisteredLocation}) async {
    await GeoBackgroundService().resyncAutoStampLocations(newlyRegisteredLocation: newlyRegisteredLocation);
  }

  @override
  Future<GeoPosition> getCurrentPosition({GeoPositionEventSource? source}) {
    return GeoBackgroundService().getCurrentPosition(source: source);
  }

  @override
  Future<bool> isLocationServiceEnabled() {
    return GeoBackgroundService().isLocationServiceEnabled();
  }

  @override
  Future<String?> getWifiSsid() {
    return ConnectivityMonitor.getWifiSsid();
  }

  @override
  String getCurrenLocationDebugMessage() {
    return GeoBackgroundService().getCurrenLocationDebugMessage();
  }

  @override
  Stream<({GeoPosition position, GeoPositionEventSource source})> get positionStream {
    return _proxyGeofencePosition.stream;
  }

  /*
  @override
  Future<Position> getWindowsLocation({LocationSettings? locationSettings}) {
    return _geoLocation.getWindowsLocation(locationSettings: locationSettings);
  }

  @override
  Future<void> getAddressFromLatLng(Position position) {
    return _geoLocation.getAddressFromLatLng(position);
  }

  @override
  Future<void> getCoordinatesFromAddress(String address) {
    return _geoLocation.getCoordinatesFromAddress(address);
  }
  */

  @override
  void onLocationConnectivityChanged({required bool hasNetwork, required bool wifiConnected}) {
    _hasNetwork = hasNetwork;
    _wifiConnected = wifiConnected;
    final generation = ++_connectivityUpdateGeneration;
    final monitor = _connectivityMonitor;
    final wifiSsid = wifiConnected && monitor != null ? ConnectivityMonitor.getWifiSsid() : Future<String?>.value(null);
    unawaited(
      wifiSsid
          .then((ssid) {
            if (generation != _connectivityUpdateGeneration) return;
            GeoBackgroundService().onConnectivityChanged(
              hasNetwork: hasNetwork,
              wifiConnected: wifiConnected,
              wifiSSID: ssid ?? '',
            );
          })
          .catchError((Object error, StackTrace stackTrace) {
            talker.reportError('Could not update geolocation connectivity', error, stackTrace);
          }),
    );
  }

  bool _containsNetwork(List<ConnectivityResult> results) => results.any((result) => result != ConnectivityResult.none);

  bool _containsWifi(List<ConnectivityResult> results) => results.contains(ConnectivityResult.wifi);

  // --- Network Status ---
  @override
  bool isOnline() {
    if (_connectivityMonitor == null) return false;
    return _connectivityMonitor!.state == ConnectivityState.online;
  }

  void onInternetStateChanged(ConnectivityState state) {
    talker.verbose('onInternetStateChanged: $state');
    if (state == ConnectivityState.online) {
      unawaited(_reportNtpTime());
      unawaited(_resolveMissingLocationAddresses());
    }
  }

  Future<void> _resolveMissingLocationAddresses() async {
    if (!AppSettings.reverseAddressResolutionEnabled) {
      talker.verbose('Reverse address resolution is disabled in Settings.');
      return;
    }
    if (_checkingMissingLocationAddresses || _db == null) return;
    _checkingMissingLocationAddresses = true;
    try {
      final locations = await dbGetEntries<LocationEntry>(addressMissing: true);
      talker.verbose('Internet connected: ${locations.length} saved locations have a null address.');
      if (locations.isEmpty) return;

      final configuredUrl = AppSettings.nominatimBaseUrl;
      if (configuredUrl == null) {
        talker.warning(
          'Reverse address resolution is enabled, but no private Nominatim '
          'endpoint is configured. Set the base URL in Settings; the public '
          'OSM service must not receive saved personal locations.',
        );
        return;
      }

      final geocoder = NominatimGeocoder(baseUri: NominatimGeocoder.parseBaseUri(configuredUrl));
      try {
        for (final location in locations) {
          if (!AppSettings.reverseAddressResolutionEnabled) break;
          talker.verbose('Requesting address resolution for saved location id=${location.id}.');
          try {
            final address = await geocoder.reverse(latitude: location.latitude, longitude: location.longitude);
            if (!AppSettings.reverseAddressResolutionEnabled) break;
            if (address == null) {
              talker.warning('Nominatim returned no address for location id=${location.id}.');
              continue;
            }
            await dbUpdate<LocationEntry>(id: location.id, address: address);
            talker.verbose('Saved the resolved address for location id=${location.id}.');
          } catch (error, stackTrace) {
            talker.error('Address resolution failed for location id=${location.id}: $error', stackTrace);
          }
        }
      } finally {
        geocoder.close();
      }
    } catch (error, stackTrace) {
      talker.error('Could not resolve saved locations with missing addresses: $error', stackTrace);
    } finally {
      _checkingMissingLocationAddresses = false;
    }
  }

  void _emitTimeAvailable() {
    final snapshot = TimesSnapshot(local: DateTime.now().toUtc(), ntp: _ntpTime, server: _serverTime);
    _homePage?.onTimeAvailable(snapshot);
  }

  Future<void> _reportNtpTime() async {
    try {
      final local = DateTime.now();
      final offsetMs = await NTP.getNtpOffset(localTime: local);
      _ntpTime = local.add(Duration(milliseconds: offsetMs));
      _emitTimeAvailable();
    } catch (e, st) {
      _reportError(cap.fetchNtpTimeErrorTitle, e, st);
    }
  }

  @override
  void setHomePage(IHomePage? iHomePage) {
    final previousHomePage = _homePage;
    if (previousHomePage != null) unsubscribe(previousHomePage);
    _homePage = iHomePage;
    if (iHomePage == null) return;

    subscribe<RemoteDbState>(
      stream: _proxyRemoteDbState.stream,
      onData: (state) {
        try {
          iHomePage.onRemoteDbState(state);
        } catch (e, st) {
          Util.reportError(cap.homePageRemoteStateListenerLabel, e, st);
        }
      },
      owner: iHomePage,
      onError: (Object e, StackTrace st) => Util.reportError(cap.homePageRemoteStateStreamLabel, e, st),
    );
    subscribe<tz.TZDateTime>(
      stream: _proxyLocalDbChanged.stream,
      onData: (timestamp) {
        try {
          iHomePage.onLocalDbChanged(timestamp);
        } catch (e, st) {
          Util.reportError(cap.homePageLocalDatabaseListenerLabel, e, st);
        }
      },
      owner: iHomePage,
      onError: (Object e, StackTrace st) => Util.reportError(cap.homePageLocalDatabaseStreamLabel, e, st),
    );
  }

  @override
  Future<void> dbAdd<T extends DbEntry>(T entry) async {
    try {
      final added = await _db!.add<T>(entry);
      if (added != null) {
        GeoBackgroundService().notifyDatabaseChanged(added);
        if (added is LocationEntry && AppSettings.reverseAddressResolutionEnabled && isOnline()) {
          unawaited(_resolveMissingLocationAddresses());
        }
      }
    } catch (e) {
      await Util.showError(cap.addEntryErrorTitle, '$e');
    }
  }

  @override
  String get deviceName => _deviceName;

  @override
  String get userName => AppSettings.userName ?? '';

  @override
  String get userId => AppSettings.userId ?? '';

  @override
  Future<bool> initApp(BuildContext context) async {
    try {
      final l10n = AppLocalizations.of(context)!;
      final DbCheckResult checkResult = _db!.isValid;

      switch (checkResult) {
        case DbCheckResult.none:
          await GuiDialogService.showFatal(l10n.dbNotInitialized);
          return false;
        case DbCheckResult.ok:
          break;
        case DbCheckResult.integrityAborted:
          await GuiDialogService.showFatal(l10n.dbIntegrityAborted);
          return false;
        case DbCheckResult.rebuildFailed:
          await GuiDialogService.showFatal(l10n.dbRebuildFailed);
          return false;
        case DbCheckResult.schemaAborted:
          await GuiDialogService.showFatal(l10n.dbSchemaAborted);
          return false;
        case DbCheckResult.resetFailed:
          await GuiDialogService.showFatal(l10n.dbResetFailed);
          return false;
      }

      return true;
    } catch (e) {
      await Util.showError(cap.initAppErrorTitle, '$e');
    }

    return false;
  }

  @override
  Future<StampState> dbGetStampState({required tz.TZDateTime date}) async {
    try {
      return await _db!.getStampState(date: date);
    } catch (e, st) {
      await Util.showError(cap.getStampStateErrorTitle, '$e', stackTrace: st);
      return const StampState(status: StampStatus.notStamped);
    }
  }

  @override
  String getTimeAppVersion() => cap.timeAppVersion;

  Future<String> getDeviceName() async {
    try {
      if (kIsWeb) return cap.webDeviceName;
      final info = DeviceInfoPlugin();
      switch (defaultTargetPlatform) {
        case TargetPlatform.windows:
          try {
            final w = await info.windowsInfo;
            return '${(w as dynamic).deviceName}';
          } catch (_) {
            try {
              final w = await info.windowsInfo;
              return '${(w as dynamic).machineName}';
            } catch (_) {
              return cap.windowsDeviceName;
            }
          }
        case TargetPlatform.android:
          final a = await info.androidInfo;
          return '${a.manufacturer} ${a.model}';
        case TargetPlatform.iOS:
          return (await info.iosInfo).name;
        default:
          return cap.unknownDeviceName;
      }
    } catch (e, st) {
      await Util.showError(cap.getDeviceNameErrorTitle, '$e', stackTrace: st);
      return cap.unknownDeviceName;
    }
  }

  @override
  Future<DateTime> fetchNtpTime() async {
    try {
      final myTime = DateTime.now();
      final offsetMs = await NTP.getNtpOffset(localTime: myTime);
      return myTime.add(Duration(milliseconds: offsetMs));
    } catch (e, st) {
      await Util.showError(cap.fetchNtpTimeErrorTitle, '$e', stackTrace: st);
      return DateTime.now();
    }
  }

  @override
  Future<void> exportPdf(BuildContext context) async {
    try {
      await Export.exportPdf(this, context);
    } catch (e, st) {
      await Util.showError(cap.exportPdfErrorTitle, '$e', stackTrace: st);
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_exportTalkerLogsOnShutdown());

    for (final subscription in List<StreamSubscription<dynamic>>.of(_activeSubscriptions)) {
      _cancelTrackedSubscription(subscription);
    }

    unawaited(_proxySettingsChanged.dispose());
    unawaited(_proxyGeofencePosition.dispose());
    unawaited(_proxyGeoFenceLocationChanges.dispose());
    unawaited(_proxyLocalDbChanged.dispose());
    unawaited(_proxyRemoteDbState.dispose());
    unawaited(_proxyServerTimeAvailable.dispose());
    unawaited(_proxyRemoteDbPostgresEvent.dispose());
    unawaited(_proxyRemoteDbRequests.dispose());
    unawaited(_proxyConnectivityStateChanged.dispose());

    try {
      _connectivityMonitor?.stop();
      unawaited(GeoBackgroundService().dispose());
      _sync?.dispose();
      _remoteDb?.stop();
      unawaited(_db?.close());
    } catch (e, st) {
      Util.reportError('dispose()', e, st);
    }
    super.dispose();
  }

  Future<void> _exportTalkerLogsOnShutdown() async {
    if (_shutdownLogExportStarted || !AppSettings.talkerExportOnShutdownEnabled) return;
    _shutdownLogExportStarted = true;
    try {
      await TalkerLogExporter.export();
    } catch (error, stackTrace) {
      debugPrint('Could not export Talker logs during application shutdown: $error\n$stackTrace');
    }
  }

  @override
  Future<void> backupLocalDatabase() async {
    try {
      await _db!.backupDatabase();
    } catch (e, st) {
      await Util.showError(cap.backupLocalDatabaseErrorTitle, '$e', stackTrace: st);
    }
  }

  @override
  Future<void> backupToGoogleDrive() async {
    final service = GoogleDriveBackupService(
      databasePath: _db!.fileName,
      closeDatabase: () async {
        await _db?.close();
      },
      openDatabase: () async {
        final result = await _db!.open();
        if (result is! DatabaseStartupReady) {
          throw StateError('The SQLite database could not be reopened.');
        }
      },
      rememberPermission: !AppSettings.googleDriveAlwaysAsk,
    );
    await service.backup();
  }

  @override
  Future<void> restoreFromGoogleDrive() async {
    final service = GoogleDriveBackupService(
      databasePath: _db!.fileName,
      closeDatabase: () async {
        await _db?.close();
      },
      openDatabase: () async {
        final result = await _db!.open();
        if (result is! DatabaseStartupReady) {
          throw StateError('The SQLite database could not be reopened.');
        }
      },
      rememberPermission: !AppSettings.googleDriveAlwaysAsk,
    );
    await service.restore();
  }

  void _reportError(String title, Object error, [StackTrace? stackTrace]) {
    talker.error('$title: $error', stackTrace);
  }

  Future<void> _handleRemoteDbRequest(RemoteDbRequest request) async {
    try {
      switch (request.type) {
        case RemoteDbRequestType.schemaMismatch:
          final context = materialNavigatorKey.currentContext;
          final l10n = context == null ? null : AppLocalizations.of(context);
          final shouldReset = await GuiDialogService.dialogLocalDbSchemaMismatch(
            l10n?.remoteSchemaResetPrompt ?? 'Do you want to reset the remote schema?',
          );
          request.resolve(shouldReset);
          break;
        case RemoteDbRequestType.information:
          await GuiDialogService.showInfo(request.message);
          request.resolve(false);
          break;
      }
    } catch (e, st) {
      request.resolve(false);
      _reportError('Remote database request', e, st);
    }
  }

  Future<void> _cancelSubscription(StreamSubscription<dynamic> subscription) async {
    try {
      await subscription.cancel();
    } catch (error, stackTrace) {
      Util.reportError(cap.subscriptionCancellationFailureMessage, error, stackTrace);
    }
  }

  @override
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
  }) async {
    try {
      if (date != null) {
        if (fromMs != null || toMs != null) {
          await Util.showError(
            cap.getEntriesErrorTitle,
            'Date and time range are mutually exclusive.',
            stackTrace: StackTrace.current,
          );
          return [];
        }

        fromMs = DateTime(date.year, date.month, date.day).millisecondsSinceEpoch;
        toMs = fromMs + const Duration(days: 1).inMilliseconds;
      }

      if (revTimeStamp != null) {
        if (revTimeStampMs != null) {
          await Util.showError(
            cap.getEntriesErrorTitle,
            'Rev timestamp and rev timestamp ms are mutually exclusive.',
            stackTrace: StackTrace.current,
          );
          return [];
        }
        revTimeStampMs = revTimeStamp.inMilliseconds;
      }

      if (revTrip != null) {
        if (revTripMs != null) {
          await Util.showError(
            cap.getEntriesErrorTitle,
            'Rev trip and rev trip ms are mutually exclusive.',
            stackTrace: StackTrace.current,
          );
          return [];
        }
        revTripMs = revTrip.inMilliseconds;
      }

      return await _db!.getEntries<T>(
        deleted: false,
        writePending: null,
        fromMs: fromMs,
        toMs: toMs,
        revTimeStampMs: revTimeStampMs,
        revTripMs: revTripMs,
        addressMissing: addressMissing,
      );
    } catch (e) {
      await Util.showError(cap.getNotesErrorTitle, '$e');
    }

    return [];
  }

  @override
  Future<void> dbUpdate<T extends DbEntry>({
    required String id,
    bool? deleted,
    //  bool? writePending,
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
  }) async {
    try {
      final updated = await _db!.update<T>(
        id: id,
        deleted: deleted,
        writePending: null,
        name: name,
        address: address,
        clearAddress: clearAddress,
        latitude: latitude,
        longitude: longitude,
        enterRadiusMeters: enterRadiusMeters,
        exitRadiusMeters: exitRadiusMeters,
        color: color,
        timestamp: timestamp,
        actionType: actionType,
        activityId: activityId,
      );
      if (updated != null) {
        GeoBackgroundService().notifyDatabaseChanged(updated);
        if (updated is LocationEntry &&
            (latitude != null || longitude != null || clearAddress) &&
            AppSettings.reverseAddressResolutionEnabled &&
            isOnline()) {
          unawaited(_resolveMissingLocationAddresses());
        }
      }
    } catch (e) {
      await Util.showError(cap.getNotesErrorTitle, '$e');
    }
  }
}
