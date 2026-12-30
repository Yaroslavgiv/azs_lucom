import 'package:flutter/material.dart';

import '../../core/models/backend_organization.dart';

/// Each count is a number of stations across all pages in the selected scope.
class WebOverview extends StatelessWidget {
  const WebOverview({
    super.key,
    required this.stationCount,
    required this.crewCount,
    required this.onStations,
    this.counts,
    this.onFilter,
  });

  final int stationCount;
  final int? crewCount;
  final VoidCallback onStations;
  final Map<StationFilter, int>? counts;
  final ValueChanged<StationFilter>? onFilter;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    runSpacing: 16,
    children: [
      _CountCard(
        title: 'Доступные АЗС',
        count: stationCount,
        onTap: onStations,
      ),
      if (crewCount != null)
        _CountCard(
          title: 'Доступные бригады',
          count: crewCount!,
          onTap: onStations,
        ),
      if (counts != null && onFilter != null)
        for (final item in counts!.entries)
          _CountCard(
            title: item.key.label,
            count: item.value,
            onTap: () => onFilter!(item.key),
          ),
    ],
  );
}

class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.title,
    required this.count,
    required this.onTap,
  });

  final String title;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 220,
    child: Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title),
              const SizedBox(height: 8),
              Text('$count', style: Theme.of(context).textTheme.headlineMedium),
            ],
          ),
        ),
      ),
    ),
  );
}
