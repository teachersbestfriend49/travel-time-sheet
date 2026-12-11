import 'dart:async';

import 'geo/i_geo.dart';
import 'inc/i_time_app.dart';
import 'app_talker.dart';

/// handles the location state
/// handled in geo_fence
class AppLocation {
  final ITimeApp iApp;
  final String path;
  final int logCount;

  late final StreamSubscription<({GeoPosition position, GeoPositionEventSource source})>? _geoPositionSubscription;

  GeoPosition? lastPosition;
  AppLocation({required this.iApp, required this.path, required this.logCount}) {
    _geoPositionSubscription = iApp.positionStream.listen(_onPositionChange);
  }

  void dispose() {
    unawaited(_geoPositionSubscription?.cancel());
  }

  void _onPositionChange(({GeoPosition position, GeoPositionEventSource source}) event) {
    lastPosition = event.position;
    talker.verbose(
      'Location changed: ${event.position}'
      ' from source: ${event.source}',
    );
  }
}
