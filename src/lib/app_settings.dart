import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_talker.dart';
import 'app_stream_controller.dart';
import 'l10n/app_caption.dart' as cap;

/// Identifies which setting property was modified.
enum SettingsChange {
  dbEnabled,
  automaticStampingEnabled,
  geoLocationEnabled,
  geoLocationIntervals,
  geoLocationHighFrequencyRange,
  apiUrl,
  anonKey,
  serviceRole,
  email,
  password,
  userName,
  userId,
  nominatimBaseUrl,
  reverseAddressResolutionEnabled,
}

/// Connection status of the remote database (Supabase).
enum SupabaseStatus { disconnected, connected, error }

/// Read-only settings needed by background geolocation services.
abstract interface class IReadOnlyAppSettings {
  bool get automaticStampingEnabled;
  bool get geoLocationEnabled;
  int get geoLocationMinInterval;
  int get geoLocationMaxInterval;
  bool get geoLocationIntervalOverrideEnabled;
  int get geoLocationHighFrequencyRangeMeters;
}

class _AppSettingsReadOnly implements IReadOnlyAppSettings {
  const _AppSettingsReadOnly();

  @override
  bool get automaticStampingEnabled => AppSettings.automaticStampingEnabled;
  @override
  bool get geoLocationEnabled => AppSettings.geoLocationEnabled;
  @override
  int get geoLocationMinInterval => AppSettings.geoLocationMinInterval;
  @override
  int get geoLocationMaxInterval => AppSettings.geoLocationMaxInterval;
  @override
  bool get geoLocationIntervalOverrideEnabled => AppSettings.geoLocationIntervalOverrideEnabled;
  @override
  int get geoLocationHighFrequencyRangeMeters => AppSettings.geoLocationHighFrequencyRangeMeters;
}

/// Central settings manager backed by [SharedPreferences].
///
/// Nullable Supabase keys indicate local-only mode when unset.
class AppSettings {
  static late final SharedPreferences _prefs;
  static const IReadOnlyAppSettings readOnly = _AppSettingsReadOnly();

  // --- Streams ---

  /// Broadcasts changes to Supabase configuration settings.
  static final StreamController<SettingsChange> _changeController = StreamController<SettingsChange>.broadcast();

  /// Broadcasts Supabase connection status updates.
  static final StreamController<SupabaseStatus> _statusController = StreamController<SupabaseStatus>.broadcast();

  /// Stream of changes to remote database and user settings.
  static Stream<SettingsChange> get onChange => _changeController.stream;

  /// Stream of connection status transitions.
  static Stream<SupabaseStatus> get statusStream => _statusController.stream;

  // --- Polling Interval ---

  /// Minimum allowed polling interval in seconds.
  static const int minPollingInterval = 1;

  /// Maximum allowed polling interval in seconds.
  static const int maxPollingInterval = 3600;

  /// Default polling interval in seconds.
  static const int defaultPollingInterval = 15;

  static int _pollingInterval = defaultPollingInterval;

  /// Interval in seconds between remote synchronization polling cycles.
  static int get pollingInterval => _pollingInterval;

  /// Controls whether remote database connections are permitted.
  static bool _remoteDbEnabled = true;
  static bool _talkerMemoryLoggingEnabled = true;
  static bool _talkerExportOnShutdownEnabled = false;

