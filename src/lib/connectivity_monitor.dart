import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:network_info_plus/network_info_plus.dart';

import 'app_talker.dart';

/// Device network connectivity state.
///
/// - [offline]: No active network interface or Internet reachability failed.
/// - [online]: Internet reachability passed the stable-check threshold.
enum ConnectivityState { offline, online }

/// Monitors network interfaces and optionally verifies Internet reachability.
///
/// With [healthCheck] configured, this service probes immediately on startup
/// and on connectivity changes, then every [probeInterval]. It only reports a
/// changed Internet state after two consecutive probe results agree. Losing
/// all network interfaces reports offline immediately.
class ConnectivityMonitor {
  static const _stableProbeCount = 2;
  static const _defaultProbeInterval = Duration(seconds: 10);

  /// End-to-end reachability probe returning `true` when Internet is reachable.
  final Future<bool> Function()? healthCheck;
  final Stream<bool> networkAvailabilityChanges;
  final Future<bool> Function() checkNetworkAvailability;
  final Duration probeInterval;

  ConnectivityState _state = ConnectivityState.offline;

  StreamController<ConnectivityState>? _controller = StreamController<ConnectivityState>.broadcast();
  StreamSubscription<bool>? _sub;
  Timer? _probeTimer;
  bool _hasNetworkInterface = false;
  bool _probeInFlight = false;
  bool _probeRequested = false;
  bool _stopped = false;
  int _connectivityEventGeneration = 0;
  int _networkGeneration = 0;
  int _consecutiveSuccesses = 0;
  int _consecutiveFailures = 0;

  ConnectivityMonitor({
    this.healthCheck,
    required this.networkAvailabilityChanges,
    required this.checkNetworkAvailability,
    this.probeInterval = _defaultProbeInterval,
  });

  /// Broadcast stream of [ConnectivityState] transitions.
  Stream<ConnectivityState> get status {
    _controller ??= StreamController<ConnectivityState>.broadcast();
    return _controller!.stream;
  }

  /// Returns the most recently evaluated [ConnectivityState] synchronously.
  ConnectivityState get state => _state;

  /// Returns the current Wi-Fi SSID when available on supported platforms.
  static Future<String?> getWifiSsid() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.windows)) {
      return null;
    }

    try {
      var ssid = await NetworkInfo().getWifiName();
      if (ssid == null) return null;
      ssid = ssid.trim();
      if (ssid.startsWith('"') && ssid.endsWith('"')) {
        ssid = ssid.substring(1, ssid.length - 1);
      }
      return ssid.isEmpty ? null : ssid;
    } catch (error) {
      talker.warning('Could not read Wi-Fi SSID: $error');
      return null;
    }
  }

  /// Alias stream for connectivity state changes.
  Stream<ConnectivityState> get controller => _controller!.stream;

  /// Starts monitoring and checks the current connectivity state.
  void start() {
    _stopped = false;
    _controller ??= StreamController<ConnectivityState>.broadcast();
    _sub?.cancel();
    _probeTimer?.cancel();

    final initialCheckGeneration = ++_connectivityEventGeneration;
    _sub = networkAvailabilityChanges.listen(
      (hasNetwork) {
        _connectivityEventGeneration++;
        _onChanged(hasNetwork);
      },
      onError: (Object error) {
        talker.warning('Connectivity change stream failed: $error');
      },
    );

    if (healthCheck != null) {
      _probeTimer = Timer.periodic(probeInterval, (_) => _requestProbe());
    }
    unawaited(_loadInitialConnectivity(initialCheckGeneration));
  }

  Future<void> _loadInitialConnectivity(int generation) async {
    try {
      final hasNetwork = await checkNetworkAvailability();
      if (_stopped || generation != _connectivityEventGeneration) return;
      _onChanged(hasNetwork);
    } catch (error, stackTrace) {
      if (_stopped || generation != _connectivityEventGeneration) return;
      talker.warning(
        'Initial connectivity check failed; checking Internet reachability: '
        '$error',
        stackTrace,
      );
      _networkGeneration++;
      _hasNetworkInterface = true;
      _resetProbeCounts();
      _requestProbe();
    }
  }

  /// Applies the current network availability to the monitored state.
  void _onChanged(bool hasNetwork) {
    if (_stopped) return;

    _networkGeneration++;
    _hasNetworkInterface = hasNetwork;
    _resetProbeCounts();

    if (!_hasNetworkInterface) {
      _probeRequested = false;
      _setState(ConnectivityState.offline);
    } else if (healthCheck == null) {
      _setState(ConnectivityState.online);
    } else {
      _requestProbe();
    }
  }

  void _resetProbeCounts() {
    _consecutiveSuccesses = 0;
    _consecutiveFailures = 0;
  }

  void _requestProbe() {
    if (_stopped || !_hasNetworkInterface || healthCheck == null) return;
    if (_probeInFlight) {
      _probeRequested = true;
      return;
    }
    unawaited(_runProbes());
  }

  Future<void> _runProbes() async {
    _probeInFlight = true;
    try {
      do {
        _probeRequested = false;
        final generation = _networkGeneration;
        bool reachable;
        try {
          reachable = await healthCheck!();
        } catch (error, stackTrace) {
          talker.warning('Internet reachability probe failed: $error', stackTrace);
          reachable = false;
        }

        if (_stopped) return;
        if (generation != _networkGeneration || !_hasNetworkInterface) {
          if (_hasNetworkInterface) _probeRequested = true;
          continue;
        }

        if (reachable) {
          _consecutiveSuccesses++;
          _consecutiveFailures = 0;
          if (_consecutiveSuccesses >= _stableProbeCount) {
            _setState(ConnectivityState.online);
          }
        } else {
          _consecutiveFailures++;
          _consecutiveSuccesses = 0;
          if (_consecutiveFailures >= _stableProbeCount) {
            _setState(ConnectivityState.offline);
          }
        }
      } while (_probeRequested && _hasNetworkInterface && !_stopped);
    } finally {
      _probeInFlight = false;
      if (_probeRequested && _hasNetworkInterface && !_stopped) {
        _requestProbe();
      }
    }
  }

  void _setState(ConnectivityState state) {
    if (_state == state) return;
    _state = state;
    final c = _controller;
    if (c != null && !c.isClosed) {
      c.add(state);
    }
  }

  /// Cancels platform subscriptions and closes the broadcast stream.
  void stop() {
    _stopped = true;
    _networkGeneration++;
    _hasNetworkInterface = false;
    _probeTimer?.cancel();
    _probeTimer = null;
    _sub?.cancel();
    _sub = null;
    _controller?.close();
    _controller = null;
  }
}
