// luma_map.dart — map widget for location bubbles and viewers.
// Uses OpenStreetMap via flutter_map: no billing, no API key.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

class LumaMap extends StatelessWidget {
  final double lat;
  final double lng;
  final double zoom;
  final bool interactive;
  final double? accuracyMeters;
  final bool myLocation; // kept for API compatibility

  const LumaMap({
    super.key,
    required this.lat,
    required this.lng,
    this.zoom = 15,
    this.interactive = true,
    this.accuracyMeters,
    this.myLocation = false,
  });

  @override
  Widget build(BuildContext context) {
    final pos = LatLng(lat, lng);
    final acc = accuracyMeters;

    return Stack(
      children: [
        FlutterMap(
          options: MapOptions(
            initialCenter: pos,
            initialZoom: zoom,
            interactionOptions: InteractionOptions(
              flags: interactive
                  ? (InteractiveFlag.all & ~InteractiveFlag.rotate)
                  : InteractiveFlag.none,
            ),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.lumachat.app',
            ),
            if (acc != null && interactive)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: pos,
                    radius: math.max(acc, 3),
                    useRadiusInMeter: true,
                    color: Colors.blue.withOpacity(0.12),
                    borderColor: Colors.blue.withOpacity(0.4),
                    borderStrokeWidth: 1,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                Marker(
                  point: pos,
                  width: 36,
                  height: 36,
                  child: const Icon(Icons.location_on, color: Colors.red, size: 36),
                ),
              ],
            ),
          ],
        ),
        Positioned(
          right: 4,
          bottom: 2,
          child: Text(
            '© OpenStreetMap',
            style: TextStyle(
              fontSize: 9,
              color: Colors.black87,
              backgroundColor: Colors.white.withOpacity(0.6),
            ),
          ),
        ),
      ],
    );
  }
}
