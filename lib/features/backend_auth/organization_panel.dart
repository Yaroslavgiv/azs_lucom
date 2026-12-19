import 'package:flutter/material.dart';

import '../../core/models/backend_organization.dart';

class OrganizationPanel extends StatelessWidget {
  const OrganizationPanel({
    super.key,
    required this.crews,
    required this.stations,
    required this.crewId,
    required this.crewOffset,
    required this.stationOffset,
    required this.onCrew,
    required this.onManagement,
    required this.onDepartment,
    required this.onReset,
    required this.onCrewPage,
    required this.onStationPage,
    this.onStation,
  });

  final ResultPage<CrewSummary>? crews;
  final ResultPage<StationSummary> stations;
  final String? crewId;
  final int crewOffset;
  final int stationOffset;
  final ValueChanged<String?> onCrew;
  final ValueChanged<String> onManagement;
  final ValueChanged<String> onDepartment;
  final VoidCallback onReset;
  final ValueChanged<int> onCrewPage;
  final ValueChanged<int> onStationPage;
  final ValueChanged<StationSummary>? onStation;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (crews != null) ...[
        Text(
          'Бригады: ${crews!.total}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        OutlinedButton(
          onPressed: onReset,
          child: const Text('Все доступные АЗС'),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final entry in {
              for (final crew in crews!.items)
                crew.managementId: crew.management,
            }.entries)
              ActionChip(
                label: Text(entry.value),
                onPressed: () => onManagement(entry.key),
              ),
            for (final entry in {
              for (final crew in crews!.items)
                crew.departmentId: crew.department,
            }.entries)
              ActionChip(
                label: Text(entry.value),
                onPressed: () => onDepartment(entry.key),
              ),
          ],
        ),
        for (final crew in crews!.items)
          ListTile(
            title: Text(crew.name),
            subtitle: Text('${crew.management} / ${crew.department}'),
            selected: crewId == crew.id,
            trailing: Text('${crew.stationCount} АЗС'),
            onTap: () => onCrew(crew.id),
          ),
        _paging(crewOffset, crews!.total, onCrewPage),
        const Divider(),
      ],
      Text(
        'АЗС: ${stations.total}',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      if (stations.items.isEmpty) const Text('Нет доступных АЗС'),
      for (final station in stations.items)
        ListTile(
          title: Text('${station.number} — ${station.name}'),
          subtitle: Text(station.address ?? 'Адрес не указан'),
          onTap: onStation == null ? null : () => onStation!(station),
          trailing: onStation == null ? null : const Icon(Icons.edit),
        ),
      _paging(stationOffset, stations.total, onStationPage),
    ],
  );

  Widget _paging(int offset, int total, ValueChanged<int> onPage) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      TextButton(
        onPressed: offset > 0 ? () => onPage(offset - 50) : null,
        child: const Text('Назад'),
      ),
      TextButton(
        onPressed: offset + 50 < total ? () => onPage(offset + 50) : null,
        child: const Text('Далее'),
      ),
    ],
  );
}
