import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../inc/i_time_app.dart';
import '../util.dart';

class LocationPickerScreen extends StatefulWidget {
  final ITimeApp iApp;

  const LocationPickerScreen({super.key, required this.iApp});

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _addressController = TextEditingController();

  // Default fallback location (e.g., Osnabrück)
  LatLng _selectedPoint = const LatLng(52.2799, 8.0472);
  bool _isLoading = false;

  // 1. DETECT GPS POSITION
  Future<void> _detectCurrentLocation() async {
    setState(() => _isLoading = true);
    try {
      final serviceEnabled = await widget.iApp.isLocationServiceEnabled();
      if (!serviceEnabled) throw Exception('Location services are disabled.');

      final pos = await widget.iApp.getCurrentPosition();
      _updateLocation(LatLng(pos.latitude, pos.longitude));
    } catch (e) {
      Util.showError('_detectCurrentLocation', e.toString());
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // 2. SEARCH ADDRESS VIA OPENSTREETMAP (NOMINATIM)
  Future<void> _searchAddress() async {
    final query = _addressController.text.trim();
    if (query.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {'q': query, 'format': 'json', 'limit': '1'});

      // Nominatim Usage Policy requires a custom User-Agent identifying your app
      final response = await http.get(uri, headers: {'User-Agent': 'YourAppName/1.0 (contact@yourdomain.com)'});

      if (response.statusCode == 200) {
        final List data = jsonDecode(response.body);
        if (data.isNotEmpty) {
          final lat = double.parse(data[0]['lat']);
          final lon = double.parse(data[0]['lon']);
          _updateLocation(LatLng(lat, lon));
        } else {
          Util.showError('_searchAddress', 'Address not found.');
        }
      }
    } catch (e) {
      Util.showError('_searchAddress', 'Failed to search address: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // 3. UPDATE PIN & MOVE MAP (Also called when user taps map)
  void _updateLocation(LatLng newPoint) {
    setState(() => _selectedPoint = newPoint);
    _mapController.move(newPoint, 16.0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Select Location')),
      body: Column(
        children: [
          // Top Controls: Address Search + GPS Button
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _addressController,
                    decoration: const InputDecoration(hintText: 'Enter street, city...', border: OutlineInputBorder()),
                    onSubmitted: (_) => _searchAddress(),
                  ),
                ),
                IconButton(icon: const Icon(Icons.search), onPressed: _searchAddress, tooltip: 'Search Address'),
                IconButton(
                  icon: const Icon(Icons.my_location),
                  onPressed: _detectCurrentLocation,
                  tooltip: 'Detect GPS',
                ),
              ],
            ),
          ),
          if (_isLoading) const LinearProgressIndicator(),

          // Interactive OpenStreetMap
          Expanded(
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _selectedPoint,
                initialZoom: 14.0,
                // Allow user to pinpoint manually by tapping anywhere
                onTap: (tapPosition, point) => _updateLocation(point),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://openstreetmap.org{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.yourapp',
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: _selectedPoint,
                      width: 40,
                      height: 40,
                      child: const Icon(Icons.location_pin, color: Colors.red, size: 40),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
