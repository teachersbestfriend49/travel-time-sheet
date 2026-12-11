import 'dart:async';
//import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
//import 'package:flutter/foundation.dart' show FlutterError, kIsWeb;
import 'package:flutter_localizations/flutter_localizations.dart' as flutter_localizations;
import 'package:material_ui/material_ui.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_localizations.dart';
import 'about_page.dart';
import 'app_timezone.dart';
import 'credits_page.dart';
import 'entry_list_widget.dart';
import 'settings_page.dart';
import 'stamp_widget.dart';
import 'tools_page.dart';
import '../action_type.dart';
import '../inc/i_home_page.dart';
import '../inc/i_remote_db.dart';
import '../inc/i_time_app.dart';
import '../stamp_status.dart';
import '../time_app.dart';
import '../util.dart';
import '../talker_log_exporter.dart';
import '../OAuth/unified_google_auth.dart';
import '../db_entries/time_entry.dart';
import '../app_tz_date_time.dart';

/// Top-right overflow menu options.
enum HomeMenuChoice { tools, settings, logs, credits, about, export }

Future<void> entry() async {
  WidgetsFlutterBinding.ensureInitialized();

  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/Roboto_Licence_OFL.txt');
    yield LicenseEntryWithLineBreaks(['google_fonts_roboto'], license);
  });

  _installGlobalErrorHandlers();

  // Initializes google_sign_in on Android/iOS/iPadOS (does nothing on Windows)
  await UnifiedGoogleAuth.initialize();

  // Initializes the timezone data.
  tz.initializeTimeZones();
  await AppTimezone.init();
  runApp(const TimekeeperApp());
}

void _installGlobalErrorHandlers() {
  final previousFlutterErrorHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    recordUnhandledTalkerError(details.exception, details.stack, source: 'Flutter');
    previousFlutterErrorHandler?.call(details);
  };

  final previousPlatformErrorHandler = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    recordUnhandledTalkerError(error, stackTrace, source: 'asynchronous');
    previousPlatformErrorHandler?.call(error, stackTrace);
    return true;
  };
}

class TimekeeperApp extends TimeApp {
  const TimekeeperApp({super.key});

  @override
  Widget buildPage(BuildContext context, ITimeApp iApp) {
    return HomePage(iApp: iApp);
  }
}

