import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../app_talker.dart';
import '../db_entries/location_entry.dart';
import '../geo/geo_background_service.dart';
import '../inc/i_time_app.dart';
import 'location_map_screen.dart';
import '../geo/stamp_location_json.dart';
import '../geo/i_geo.dart';
import '../util.dart';

enum _LocationDetailsAction { close, editName, editRadii, changeLocation, viewMap, delete }

class StampLocationSetupScreen extends StatefulWidget {
  final ITimeApp iApp;

  const StampLocationSetupScreen({super.key, required this.iApp});

  @override
  State<StampLocationSetupScreen> createState() => _StampLocationSetupScreenState();
}

class _StampLocationSetupScreenState extends State<StampLocationSetupScreen> {
  final _nameController = TextEditingController();
  final _ssidController = TextEditingController();
  String _type = 'HOME';
  bool _requireWifi = false;
  double _latitude = 0;
  double _longitude = 0;
  double _enterRadius = 60;
  double _exitRadius = 180;
  double? _accuracy;
  List<LocationEntry> _locations = <LocationEntry>[];
  bool _capturing = false;
  bool _processingLocationFile = false;
  StreamSubscription<void>? _locationChangesSubscription;
  StreamSubscription<({GeoPosition position, GeoPositionEventSource source})>? _geoPositionSubscription;
  String _periodicTimerEvent = 'No event received.';
  String _geolocatorStreamEvent = 'No event received.';
  String _buttonEvent = 'No signal received.';

  ITimeApp get _iApp => widget.iApp;

  @override
  void initState() {
    super.initState();
    _loadLocations();
    _locationChangesSubscription = _iApp.sigLocalDbChanges.listen((_) {
      unawaited(_loadLocations());
    });
    final previousGpsSignal = GeoBackgroundService().lastPositionEvent;
    if (previousGpsSignal != null) _recordGpsSignal(previousGpsSignal);
    _geoPositionSubscription = _iApp.positionStream.listen(_onPositionChange);
  }

  Future<void> _loadLocations() async {
    final locations = await _iApp.dbGetEntries<LocationEntry>();
    if (!mounted) return;
    setState(() {
      _locations = locations;
    });
  }

  void _recordGpsSignal(({GeoPosition position, GeoPositionEventSource source}) event) {
    final position = event.position;
    final details =
        '${position.latitude.toStringAsFixed(6)}, ${position.longitude.toStringAsFixed(6)} '
        '(accuracy ${position.accuracy.toStringAsFixed(1)} m) · ${position.timestamp.toLocal()}';
    switch (event.source) {
      case GeoPositionEventSource.periodicTimer:
        _periodicTimerEvent = details;
        break;
      case GeoPositionEventSource.geolocatorStream:
        _geolocatorStreamEvent = details;
        break;
      case GeoPositionEventSource.button:
        _buttonEvent = details;
        break;
      case GeoPositionEventSource.geoFence:
        break;
    }
  }

  void _onPositionChange(({GeoPosition position, GeoPositionEventSource source}) event) {
    if (!mounted) return;
    setState(() {
      _recordGpsSignal(event);
      if (event.source == GeoPositionEventSource.button) {
        _latitude = event.position.latitude;
        _longitude = event.position.longitude;
        _accuracy = event.position.accuracy;
      }
    });
  }

