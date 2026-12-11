import 'inc/i_database_wrapper.dart';

/// Fallback entry point for unsupported platforms.
Future<void> entry() {
  throw UnsupportedError('Application entry point could not be loaded: unsupported platform.');
}

/// Fallback database factory for unsupported platforms.
Future<IDatabaseWrapperSqlite> newLocalDatabase(String path) async {
  throw UnsupportedError('No local database implementation available for this platform.');
}
