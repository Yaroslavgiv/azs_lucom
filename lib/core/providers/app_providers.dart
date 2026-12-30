import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/station.dart';
import '../repositories/maintenance_repository.dart';
import '../services/manager_overview_service.dart';
import 'infrastructure_providers.dart';

export 'infrastructure_providers.dart';

/// Инкремент для перезагрузки маркеров на карте (например, после отметки ТО).
final mapRefreshProvider = StateProvider<int>((ref) => 0);

final stationsByRegionProvider = FutureProvider.family<List<Station>, String>((
  ref,
  region,
) async {
  final repo = await ref.watch(stationRepositoryProvider.future);
  return repo.getByRegion(region);
});

final managerOverviewProvider = FutureProvider<ManagerOverviewStats>((
  ref,
) async {
  final stations = await ref.watch(stationRepositoryProvider.future);
  final maintenance = await ref.watch(maintenanceRepositoryProvider.future);
  final requests = await ref.watch(requestRepositoryProvider.future);
  return ManagerOverviewService(
    loadStations: stations.getAll,
    loadStatuses: maintenance.getAllStatusesForCurrentMonth,
    loadOpenRequests: () => requests.getAll(status: 'open'),
  ).load();
});

final managerOpenRequestsProvider = FutureProvider((ref) async {
  final requests = await ref.watch(requestRepositoryProvider.future);
  return requests.getAll(status: 'open');
});

final managerStationsProvider = FutureProvider((ref) async {
  final stations = await ref.watch(stationRepositoryProvider.future);
  final maintenance = await ref.watch(maintenanceRepositoryProvider.future);
  final list = await stations.getAll();
  final statuses = await maintenance.getAllStatusesForCurrentMonth();
  return (stations: list, statuses: statuses);
});

class MaintenanceListFilter {
  const MaintenanceListFilter({required this.region, required this.done});

  final String region;
  final bool done;

  @override
  bool operator ==(Object other) =>
      other is MaintenanceListFilter &&
      other.region == region &&
      other.done == done;

  @override
  int get hashCode => Object.hash(region, done);
}

final maintenanceListProvider =
    FutureProvider.family<List<StationMaintenanceItem>, MaintenanceListFilter>((
      ref,
      filter,
    ) async {
      final repo = await ref.watch(maintenanceRepositoryProvider.future);
      return repo.getStationsByRegion(region: filter.region, done: filter.done);
    });

// The retired views may only use an explicitly provided, isolated database.
final appInitProvider = FutureProvider<void>((ref) async {
  await ref.watch(databaseProvider.future);
});
