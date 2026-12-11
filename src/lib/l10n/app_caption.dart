const timeAppVersion = '0.1';
const webDeviceName = 'Web';
const windowsDeviceName = 'Windows PC';
const unknownDeviceName = 'Unknown Device';
const localDatabaseNotInitializedMessage = 'TimekeeperDb has not been initialized.';
const databaseStartupTitle = 'Database startup';
const databaseRecoveryAbortedMessage = 'Local database recovery was aborted.';
const databaseCouldNotOpenMessage = 'Local database could not be opened.';
const applicationStartupTitle = 'Application startup';
const homePageRemoteStateListenerLabel = 'Home page remote state listener';
const homePageRemoteStateStreamLabel = 'Home page remote state stream';
const homePageLocalDatabaseListenerLabel = 'Home page local database listener';
const homePageLocalDatabaseStreamLabel = 'Home page local database stream';
const invalidHomePageMessage = 'A home page is required.';
const errorDialogFailureMessage = 'Could not show error dialog';
const subscriptionCancellationFailureMessage = 'Failed to cancel subscription';
const addStampErrorTitle = 'addStamp()';
const getEntriesErrorTitle = 'localDb.dbGetEntries():';
const getNotesErrorTitle = 'localDb.getNotes():';
const addNoteErrorTitle = 'localDb.addNote():';
const addEntryErrorTitle = 'localDb.add():';
const sendEntryErrorTitle = 'remoteDb.send():';
const recvEntryErrorTitle = 'remoteDb.recv():';
const getStampStatusErrorTitle = 'localDb.getStampStatus():';
const addLocationErrorTitle = 'localDb.addLocation():';
const updateTimeEntryErrorTitle = 'localDb.updateTimeEntry():';
const initAppErrorTitle = 'initApp():';
const getStampStateErrorTitle = 'getStampState()';
const getDeviceNameErrorTitle = 'getDeviceName()';
const fetchNtpTimeErrorTitle = 'fetchNtpTime()';
const exportPdfErrorTitle = 'exportPdf()';
const backupLocalDatabaseErrorTitle = 'backupLocalDatabase()';

abstract final class DatabaseStartupMessages {
  static const migrationFailed = 'Database migration failed';
  static const schemaMismatch = 'The local database schema does not match the application.';
  static const schemaCreationFailed = 'The local database schema could not be created.';
}

// Preference storage keys. (used in settings)
const keyApiUrl = 'api_url';
const keyAnonKey = 'anon_key';
const keyServiceRole = 'service_role';
const keyEmail = 'email';
const keyPassword = 'password';
const keyUserName = 'user_name';
const keyUserId = 'user_id';
const keyDeviceName = 'device_name';
const keyRemoteDbEnabled = 'remote_db_enabled';
const keyThemeMode = 'theme_mode';
const keyPollingInterval = 'pollingIntervalSeconds';
const keyGoogleDriveAlwaysAsk = 'google_drive_always_ask';
const keyAutomaticStampingEnabled = 'automatic_stamping_enabled';
const keyGeoLocationEnabled = 'geo_location_enabled';
const keyGeoLocationMinInterval = 'geo_location_min_interval_meters';
const keyGeoLocationMaxInterval = 'geo_location_max_interval_seconds';
const keyGeoLocationHighFrequencyRangeMeters = 'geo_location_high_frequency_range_meters';
const keyNominatimBaseUrl = 'nominatim_base_url';
const keyReverseAddressResolutionEnabled = 'reverse_address_resolution_enabled';
const keyTalkerMemoryLoggingEnabled = 'talker_memory_logging_enabled';
const keyTalkerExportOnShutdownEnabled = 'talker_export_on_shutdown_enabled';

const defaultDatabaseFileName = 'timekeeper.db';
const backupFilePrefix = 'timekeeper_backup_';
const receivedIdMismatchMessage = 'Received id does not match the requested id.';
const String repositoryUrl = 'https://github.com/teachersbestfriend49/travel-time-sheet';
