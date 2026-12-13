// luma_map.dart — free map view for location bubbles and viewers.
// OpenStreetMap data with CARTO Voyager styling (clean, Google-like look).
// No billing and no API key needed.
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
              urlTemplate: 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
              subdomains: const ['a', 'b', 'c', 'd'],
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
          right: 3,
          bottom: 2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            color: Colors.white.withOpacity(0.7),
            child: const Text(
              '© OpenStreetMap © CARTO',
              style: TextStyle(fontSize: 8, color: Colors.black87),
            ),
          ),
        ),
      ],
    );
  }
}
