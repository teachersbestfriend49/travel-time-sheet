import 'i_geo.dart';
import '../inc/i_time_app.dart' show ITimeApp;
import 'geo_location.dart';

export 'i_geo.dart';

IGeoLocation createGeoLocation(ITimeApp app) => GeoLocation(app);
