import 't_geo.dart';

export 't_geo.dart';


/// Geolocation operations exposed to application code.
abstract interface class IGeoLocation {
  Stream<({GeoPosition position, GeoPositionEventSource source})> get positionStream;
  Future<void> start();
  Future<void> stop();
  Future<void> dispose();

  /// Gets the current device position using the service's unified settings.
  ///
  /// When [source] is provided, emits the returned position with that source
  /// on [positionStream]. This lets stream listeners react without awaiting
  /// this method's returned future.
  Future<GeoPosition> getCurrentPosition({GeoPositionEventSource? source});

  Future<bool> isLocationServiceEnabled();

  bool get highFrequencyMode;
  set highFrequencyMode(bool nextHighFrequency);

  /// Calculates the distance in meters between two geographic coordinates.
  double distanceBetween(double startLatitude, double startLongitude, double endLatitude, double endLongitude);
}
