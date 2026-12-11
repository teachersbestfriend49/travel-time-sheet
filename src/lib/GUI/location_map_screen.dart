import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../geo/geo_fence_location_change.dart';
import '../inc/i_time_app.dart';
import '../util.dart';

class LocationMapScreen extends StatefulWidget {
  final ITimeApp iApp;
  final String locationName;
  final String? locationUid;
  final LatLng initialPoint;
  final bool allowSelection;

  const LocationMapScreen({
    super.key,
    required this.iApp,
    required this.locationName,
    this.locationUid,
    required this.initialPoint,
    this.allowSelection = false,
  });

  @override
  State<LocationMapScreen> createState() => _LocationMapScreenState();
}

class _LocationMapScreenState extends State<LocationMapScreen> {
  late LatLng _point = widget.initialPoint;
  final MapController _mapController = MapController();
  final GlobalKey _mapKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.iApp.subscribe<GeoFenceLocationChange>(
      stream: widget.iApp.geoFenceLocationChanges,
      owner: this,
      onData: _onLocationChange,
    );
  }

  void _onLocationChange(GeoFenceLocationChange event) {
    if (event.location.id != widget.locationUid || !mounted) return;
    final position = LatLng(event.location.latitude, event.location.longitude);
    setState(() => _point = position);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _mapController.move(position, _mapController.camera.zoom);
    });
  }

  void _selectPoint(TapPosition tapPosition, LatLng point) {
    setState(() => _point = point);
  }

  void _dragPoint(DragUpdateDetails details) {
    final mapRenderObject = _mapKey.currentContext?.findRenderObject();
    if (mapRenderObject is! RenderBox) return;

    final localPosition = mapRenderObject.globalToLocal(details.globalPosition);
    final mapSize = mapRenderObject.size;
    final clampedPosition = Offset(
      localPosition.dx.clamp(0, mapSize.width).toDouble(),
      localPosition.dy.clamp(0, mapSize.height).toDouble(),
    );
    setState(() => _point = _mapController.camera.screenOffsetToLatLng(clampedPosition));
  }

  Future<void> _openOpenStreetMapCopyright() async {
    final opened = await launchUrl(
      Uri.https('www.openstreetmap.org', '/copyright'),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) {
      talker.warning('Could not open the OpenStreetMap copyright page.');
    }
  }

  @override
  void dispose() {
    widget.iApp.unsubscribe(this);
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final latitude = _point.latitude.toStringAsFixed(6);
    final longitude = _point.longitude.toStringAsFixed(6);

    return Scaffold(
      appBar: AppBar(title: Text(widget.allowSelection ? 'Select location' : widget.locationName)),
      body: Column(
        children: [
          Expanded(
            child: SizedBox.expand(
              key: _mapKey,
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: widget.initialPoint,
                  initialZoom: 16,
                  minZoom: 3,
                  maxZoom: 18,
                  onTap: widget.allowSelection ? _selectPoint : null,
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.teachersbestfriend.timekeeper',
                  ),
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: _point,
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        child: GestureDetector(
                          onPanUpdate: widget.allowSelection ? _dragPoint : null,
                          child: MouseRegion(
                            cursor: widget.allowSelection ? SystemMouseCursors.grab : MouseCursor.defer,
                            child: const Icon(Icons.location_pin, color: Colors.red, size: 44),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SimpleAttributionLayer.singleLink(
                    text: '© OpenStreetMap contributors',
                    showFlutterMapPrefix: true,
                    onTap: _openOpenStreetMapCopyright,
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Latitude: $latitude\nLongitude: $longitude'),
                  if (widget.allowSelection) ...[
                    const SizedBox(height: 4),
                    const Text('Tap the map or drag the pin to adjust location.'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(_point),
                      child: const Text('Use this location'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