class HomePage extends StatefulWidget {
  final ITimeApp iApp;
  const HomePage({super.key, required this.iApp});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> implements IHomePage {
  StampStatus _status = StampStatus.notStamped;
  String? _selectedActivityName;
  bool _initialized = false;

  /// Currently selected date whose entries are displayed in the entry list.
  DateTime _selectedDate = DateTime.now();

  /// Current remote database connection state pushed from the backend.
  RemoteDbState _remoteDbState = RemoteDbState.disconnected;
  TimesSnapshot? _times;

  final GlobalKey<EntryListWidgetState> _entryListKey = GlobalKey();

  ITimeApp get _iApp => widget.iApp;

  @override
  void dispose() {
    _iApp.setHomePage(null);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _iApp.setHomePage(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _init();
    }
  }

  @override
  void onLocalDbChanged(tz.TZDateTime timestamp) {
    final eventDay = _dayKey(timestamp);

    // Reload entries and status only if the change affects the selected day.
    if (eventDay == _dayKey(_selectedDate)) {
      _entryListKey.currentState?.reload();
      _refreshStatus();
    }
  }

  @override
  void onRemoteDbState(RemoteDbState status) {
    if (status != _remoteDbState) {
      _remoteDbState = status;
      if (mounted) setState(() {});
    }
  }

  @override
  void onTimeAvailable(TimesSnapshot snapshot) {
    if (mounted) setState(() => _times = snapshot);
  }

  /// Updates the selected date and triggers a rebuild to pass it to child widgets.
  void _onDateChanged(DateTime date) {
    _selectedDate = date;
    setState(() {});
  }

  Future<void> _init() async {
    final ok = await _iApp.initApp(context);
    if (!ok) return;
    await _refreshStatus();
    if (mounted) setState(() {});
  }

  // ================= Stamping Logic =================

  Future<void> _onStamp(ActionType type, [String? activityId, tz.TZDateTime? stampTime]) async {
    // Persists the stamp to the local DB; UI updates are driven by onLocalDbChanged.
    await _iApp.dbAdd<TimeEntry>(
      TimeEntry(actionType: type, activityId: activityId ?? '', timestamp: await getTZDateTimeNow()),
    );
  }

  Future<void> _refreshStatus() async {
    final state = await _iApp.dbGetStampState(date: await getTZDateTime(_selectedDate));
    if (mounted) {
      setState(() {
        _status = state.status;
        _selectedActivityName = state.activityName;
      });
    }
  }

  // ================= Menu Navigation =================

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (context) => SettingsPage(iApp: _iApp)));
  }

  /// Opens the developer log viewer.
  void _openLogs() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => Localizations.override(
          context: routeContext,
          delegates: [
            ...AppLocalizations.localizationsDelegates,
            // Talker uses Flutter's Material widgets, so it needs the matching delegate.
            // ignore: deprecated_member_use
            flutter_localizations.GlobalMaterialLocalizations.delegate,
          ],
          child: TalkerScreen(
            talker: talker,
            appBarLeading: BackButton(onPressed: () => unawaited(Navigator.of(routeContext).maybePop())),
            theme: const TalkerScreenTheme(logColors: {ServiceLog.logKey: Colors.lightBlueAccent}),
          ),
        ),
      ),
    );
  }

  Future<void> _openMenuChoice(HomeMenuChoice choice) async {
    switch (choice) {
      case HomeMenuChoice.tools:
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ToolsPage(iApp: _iApp)));
      case HomeMenuChoice.settings:
        await _openSettings();
      case HomeMenuChoice.logs:
        _openLogs();
      case HomeMenuChoice.credits:
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CreditsPage()));
      case HomeMenuChoice.about:
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutPage()));
      case HomeMenuChoice.export:
        await _iApp.exportPdf(context);
    }
  }

  // ================= GUI =================

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appTitle),
        actions: [
          ConnectionStatusBadge(iApp: _iApp, status: _remoteDbState, snapshot: _times),
          PopupMenuButton<HomeMenuChoice>(
            icon: const Icon(Icons.more_vert),
            tooltip: l10n.moreTooltip,
            onSelected: _openMenuChoice,
            itemBuilder: (context) => [
              PopupMenuItem(value: HomeMenuChoice.tools, child: Text(l10n.menuTools)),
              PopupMenuItem(value: HomeMenuChoice.settings, child: Text(l10n.menuSettings)),
              PopupMenuItem(value: HomeMenuChoice.logs, child: Text(l10n.menuLogs)),
              PopupMenuItem(value: HomeMenuChoice.credits, child: Text(l10n.menuCredits)),
              PopupMenuItem(value: HomeMenuChoice.about, child: Text(l10n.menuAbout)),
              // File export is only supported on non-web platforms with filesystem access.
              if (!kIsWeb) const PopupMenuItem(value: HomeMenuChoice.export, child: Icon(Icons.share)),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24.0),
          children: [
            StampWidget(
              iApp: _iApp,
              onStamped: _onStamp,
              status: _status,
              selectedActivityName: _selectedActivityName,
              date: _selectedDate,
            ),
            const SizedBox(height: 24),
            EntryListWidget(key: _entryListKey, iApp: _iApp, date: _selectedDate, onDateChanged: _onDateChanged),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
}

// ================= Remote Connection Status Indicator =================

class ConnectionStatusBadge extends StatelessWidget {
  final ITimeApp iApp;
  final RemoteDbState status;
  final TimesSnapshot? snapshot;

  const ConnectionStatusBadge({super.key, required this.iApp, required this.status, required this.snapshot});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final (icon, color, label) = _describe(status, l10n);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: color),
          ),
          if (snapshot != null) ...[const SizedBox(width: 8), _TimesDisplay(snapshot: snapshot!)],
          const SizedBox(width: 10),
          Icon(
            iApp.isOnline() ? Icons.signal_cellular_alt : Icons.signal_cellular_alt_2_bar,
            size: 14,
            color: Colors.blueGrey,
          ),
        ],
      ),
    );
  }

  (IconData, Color, String) _describe(RemoteDbState s, AppLocalizations l10n) {
    switch (s) {
      case RemoteDbState.none:
      case RemoteDbState.disconnected:
        return (Icons.cloud_off, Colors.red, l10n.statusDisconnected);
      case RemoteDbState.connecting:
        return (Icons.hourglass_top, Colors.orange, l10n.statusConnecting);
      case RemoteDbState.serverTimeReceived:
        return (Icons.hourglass_bottom, Colors.orange, l10n.statusServerTime);
      case RemoteDbState.online:
        return (Icons.cloud_done, Colors.green, l10n.statusOnline);
      case RemoteDbState.schemaInvalid:
        return (Icons.warning_amber, Colors.red, l10n.statusSchemaInvalid);
      case RemoteDbState.error:
        return (Icons.error_outline, Colors.red, l10n.statusError);
    }
  }
}

class _TimesDisplay extends StatelessWidget {
  final TimesSnapshot snapshot;
  const _TimesDisplay({required this.snapshot});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final ntpShort = snapshot.ntp != null ? 'NTP ${_time(snapshot.ntp!)}' : 'NTP —';
    final ntpFull = snapshot.ntp != null ? '${_time(snapshot.ntp!)} UTC' : l10n.ntpUnavailable;
    return Tooltip(
      message: l10n.timesTooltip(_time(snapshot.local), ntpFull, _time(snapshot.server)),
      child: Text(
        '🕘 ${_time(snapshot.local)} · $ntpShort · Server ${_time(snapshot.server)}',
        style: const TextStyle(fontSize: 10, color: Colors.grey),
      ),
    );
  }

  String _time(DateTime? t) {
    if (t == null) return '—';
    final u = t.toUtc();
    return '${_two(u.hour)}:${_two(u.minute)}:${_two(u.second)}';
  }

  String _two(int n) => n.toString().padLeft(2, '0');
}
