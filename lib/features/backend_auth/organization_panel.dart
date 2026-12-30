import 'package:flutter/material.dart';

import '../../core/models/backend_organization.dart';
import 'coordinate_map.dart';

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
    this.showMap = false,
    this.onRefresh,
    this.managementId,
    this.departmentId,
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
  final bool showMap;
  final VoidCallback? onRefresh;
  final String? managementId;
  final String? departmentId;

  String get _selection {
    final station = stations.items.firstOrNull;
    if (crewId != null) {
      final crew = crews?.items.where((c) => c.id == crewId).firstOrNull;
      return crew?.name ?? station?.crewName ?? 'Выбрана бригада';
    }
    if (departmentId != null) {
      return crews?.items.firstOrNull?.department ?? 'Выбран отдел';
    }
    if (managementId != null) {
      return crews?.items.firstOrNull?.management ?? 'Выбрано управление';
    }
    return 'Все доступные подразделения';
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (crews != null)
        ExpansionTile(
          key: ValueKey(showMap),
          initiallyExpanded: !showMap,
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.filter_list),
          title: const Text('Фильтры по подразделениям'),
          subtitle: Text(_selection),
          children: [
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
                  ChoiceChip(
                    selected: entry.key == managementId,
                    label: Text(entry.value),
                    onSelected: (_) => onManagement(entry.key),
                  ),
                for (final entry in {
                  for (final crew in crews!.items)
                    crew.departmentId: crew.department,
                }.entries)
                  ChoiceChip(
                    selected: entry.key == departmentId,
                    label: Text(entry.value),
                    onSelected: (_) => onDepartment(entry.key),
                  ),
              ],
            ),
            Text(
              'Бригады: ${crews!.total}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final crew in crews!.items)
              ListTile(
                title: Text(crew.name),
                subtitle: Text('${crew.management} / ${crew.department}'),
                selected: crewId == crew.id,
                trailing: Text('${crew.stationCount} АЗС'),
                onTap: () => onCrew(crew.id == crewId ? null : crew.id),
              ),
            _paging(crewOffset, crews!.total, onCrewPage),
          ],
        ),
      if (showMap && onStation != null) ...[
        CoordinateMap(
          stations: stations,
          onStation: onStation!,
          onRefresh: onRefresh,
        ),
        _paging(stationOffset, stations.total, onStationPage),
      ],
      Text(
        'АЗС: ${stations.total}',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      if (stations.items.isEmpty) const Text('Нет доступных АЗС'),
      for (final station in stations.items)
        ListTile(
          title: Text('${station.number} — ${station.name}'),
          subtitle: Text(
            [
              station.address ?? 'Адрес не указан',
              if (station.organization.isNotEmpty) station.organization,
              if (!showMap)
                switch (station.markerColor) {
                  StationMarkerColor.green => 'ТО выполнено',
                  StationMarkerColor.yellow => 'ТО не выполнено',
                  StationMarkerColor.red => 'Просрочка или критическая заявка',
                  null => 'Нет данных о состоянии АЗС',
                },
            ].join('\n'),
          ),
          onTap: onStation == null ? null : () => onStation!(station),
          trailing: onStation == null ? null : const Icon(Icons.chevron_right),
        ),
      if (!showMap) _paging(stationOffset, stations.total, onStationPage),
    ],
  );

  Widget _paging(int offset, int total, ValueChanged<int> onPage) {
    if (total <= 50 && offset == 0) return const SizedBox.shrink();
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        TextButton(
          onPressed: offset > 0 ? () => onPage(offset - 50) : null,
          child: const Text('Назад'),
        ),
        Flexible(child: Text('${offset ~/ 50 + 1} из ${(total / 50).ceil()}')),
        TextButton(
          onPressed: offset + 50 < total ? () => onPage(offset + 50) : null,
          child: const Text('Далее'),
        ),
      ],
    );
  }
}
