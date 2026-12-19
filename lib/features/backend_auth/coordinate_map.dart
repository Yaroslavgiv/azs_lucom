import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/backend_organization.dart';

/// Local geographic projection. No tiles, tracking, credentials or coordinates
/// are transmitted to a mapping service. A basemap needs an approved provider.
class CoordinateMap extends StatelessWidget {
  const CoordinateMap({
    super.key,
    required this.stations,
    required this.onStation,
  });

  final ResultPage<StationSummary> stations;
  final ValueChanged<StationSummary> onStation;

  @override
  Widget build(BuildContext context) {
    final points = stations.items.where((station) {
      final lat = station.latitude;
      final lon = station.longitude;
      return lat != null &&
          lon != null &&
          lat.isFinite &&
          lon.isFinite &&
          lat.abs() <= 90 &&
          lon.abs() <= 180;
    }).toList();
    if (points.isEmpty) {
      return const Text('На этой странице нет АЗС с координатами.');
    }
    final bounds = _Bounds.from(points);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Координатная карта — без картографической подложки'),
        Text(
          'АЗС с координатами на странице: ${points.length} из ${stations.items.length}; всего ${stations.total}',
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 360,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = constraints.maxHeight;
              final color = Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest;
              return ClipRect(
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 8,
                  child: Container(
                    color: color,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(painter: _GridPainter(bounds)),
                        ),
                        for (final station in points)
                          Positioned(
                            left:
                                20 +
                                bounds.x(station.longitude!) * (width - 40) -
                                16,
                            top:
                                20 +
                                bounds.y(station.latitude!) * (height - 40) -
                                16,
                            child: Tooltip(
                              message:
                                  '${station.number} — ${station.name} (${station.latitude}, ${station.longitude})',
                              child: IconButton(
                                key: ValueKey('marker-${station.id}'),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 32,
                                  height: 32,
                                ),
                                icon: const Icon(
                                  Icons.location_on,
                                  color: Colors.deepOrange,
                                ),
                                onPressed: () => onStation(station),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Bounds {
  _Bounds(this.minLat, this.maxLat, this.minLon, this.maxLon);
  final double minLat, maxLat, minLon, maxLon;

  factory _Bounds.from(List<StationSummary> stations) {
    final latitudes = stations.map((s) => s.latitude!);
    final longitudes = stations.map((s) => s.longitude!);
    final minLat = latitudes.reduce(math.min);
    final maxLat = latitudes.reduce(math.max);
    final minLon = longitudes.reduce(math.min);
    final maxLon = longitudes.reduce(math.max);
    return _Bounds(minLat - .001, maxLat + .001, minLon - .001, maxLon + .001);
  }

  double x(double lon) => (lon - minLon) / (maxLon - minLon);
  double y(double lat) => (maxLat - lat) / (maxLat - minLat);
}

class _GridPainter extends CustomPainter {
  const _GridPainter(this.bounds);
  final _Bounds bounds;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.grey.withValues(alpha: .5)
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 4; i++) {
      final x = 20 + (size.width - 40) * i / 4;
      final y = 20 + (size.height - 40) * i / 4;
      canvas.drawLine(Offset(x, 20), Offset(x, size.height - 20), paint);
      canvas.drawLine(Offset(20, y), Offset(size.width - 20, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => oldDelegate.bounds != bounds;
}