  /// Initializes [SharedPreferences] and loads persisted defaults.
  /// Must be called once at application startup.
  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _pollingInterval = _prefs.getInt(cap.keyPollingInterval) ?? defaultPollingInterval;
    _remoteDbEnabled = _prefs.getBool(cap.keyRemoteDbEnabled) ?? true;
    _talkerMemoryLoggingEnabled = _prefs.getBool(cap.keyTalkerMemoryLoggingEnabled) ?? true;
    _talkerExportOnShutdownEnabled = _prefs.getBool(cap.keyTalkerExportOnShutdownEnabled) ?? false;
    talker.configure(settings: talker.settings.copyWith(useHistory: _talkerMemoryLoggingEnabled));
    if (!_talkerMemoryLoggingEnabled) talker.history.clear();
  }

  /// Refreshes this isolate's preferences and broadcasts the supplied change.
  ///
  /// Background isolates use this to observe settings updates without exposing
  /// mutation APIs to their application interface.
  static Future<void> refreshFromStore(SettingsChange change) async {
    await _prefs.reload();
    _pollingInterval = _prefs.getInt(cap.keyPollingInterval) ?? defaultPollingInterval;
    _remoteDbEnabled = _prefs.getBool(cap.keyRemoteDbEnabled) ?? true;
    _talkerMemoryLoggingEnabled = _prefs.getBool(cap.keyTalkerMemoryLoggingEnabled) ?? true;
    _talkerExportOnShutdownEnabled = _prefs.getBool(cap.keyTalkerExportOnShutdownEnabled) ?? false;
    talker.configure(settings: talker.settings.copyWith(useHistory: _talkerMemoryLoggingEnabled));
    if (!_talkerMemoryLoggingEnabled) talker.history.clear();
    _notifyChange(change);
  }

  // --- Remote DB Enabled ---

  static bool get remoteDbEnabled => _remoteDbEnabled;

  /// Device name used as the local entry device identifier.
  static String? get deviceName => _prefs.getString(cap.keyDeviceName);

  static set deviceName(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyDeviceName);
    } else {
      _prefs.setString(cap.keyDeviceName, value);
    }
  }

  static set remoteDbEnabled(bool value) {
    _remoteDbEnabled = value;
    _prefs.setBool(cap.keyRemoteDbEnabled, value);
    _notifyChange(SettingsChange.dbEnabled);
  }

  // --- API URL ---

  static String? get apiUrl => _prefs.getString(cap.keyApiUrl);

  static set apiUrl(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyApiUrl);
    } else {
      _prefs.setString(cap.keyApiUrl, value);
    }
    _notifyChange(SettingsChange.apiUrl);
  }

  // --- Anon Key ---

  static String? get anonKey => _prefs.getString(cap.keyAnonKey);

  static set anonKey(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyAnonKey);
    } else {
      _prefs.setString(cap.keyAnonKey, value);
    }
    _notifyChange(SettingsChange.anonKey);
  }

  // --- Service Role ---

  static String? get serviceRole => _prefs.getString(cap.keyServiceRole);

  static set serviceRole(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyServiceRole);
    } else {
      _prefs.setString(cap.keyServiceRole, value);
    }
    _notifyChange(SettingsChange.serviceRole);
  }

  // --- Account Email ---

  static String? get email => _prefs.getString(cap.keyEmail);

  static set email(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyEmail);
    } else {
      _prefs.setString(cap.keyEmail, value);
    }
    _notifyChange(SettingsChange.email);
  }

  // --- Account Password ---

  static String? get password => _prefs.getString(cap.keyPassword);

  static set password(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyPassword);
    } else {
      _prefs.setString(cap.keyPassword, value);
    }
    _notifyChange(SettingsChange.password);
  }

  // --- Report User ---

  static String? get userName => _prefs.getString(cap.keyUserName);

  static set userName(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyUserName);
    } else {
      _prefs.setString(cap.keyUserName, value);
    }
    _notifyChange(SettingsChange.userName);
  }

  static String? get userId => _prefs.getString(cap.keyUserId);

  static set userId(String? value) {
    if (value == null || value.isEmpty) {
      _prefs.remove(cap.keyUserId);
    } else {
      _prefs.setString(cap.keyUserId, value);
    }
    _notifyChange(SettingsChange.userId);
  }

  // --- Theme ---

  static bool get isDarkMode => _prefs.getBool(cap.keyThemeMode) ?? false;

  static set isDarkMode(bool value) {
    _prefs.setBool(cap.keyThemeMode, value);
  }

  // --- Google Drive confirmation ---

  /// Whether every Google Drive operation must be explicitly confirmed.
  /// Defaults to `true`; "remember permission" is opt-in.
  static bool get googleDriveAlwaysAsk => _prefs.getBool(cap.keyGoogleDriveAlwaysAsk) ?? true;

  static set googleDriveAlwaysAsk(bool value) {
    _prefs.setBool(cap.keyGoogleDriveAlwaysAsk, value);
  }

  static bool get automaticStampingEnabled => _prefs.getBool(cap.keyAutomaticStampingEnabled) ?? false;

  static set automaticStampingEnabled(bool value) {
    _prefs.setBool(cap.keyAutomaticStampingEnabled, value);
    _notifyChange(SettingsChange.automaticStampingEnabled);
  }

  static bool get geoLocationEnabled => _prefs.getBool(cap.keyGeoLocationEnabled) ?? true;

  static set geoLocationEnabled(bool value) {
    _prefs.setBool(cap.keyGeoLocationEnabled, value);
    _notifyChange(SettingsChange.geoLocationEnabled);
  }

  static int get geoLocationMinInterval => _prefs.getInt(cap.keyGeoLocationMinInterval) ?? 0;

  static int get geoLocationMaxInterval => _prefs.getInt(cap.keyGeoLocationMaxInterval) ?? 0;

  static const int defaultGeoLocationHighFrequencyRangeMeters = 1000;

  static int get geoLocationHighFrequencyRangeMeters =>
      _prefs.getInt(cap.keyGeoLocationHighFrequencyRangeMeters) ?? defaultGeoLocationHighFrequencyRangeMeters;

  static set geoLocationHighFrequencyRangeMeters(int value) {
    if (value <= 0) {
      throw ArgumentError.value(value, 'value', 'Must be greater than zero.');
    }
    _prefs.setInt(cap.keyGeoLocationHighFrequencyRangeMeters, value);
    _notifyChange(SettingsChange.geoLocationHighFrequencyRange);
  }

  static bool get geoLocationIntervalOverrideEnabled => geoLocationMinInterval > 0 && geoLocationMaxInterval > 0;

  static void setGeoLocationIntervals({required int minInterval, required int maxInterval}) {
    if (minInterval < 0) throw ArgumentError.value(minInterval, 'minInterval', 'Must be zero or greater.');
    if (maxInterval < 0) throw ArgumentError.value(maxInterval, 'maxInterval', 'Must be zero or greater.');
    _prefs.setInt(cap.keyGeoLocationMinInterval, minInterval);
    _prefs.setInt(cap.keyGeoLocationMaxInterval, maxInterval);
    _notifyChange(SettingsChange.geoLocationIntervals);
  }

  static bool get reverseAddressResolutionEnabled => _prefs.getBool(cap.keyReverseAddressResolutionEnabled) ?? false;

  static set reverseAddressResolutionEnabled(bool value) {
    _prefs.setBool(cap.keyReverseAddressResolutionEnabled, value);
    _notifyChange(SettingsChange.reverseAddressResolutionEnabled);
  }

  /// Whether recent Talker events are retained in the in-memory history.
  static bool get talkerMemoryLoggingEnabled => _talkerMemoryLoggingEnabled;

  static set talkerMemoryLoggingEnabled(bool value) {
    _talkerMemoryLoggingEnabled = value;
    _prefs.setBool(cap.keyTalkerMemoryLoggingEnabled, value);
    talker.configure(settings: talker.settings.copyWith(useHistory: value));
    if (!value) talker.history.clear();
  }

  /// Whether to export Talker history when the app is shutting down.
  static bool get talkerExportOnShutdownEnabled => _talkerExportOnShutdownEnabled;

  static set talkerExportOnShutdownEnabled(bool value) {
    _talkerExportOnShutdownEnabled = value;
    _prefs.setBool(cap.keyTalkerExportOnShutdownEnabled, value);
  }

  /// Private Nominatim base URL used for location search and reverse geocoding.
  static String? get nominatimBaseUrl {
    final value = _prefs.getString(cap.keyNominatimBaseUrl);
    return value == null || value.trim().isEmpty ? null : value.trim();
  }

  static set nominatimBaseUrl(String? value) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) {
      _prefs.remove(cap.keyNominatimBaseUrl);
    } else {
      _prefs.setString(cap.keyNominatimBaseUrl, normalized);
    }
    _notifyChange(SettingsChange.nominatimBaseUrl);
  }

  // --- Polling Interval Setter ---

  /// Sets the polling interval in seconds, clamping to
  /// `[minPollingInterval, maxPollingInterval]`. Does not emit a [SettingsChange].
  static Future<void> setPollingInterval(int seconds) async {
    _pollingInterval = seconds.clamp(minPollingInterval, maxPollingInterval);
    await _prefs.setInt(cap.keyPollingInterval, _pollingInterval);
  }

  // --- Connection Status ---

  /// Updates and broadcasts the current [SupabaseStatus].
  static void setStatus(SupabaseStatus status) {
    if (!_statusController.isClosed) _statusController.addIfOpen(status);
  }

  static DateTime? _serverTime;

  static DateTime? getReadCursor() => _serverTime;

  static void setReadCursor(DateTime serverTime) {
    _serverTime = serverTime;
  }

  // --- Helpers ---

  /// Returns `true` if both `apiUrl` and `anonKey` are configured.
  static bool get syncEnabled =>
      _prefs.getString(cap.keyApiUrl) != null &&
      _prefs.getString(cap.keyApiUrl)!.isNotEmpty &&
      _prefs.getString(cap.keyAnonKey) != null &&
      _prefs.getString(cap.keyAnonKey)!.isNotEmpty;

  /// Closes internal broadcast stream controllers on shutdown.
  static Future<void> dispose() async {
    await _changeController.close();
    await _statusController.close();
  }

  static void _notifyChange(SettingsChange change) {
    if (!_changeController.isClosed) _changeController.addIfOpen(change);
  }
}
