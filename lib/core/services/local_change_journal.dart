import '../database/app_database.dart';
import 'sync_change_publisher.dart';
import 'sync_payload_resolver.dart';
import 'sync_queue_store.dart';

/// Local change journal for the retired SQLite repositories. Never sent to the API.
class LocalChangeJournal implements SyncChangePublisher {
  LocalChangeJournal(AppDatabase database)
    : _queueStore = SyncQueueStore(database),
      _payloadResolver = SyncPayloadResolver(database);

  final SyncQueueStore _queueStore;
  final SyncPayloadResolver _payloadResolver;

  Future<void> enqueue({
    required String entity,
    required String localPk,
    required String op,
    Map<String, Object?>? payload,
  }) async {
    await _queueStore.put(
      entity: entity,
      localPk: localPk,
      operation: op,
      payload: payload ?? const {},
    );
  }

  @override
  Future<void> publishUpsert({
    required String entity,
    required String localPk,
  }) async {
    await publishUpsertPayload(
      entity: entity,
      localPk: localPk,
      payload: await _payloadResolver.resolve(entity: entity, localPk: localPk),
    );
  }

  @override
  Future<void> publishUpsertPayload({
    required String entity,
    required String localPk,
    required Map<String, Object?> payload,
  }) {
    return enqueue(
      entity: entity,
      localPk: localPk,
      op: 'upsert',
      payload: payload,
    );
  }

  @override
  Future<void> publishDelete({
    required String entity,
    required String localPk,
  }) {
    return enqueue(entity: entity, localPk: localPk, op: 'delete');
  }
}
