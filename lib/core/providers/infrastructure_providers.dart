import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import '../repositories/defect_act_repository.dart';
import '../repositories/equipment_repository.dart';
import '../repositories/maintenance_repository.dart';
import '../repositories/request_repository.dart';
import '../repositories/station_info_repository.dart';
import '../repositories/station_repository.dart';
import '../services/legacy_export_service.dart';
import '../services/geocoder_service.dart';
import '../services/local_change_journal.dart';

final databaseProvider = FutureProvider<AppDatabase>((ref) async {
  // The legacy database is shared between identities. Do not reopen it until
  // account and scope isolation, migration, and outbox recovery are approved.
  throw StateError('Operational cache is disabled until scope isolation');
});

final journalProvider = FutureProvider<LocalChangeJournal>((ref) async {
  final database = await ref.watch(databaseProvider.future);
  return LocalChangeJournal(database);
});

final stationRepositoryProvider = FutureProvider<StationRepository>((
  ref,
) async {
  final database = await ref.watch(databaseProvider.future);
  final journal = await ref.watch(journalProvider.future);
  return StationRepository(database, sync: journal);
});

final requestRepositoryProvider = FutureProvider<RequestRepository>((
  ref,
) async {
  final database = await ref.watch(databaseProvider.future);
  final journal = await ref.watch(journalProvider.future);
  return RequestRepository(database, sync: journal);
});

final maintenanceRepositoryProvider = FutureProvider<MaintenanceRepository>((
  ref,
) async {
  final database = await ref.watch(databaseProvider.future);
  final journal = await ref.watch(journalProvider.future);
  return MaintenanceRepository(database, sync: journal);
});

final stationInfoRepositoryProvider = FutureProvider<StationInfoRepository>((
  ref,
) async {
  final database = await ref.watch(databaseProvider.future);
  final journal = await ref.watch(journalProvider.future);
  return StationInfoRepository(database, sync: journal);
});

final equipmentRepositoryProvider = FutureProvider<EquipmentRepository>((
  ref,
) async {
  final database = await ref.watch(databaseProvider.future);
  return EquipmentRepository(database);
});

final defectActRepositoryProvider = FutureProvider<DefectActRepository>((
  ref,
) async {
  final database = await ref.watch(databaseProvider.future);
  final journal = await ref.watch(journalProvider.future);
  return DefectActRepository(database, sync: journal);
});

final geocoderServiceProvider = FutureProvider<GeocoderService>((ref) async {
  final stationRepository = await ref.watch(stationRepositoryProvider.future);
  return GeocoderService(stationRepository);
});

final exportServiceProvider = FutureProvider<LegacyExportService>((ref) async {
  final database = await ref.watch(databaseProvider.future);
  final journal = await ref.watch(journalProvider.future);
  return LegacyExportService(database, sync: journal);
});
