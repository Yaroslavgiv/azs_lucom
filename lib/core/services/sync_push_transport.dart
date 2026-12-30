import 'sync_queue_store.dart';

abstract interface class SyncPushTransport {
  Future<void> push(SyncQueueItem item);
}
