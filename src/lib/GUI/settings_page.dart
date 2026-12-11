import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../app_settings.dart';
import '../inc/i_time_app.dart';
import '../geo/nominatim_geocoder.dart';
import 'notes_page.dart';

/// Settings view for configuring Supabase connection and account credentials
/// persisted via shared_preferences ([AppSettings]).
class SettingsPage extends StatefulWidget {
  final ITimeApp iApp;

  const SettingsPage({super.key, required this.iApp});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late TextEditingController _urlController;
  late TextEditingController _keyController;
  late TextEditingController _serviceRoleController;
  late TextEditingController _emailController;
  late TextEditingController _passwordController;
  late TextEditingController _userNameController;
  late TextEditingController _userIdController;
  late TextEditingController _nominatimUrlController;
  late TextEditingController _geoLocationHighFrequencyRangeController;
  late TextEditingController _geoLocationMinIntervalController;
  late TextEditingController _geoLocationMaxIntervalController;
  bool _loading = false;

  ITimeApp get _iApp => widget.iApp;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: AppSettings.apiUrl ?? '');
    _keyController = TextEditingController(text: AppSettings.anonKey ?? '');
    _serviceRoleController = TextEditingController(text: AppSettings.serviceRole ?? '');
    _emailController = TextEditingController(text: AppSettings.email ?? '');
    _passwordController = TextEditingController(text: AppSettings.password ?? '');
    _userNameController = TextEditingController(text: AppSettings.userName ?? '');
    _userIdController = TextEditingController(text: AppSettings.userId ?? '');
    _nominatimUrlController = TextEditingController(text: AppSettings.nominatimBaseUrl ?? '');
    _geoLocationHighFrequencyRangeController = TextEditingController(
      text: AppSettings.geoLocationHighFrequencyRangeMeters.toString(),
    );
    _geoLocationMinIntervalController = TextEditingController(text: AppSettings.geoLocationMinInterval.toString());
    _geoLocationMaxIntervalController = TextEditingController(text: AppSettings.geoLocationMaxInterval.toString());
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    _serviceRoleController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _userNameController.dispose();
    _userIdController.dispose();
    _nominatimUrlController.dispose();
    _geoLocationHighFrequencyRangeController.dispose();
    _geoLocationMinIntervalController.dispose();
    _geoLocationMaxIntervalController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final highFrequencyRange = int.tryParse(_geoLocationHighFrequencyRangeController.text.trim());
    final minInterval = int.tryParse(_geoLocationMinIntervalController.text.trim());
    final maxInterval = int.tryParse(_geoLocationMaxIntervalController.text.trim());
    if (highFrequencyRange == null || highFrequencyRange <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.geoLocationRangeValidation)));
      return;
    }
    if (minInterval == null || minInterval < 0 || maxInterval == null || maxInterval < 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Geo Location intervals must be non-negative whole numbers.')));
      return;
    }

    setState(() => _loading = true);
    try {
      final nominatimUrl = _nominatimUrlController.text.trim();
      if (nominatimUrl.isNotEmpty) {
        NominatimGeocoder.parseBaseUri(nominatimUrl);
      }
      AppSettings.apiUrl = _urlController.text;
      AppSettings.anonKey = _keyController.text;
      AppSettings.serviceRole = _serviceRoleController.text;
      AppSettings.email = _emailController.text;
      AppSettings.password = _passwordController.text;
      AppSettings.userName = _userNameController.text;
      AppSettings.userId = _userIdController.text;
      AppSettings.nominatimBaseUrl = nominatimUrl;
      AppSettings.geoLocationHighFrequencyRangeMeters = highFrequencyRange;
      AppSettings.setGeoLocationIntervals(minInterval: minInterval, maxInterval: maxInterval);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.settingsSaved)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.saveError('$e'))));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _clear() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      AppSettings.apiUrl = '';
      AppSettings.anonKey = '';
      AppSettings.serviceRole = '';
      AppSettings.email = '';
      AppSettings.password = '';
      AppSettings.userName = '';
      AppSettings.userId = '';
      AppSettings.nominatimBaseUrl = '';
      AppSettings.reverseAddressResolutionEnabled = false;
      _urlController.text = '';
      _keyController.text = '';
      _serviceRoleController.text = '';
      _emailController.text = '';
      _passwordController.text = '';
      _userNameController.text = '';
      _userIdController.text = '';
      _nominatimUrlController.text = '';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.settingsCleared)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.genericError('$e'))));
      }
    }
  }

  /// Navigates to the notes management page.
  Future<void> _openNotes() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NotesPage(iApp: _iApp)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(24.0),
        children: [
          Text(l10n.supabaseConnectionHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          SwitchListTile(
            title: Text(l10n.enableSupabaseTitle),
            subtitle: Text(l10n.enableSupabaseSubtitle),
            value: AppSettings.remoteDbEnabled,
            onChanged: (value) {
              AppSettings.remoteDbEnabled = value;
              setState(() {});
            },
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Always ask for confirmation before accessing Google Drive'),
            subtitle: const Text('When off, use remembered Google account permission automatically.'),
            value: AppSettings.googleDriveAlwaysAsk,
            onChanged: (value) {
              AppSettings.googleDriveAlwaysAsk = value;
              setState(() {});
            },
          ),
          SwitchListTile(
            title: const Text('Enable automatic geolocation stamping'),
            subtitle: const Text('Track your location and stamp entries when entering or leaving saved locations.'),
            value: AppSettings.automaticStampingEnabled,
            onChanged: (value) {
              AppSettings.automaticStampingEnabled = value;
              setState(() {});
            },
          ),
          const Divider(),
          const Text('Geo Location', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enable Geo Location'),
            subtitle: const Text('Master switch for location features; automatic stamping also needs its own switch.'),
            value: AppSettings.geoLocationEnabled,
            onChanged: (value) {
              AppSettings.geoLocationEnabled = value;
              setState(() {});
            },
          ),
          TextField(
            controller: _geoLocationHighFrequencyRangeController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.geoLocationHighFrequencyRangeLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Text(l10n.geoLocationHighFrequencyRangeHelper, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 12),
          TextField(
            controller: _geoLocationMinIntervalController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Minimum distance between events (meters)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _geoLocationMaxIntervalController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Maximum time between events (seconds)',
              border: OutlineInputBorder(),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Set either interval to 0 to disable both interval overrides. Values apply when Save is pressed.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          const Divider(),
          Text('Talker logging', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep recent logs in memory'),
            subtitle: const Text('Retain up to 1,000 Talker events so they can be inspected or exported.'),
            value: AppSettings.talkerMemoryLoggingEnabled,
            onChanged: (value) {
              AppSettings.talkerMemoryLoggingEnabled = value;
              setState(() {});
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Export logs on application shutdown'),
            subtitle: const Text('Save a ZIP copy of recent Talker logs to Downloads when the app closes.'),
            value: AppSettings.talkerExportOnShutdownEnabled,
            onChanged: (value) {
              AppSettings.talkerExportOnShutdownEnabled = value;
              setState(() {});
            },
          ),
          const Text(
            'Unhandled exceptions always trigger a log export, regardless of these settings.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const Divider(),
          Text(l10n.locationGeocodingHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.reverseAddressResolutionTitle),
            subtitle: Text(l10n.reverseAddressResolutionSubtitle),
            value: AppSettings.reverseAddressResolutionEnabled,
            onChanged: (value) {
              AppSettings.reverseAddressResolutionEnabled = value;
              setState(() {});
            },
          ),
          TextField(
            controller: _nominatimUrlController,
            decoration: InputDecoration(labelText: l10n.nominatimBaseUrlLabel, border: const OutlineInputBorder()),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 8),
          Text(l10n.nominatimBaseUrlHelper, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 24),
          TextField(
            controller: _urlController,
            decoration: InputDecoration(labelText: l10n.supabaseUrlLabel, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _keyController,
            decoration: InputDecoration(labelText: l10n.anonKeyLabel, border: const OutlineInputBorder()),
            obscureText: true,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _serviceRoleController,
            decoration: InputDecoration(labelText: l10n.serviceRoleLabel, border: const OutlineInputBorder()),
            obscureText: true,
          ),
          const SizedBox(height: 8),
          Text(l10n.serviceRoleHelper, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 24),
          Text(l10n.accountInfoHeader, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          TextField(
            controller: _emailController,
            decoration: InputDecoration(labelText: l10n.emailLabel, border: const OutlineInputBorder()),
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _passwordController,
            decoration: InputDecoration(labelText: l10n.passwordLabel, border: const OutlineInputBorder()),
            obscureText: true,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _userNameController,
            decoration: InputDecoration(labelText: l10n.userNameLabel, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _userIdController,
            decoration: InputDecoration(labelText: l10n.userIdLabel, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Text(l10n.authHelper, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 24),
          ElevatedButton.icon(onPressed: _openNotes, icon: const Icon(Icons.flag), label: Text(l10n.manageNotesButton)),
          const SizedBox(height: 24),
          Row(
            children: [
              ElevatedButton(
                onPressed: _loading ? null : _save,
                child: _loading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(l10n.saveButton),
              ),
              const SizedBox(width: 12),
              OutlinedButton(onPressed: _clear, child: Text(l10n.deleteButton)),
            ],
          ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}
