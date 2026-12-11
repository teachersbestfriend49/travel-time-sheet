import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_settings.dart';

/// Performs initial singleton setup of the Supabase SDK at startup.
Future<void> initSupabase({required String url, required String anonKey}) async {
  await Supabase.initialize(url: url, publishableKey: anonKey); // anonKey is deprected
  AppSettings.setStatus(SupabaseStatus.connected);
}

/// Re-initializes the Supabase client after endpoint URL or key changes.
///
/// `Supabase.initialize` automatically disposes any prior client instance.
Future<void> reinitializeSupabase() async {
  final url = AppSettings.apiUrl;
  final anonKey = AppSettings.anonKey;

  if (url == null || url.isEmpty || anonKey == null || anonKey.isEmpty) {
    AppSettings.setStatus(SupabaseStatus.disconnected);
    return;
  }

  await Supabase.initialize(url: url, publishableKey: anonKey); // anonKey is deprected
  AppSettings.setStatus(SupabaseStatus.connected);
}