  Future<void> _captureCurrentLocation() async {
    setState(() => _capturing = true);
    try {
      if (kIsWeb) {
        throw UnsupportedError('GPS capture is available on Android, iOS, and Windows in this setup.');
      }

      final serviceEnabled = await _iApp.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw StateError('Location services are disabled.');
      }

      unawaited(_requestCurrentLocation());
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Capture failed: $error')));
        setState(() => _capturing = false);
      }
    }
  }

  Future<void> _requestCurrentLocation() async {
    try {
      await _iApp.getCurrentPosition(source: GeoPositionEventSource.button);
      final ssid = await _iApp.getWifiSsid();
      if (!mounted || ssid == null || ssid.isEmpty) return;
      setState(() => _ssidController.text = ssid);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Capture failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _ensureExitBuffer(double enterValue) {
    final enter = enterValue;
    if (_exitRadius < enter + 50) {
      _exitRadius = (enter + 50).clamp(100, 500).toDouble();
    }
  }

  Future<void> _saveLocation() async {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a location name.')));
      return;
    }
    if (_latitude == 0 && _longitude == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Capture your location or select it on the map first.')));
      return;
    }
    if (_exitRadius < _enterRadius + 50) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Exit radius must be at least enter radius + 50m.')));
      return;
    }

    var ssid = _ssidController.text.trim();
    if (ssid.startsWith('"') && ssid.endsWith('"')) {
      ssid = ssid.substring(1, ssid.length - 1);
    }
    final location = LocationEntry(
      name: _nameController.text.trim(),
      type: _type,
      latitude: _latitude,
      longitude: _longitude,
      enterRadiusMeters: _enterRadius,
      exitRadiusMeters: _exitRadius,
      wifiSsid: ssid.isEmpty ? null : ssid,
      requireWifiVerification: _requireWifi,
    );
    await _iApp.dbAdd<LocationEntry>(location);
    await _loadLocations();
    final geofencesResynced = await _resyncGeofences(newlyRegisteredLocation: location);

    _nameController.clear();
    _ssidController.clear();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          geofencesResynced ? 'Location saved.' : 'Location saved, but active geofences could not be refreshed.',
        ),
      ),
    );
  }

  Future<void> _selectLocationOnMap() async {
    final initialPoint = _latitude == 0 && _longitude == 0
        ? const LatLng(52.2799, 8.0472)
        : LatLng(_latitude, _longitude);
    final selectedPoint = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute<LatLng>(
        builder: (_) => LocationMapScreen(
          iApp: _iApp,
          locationName: 'New location',
          initialPoint: initialPoint,
          allowSelection: true,
        ),
      ),
    );
    if (!mounted || selectedPoint == null) return;
    setState(() {
      _latitude = selectedPoint.latitude;
      _longitude = selectedPoint.longitude;
      _accuracy = null;
    });
  }

  Future<void> _deleteLocation(LocationEntry location) async {
    if (location.id.isEmpty) return;
    await _iApp.dbUpdate<LocationEntry>(id: location.id, deleted: true);
    await _loadLocations();
    final geofencesResynced = await _resyncGeofences();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          geofencesResynced
              ? 'Deleted location "${location.name}".'
              : 'Deleted location "${location.name}", but active geofences could not be refreshed.',
        ),
      ),
    );
  }

  Future<void> _editLocationName(LocationEntry location) async {
    final controller = TextEditingController(text: location.name);
    String? updatedName;
    try {
      updatedName = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Change location name'),
          content: TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Location name'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }

    final normalizedName = updatedName?.trim();
    if (!mounted || normalizedName == null) return;
    if (normalizedName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Location name cannot be empty.')));
      return;
    }
    if (_locations.any(
      (saved) => saved.id != location.id && saved.name.toLowerCase() == normalizedName.toLowerCase(),
    )) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('A location with that name already exists.')));
      return;
    }
    if (normalizedName == location.name) return;

    await _iApp.dbUpdate<LocationEntry>(id: location.id, name: normalizedName);
    await _loadLocations();
    await _resyncGeofences();
  }

  Future<void> _editLocationRadii(LocationEntry location) async {
    final enterController = TextEditingController(text: location.enterRadiusMeters.toString());
    final exitController = TextEditingController(text: location.exitRadiusMeters.toString());
    try {
      final radii = await showDialog<(double, double)>(
        context: context,
        builder: (dialogContext) {
          String? validationError;
          return StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
              title: const Text('Change geofence radii'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: enterController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Enter radius (m)'),
                  ),
                  TextField(
                    controller: exitController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Exit radius (m)'),
                  ),
                  if (validationError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(validationError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
                TextButton(
                  onPressed: () {
                    final enter = double.tryParse(enterController.text.trim());
                    final exit = double.tryParse(exitController.text.trim());
                    if (enter == null ||
                        exit == null ||
                        !enter.isFinite ||
                        !exit.isFinite ||
                        enter <= 0 ||
                        exit < enter + 50) {
                      setDialogState(() {
                        validationError = 'Enter positive radii; exit radius must be at least enter radius + 50 m.';
                      });
                      return;
                    }
                    Navigator.of(dialogContext).pop((enter, exit));
                  },
                  child: const Text('Save'),
                ),
              ],
            ),
          );
        },
      );
      if (!mounted || radii == null) return;
      if (radii.$1 == location.enterRadiusMeters && radii.$2 == location.exitRadiusMeters) {
        return;
      }

      await _iApp.dbUpdate<LocationEntry>(id: location.id, enterRadiusMeters: radii.$1, exitRadiusMeters: radii.$2);
      await _loadLocations();
      final geofencesResynced = await _resyncGeofences();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            geofencesResynced
                ? 'Geofence radii updated.'
                : 'Radii updated, but active geofences could not be refreshed.',
          ),
        ),
      );
    } finally {
      enterController.dispose();
      exitController.dispose();
    }
  }

  Future<void> _changeLocationPosition(LocationEntry location) async {
    final selectedPoint = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute<LatLng>(
        builder: (_) => LocationMapScreen(
          iApp: _iApp,
          locationName: location.name,
          locationUid: location.id,
          initialPoint: LatLng(location.latitude, location.longitude),
          allowSelection: true,
        ),
      ),
    );
    if (!mounted || selectedPoint == null) return;
    if (selectedPoint.latitude == location.latitude && selectedPoint.longitude == location.longitude) {
      return;
    }

    await _iApp.dbUpdate<LocationEntry>(
      id: location.id,
      latitude: selectedPoint.latitude,
      longitude: selectedPoint.longitude,
      clearAddress: true,
    );
    await _loadLocations();
    final geofencesResynced = await _resyncGeofences();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          geofencesResynced
              ? 'Location coordinates updated.'
              : 'Coordinates updated, but active geofences could not be refreshed.',
        ),
      ),
    );
  }

  Future<void> _showLocationDetails(LocationEntry location) async {
    final action = await showDialog<_LocationDetailsAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(location.name),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _locationDetail('Type', location.type),
              _locationDetail('Coordinates', '${location.latitude}, ${location.longitude}'),
              if (location.address != null) ...[
                _locationDetail('Address', location.address!),
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 12, color: Colors.grey)),
                ),
              ],
              _locationDetail('Enter radius', '${location.enterRadiusMeters.round()} m'),
              _locationDetail('Exit radius', '${location.exitRadiusMeters.round()} m'),
              _locationDetail('Wi-Fi SSID', location.wifiSsid ?? 'Not set'),
              _locationDetail('Require Wi-Fi verification', location.requireWifiVerification ? 'Yes' : 'No'),
              _locationDetail('ID', location.id),
              TextButton.icon(
                onPressed: () => Navigator.of(dialogContext).pop(_LocationDetailsAction.editName),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Change name'),
              ),
              TextButton.icon(
                onPressed: () => Navigator.of(dialogContext).pop(_LocationDetailsAction.editRadii),
                icon: const Icon(Icons.radar),
                label: const Text('Change enter/exit radii'),
              ),
              TextButton.icon(
                onPressed: () => Navigator.of(dialogContext).pop(_LocationDetailsAction.changeLocation),
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('Change location'),
              ),
              TextButton.icon(
                onPressed: () => Navigator.of(dialogContext).pop(_LocationDetailsAction.viewMap),
                icon: const Icon(Icons.map_outlined),
                label: const Text('View map'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(_LocationDetailsAction.close),
            child: const Text('Close'),
          ),
          TextButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(_LocationDetailsAction.delete),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == _LocationDetailsAction.editName) {
      await _editLocationName(location);
      return;
    }
    if (action == _LocationDetailsAction.editRadii) {
      await _editLocationRadii(location);
      return;
    }
    if (action == _LocationDetailsAction.changeLocation) {
      await _changeLocationPosition(location);
      return;
    }
    if (action == _LocationDetailsAction.viewMap) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => LocationMapScreen(
            iApp: _iApp,
            locationName: location.name,
            locationUid: location.id,
            initialPoint: LatLng(location.latitude, location.longitude),
          ),
        ),
      );
      return;
    }
    if (action != _LocationDetailsAction.delete) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete location?'),
        content: Text('Delete "${location.name}"? This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed == true && mounted) await _deleteLocation(location);
  }

  Widget _locationDetail(String label, String value) {
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('$label: $value'));
  }

  Future<bool> _resyncGeofences({LocationEntry? newlyRegisteredLocation}) async {
    try {
      await _iApp.resyncAutoStampLocations(newlyRegisteredLocation: newlyRegisteredLocation);
      return true;
    } catch (error, stackTrace) {
      talker.error('Could not reload automatic stamp locations: $error', stackTrace);
      return false;
    }
  }

  Future<void> _exportLocations() async {
    setState(() => _processingLocationFile = true);
    try {
      final json = StampLocationJson.encode(_locations);
      final uri = await FilePicker.saveFile(
        fileName: 'timekeeper_stamp_locations.json',
        bytes: Uint8List.fromList(utf8.encode(json)),
        mimeType: 'application/json',
        dialogTitle: 'Export stamp locations',
      );
      if (uri == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Locations exported to $uri')));
    } catch (error, stackTrace) {
      talker.error('Stamp location export failed: $error', stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Location export failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _processingLocationFile = false);
    }
  }

  Future<void> _importLocations() async {
    setState(() => _processingLocationFile = true);
    try {
      final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['json']);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final imported = StampLocationJson.decode(utf8.decode(bytes));
      final existingNames = _locations.map((location) => location.name.toLowerCase()).toSet();
      var addedCount = 0;
      for (final location in imported) {
        if (!existingNames.add(location.name.toLowerCase())) continue;
        await _iApp.dbAdd<LocationEntry>(location);
        addedCount++;
      }
      await _loadLocations();
      final geofencesResynced = await _resyncGeofences();
      if (!mounted) return;
      final skippedCount = imported.length - addedCount;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported $addedCount; skipped $skippedCount duplicate(s).'
            '${geofencesResynced ? '' : ' Active geofences could not be refreshed.'}',
          ),
        ),
      );
    } catch (error, stackTrace) {
      talker.error('Stamp location import failed: $error', stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Location import failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _processingLocationFile = false);
    }
  }

  List<Widget> _buildSavedLocations() => [
    const Text('Saved Locations', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _processingLocationFile ? null : _exportLocations,
          icon: const Icon(Icons.download),
          label: const Text('Export JSON'),
        ),
        OutlinedButton.icon(
          onPressed: _processingLocationFile ? null : _importLocations,
          icon: const Icon(Icons.upload_file),
          label: const Text('Import JSON'),
        ),
      ],
    ),
    if (_locations.isEmpty)
      const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No saved locations.')),
    for (final location in _locations)
      Card(
        child: ListTile(
          leading: const Icon(Icons.location_on),
          title: Text(location.name),
          subtitle: Text(
            '${location.type} - '
            '${location.enterRadiusMeters.round()}m / '
            '${location.exitRadiusMeters.round()}m',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _showLocationDetails(location),
        ),
      ),
    const SizedBox(height: 16),
  ];

  @override
  void dispose() {
    unawaited(_locationChangesSubscription?.cancel());
    unawaited(_geoPositionSubscription?.cancel());
    _nameController.dispose();
    _ssidController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accuracy = _accuracy;
    return Scaffold(
      appBar: AppBar(title: const Text('Automatic Stamp Locations')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ElevatedButton.icon(
            onPressed: _capturing ? null : _captureCurrentLocation,
            icon: const Icon(Icons.my_location),
            label: Text(_capturing ? 'Capturing...' : 'Capture Current Location'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _selectLocationOnMap,
            icon: const Icon(Icons.map_outlined),
            label: const Text('Select on map'),
          ),
          const SizedBox(height: 12),
          Text(
            _latitude == 0 && _longitude == 0
                ? 'Location not captured'
                : 'Latitude: ${_latitude.toStringAsFixed(6)}\n'
                      'Longitude: ${_longitude.toStringAsFixed(6)}',
          ),
          if (accuracy != null)
            Text(
              'GPS accuracy: ${accuracy.toStringAsFixed(1)} m',
              style: TextStyle(color: accuracy > 25 ? Colors.orange : Colors.green),
            ),
          if (accuracy != null && accuracy > 25)
            const Text('Warning: GPS accuracy is worse than 25 m.', style: TextStyle(color: Colors.orange)),
          const SizedBox(height: 12),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(labelText: 'Location name', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: 'Location type', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'HOME', child: Text('Home')),
              DropdownMenuItem(value: 'STATION', child: Text('Station')),
              DropdownMenuItem(value: 'WORK', child: Text('Work')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _type = value);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ssidController,
            decoration: const InputDecoration(labelText: 'Wi-Fi SSID', border: OutlineInputBorder()),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Require Wi-Fi verification'),
            value: _requireWifi,
            onChanged: (value) => setState(() => _requireWifi = value),
          ),
          Text('Enter radius: ${_enterRadius.round()} m'),
          Slider(
            value: _enterRadius,
            min: 30,
            max: 150,
            divisions: 24,
            onChanged: (value) {
              setState(() {
                _enterRadius = value;
                _ensureExitBuffer(value);
              });
            },
          ),
          Text('Exit radius: ${_exitRadius.round()} m'),
          Slider(
            value: _exitRadius,
            min: 100,
            max: 500,
            divisions: 80,
            onChanged: (value) {
              setState(() {
                _exitRadius = value < _enterRadius + 50 ? (_enterRadius + 50).clamp(100, 500).toDouble() : value;
              });
            },
          ),
          ElevatedButton(onPressed: _saveLocation, child: const Text('Save Location')),
          const SizedBox(height: 16),
          ..._buildSavedLocations(),
          _buildGeoLocationEvents(),
          const SizedBox(height: 80),
        ],
      ),
    );
  }

  Widget _buildGeoLocationEvents() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('GPS and geofence debug', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('periodicTimer: $_periodicTimerEvent'),
            const SizedBox(height: 4),
            Text('geolocatorStream: $_geolocatorStreamEvent'),
            const SizedBox(height: 4),
            Text('button: $_buttonEvent'),
            const SizedBox(height: 16),
            Text(_iApp.getCurrenLocationDebugMessage()),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
