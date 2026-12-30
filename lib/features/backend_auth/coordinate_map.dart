import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/backend_organization.dart';

// Both clients render the server decision. Never infer a status from a
// partially loaded page of maintenance records or requests.
extension _MarkerStyle on StationMarkerColor {
  Color get color => switch (this) {
    StationMarkerColor.red => const Color(0xffc72532),
    StationMarkerColor.yellow => const Color(0xffffc107),
    StationMarkerColor.green => const Color(0xff008450),
  };

  // Paint urgent markers last when several stations overlap.
  int get paintOrder => switch (this) {
    StationMarkerColor.green => 0,
    StationMarkerColor.yellow => 1,
    StationMarkerColor.red => 2,
  };

  String get legend => switch (this) {
    StationMarkerColor.red =>
      'Просрочено прошлое ТО или есть просроченная либо критическая заявка',
    StationMarkerColor.yellow => 'ТО за этот месяц ещё не выполнено',
    StationMarkerColor.green => 'ТО за этот месяц выполнено',
  };
}

/// Local geographic projection. No tiles, tracking, credentials or coordinates
/// are transmitted to a mapping service. A basemap needs an approved provider.
class CoordinateMap extends StatelessWidget {
  const CoordinateMap({
    super.key,
    required this.stations,
    required this.onStation,
    this.onRefresh,
  });

  final ResultPage<StationSummary> stations;
  final ValueChanged<StationSummary> onStation;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final located = stations.items.where((station) {
      final lat = station.latitude;
      final lon = station.longitude;
      return lat != null &&
          lon != null &&
          lat.isFinite &&
          lon.isFinite &&
          lat.abs() <= 90 &&
          lon.abs() <= 180;
    }).toList();
    final points = located.where((s) => s.markerColor != null).toList()
      ..sort(
        (a, b) =>
            a.markerColor!.paintOrder.compareTo(b.markerColor!.paintOrder),
      );
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'На карте ${points.length} из ${stations.items.length} АЗС с этой страницы',
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (onRefresh != null)
              IconButton(
                tooltip: 'Обновить карту',
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
        if (located.length < stations.items.length)
          Text(
            'Без корректных координат — ${stations.items.length - located.length} АЗС.',
          ),
        if (located.length > points.length)
          Text(
            'Сервер не передал цвет для ${located.length - points.length} АЗС. Они доступны в списке.',
          ),
        if (points.isNotEmpty) ...[
          Text(
            'Координатная сетка без подложки. Нажмите на точку, чтобы открыть карточку.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          _StationGrid(points: points, onStation: onStation),
          const SizedBox(height: 8),
          for (final marker in StationMarkerColor.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  _Dot(marker, size: 14),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      marker.legend,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.marker, {required this.size});
  final StationMarkerColor marker;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: marker.color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.black54),
      boxShadow: const [BoxShadow(color: Colors.white, spreadRadius: 1)],
    ),
  );
}

class _StationGrid extends StatelessWidget {
  const _StationGrid({required this.points, required this.onStation});

  final List<StationSummary> points;
  final ValueChanged<StationSummary> onStation;

  @override
  Widget build(BuildContext context) {
    final bounds = _Bounds.from(points);
    return SizedBox(
      height: 320,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const inset = 24.0;
          final width = constraints.maxWidth - inset * 2;
          final height = constraints.maxHeight - inset * 2;
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: InteractiveViewer.builder(
              minScale: 1,
              maxScale: 32,
              builder: (context, viewport) {
                // Keep touch targets at a fixed screen size. Zooming should
                // separate nearby markers instead of enlarging their overlap.
                final markerScale =
                    (viewport.point1.x - viewport.point0.x).abs() /
                    constraints.maxWidth;
                return SizedBox.fromSize(
                  size: constraints.biggest,
                  child: ColoredBox(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: CustomPaint(painter: _GridPainter()),
                        ),
                        for (final station in points)
                          Positioned(
                            left: bounds.x(station.longitude!) * width,
                            top: bounds.y(station.latitude!) * height,
                            child: Transform.scale(
                              scale: markerScale,
                              child: IconButton(
                                key: ValueKey('marker-${station.id}'),
                                constraints: const BoxConstraints.tightFor(
                                  width: inset * 2,
                                  height: inset * 2,
                                ),
                                padding: EdgeInsets.zero,
                                tooltip: [
                                  '${station.number} — ${station.name}',
                                  if (station.organization.isNotEmpty)
                                    station.organization,
                                  '${station.latitude}, ${station.longitude}',
                                ].join('\n'),
                                icon: _Dot(station.markerColor!, size: 20),
                                onPressed: () => onStation(station),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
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
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.grey.withValues(alpha: .5)
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 4; i++) {
      final x = 24 + (size.width - 48) * i / 4;
      final y = 24 + (size.height - 48) * i / 4;
      canvas.drawLine(Offset(x, 24), Offset(x, size.height - 24), paint);
      canvas.drawLine(Offset(24, y), Offset(size.width - 24, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => false;
}
