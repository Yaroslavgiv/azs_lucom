import 'dart:async';
import 'dart:io';

import 'package:azs_app/core/models/backend_maintenance.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:azs_app/core/services/backend_outbox.dart';
import 'package:azs_app/core/services/backend_store_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

MaintenanceCycle _cycle({bool completed = false}) => MaintenanceCycle.fromJson({
  'id': 'cycle',
  'station_id': 's',
  'station_name': 'Не сохраняется',
  'station_number': '42',
  'period_month': '2027-01-01',
  'assignee_id': 'tech',
  'status': completed ? 'completed' : 'pending',
  'can_complete': !completed,
  'version': completed ? 2 : 1,
});

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  Future<Database> open() => databaseFactoryFfi.openDatabase(
    '${dir.path}/queue.db',
    options: OpenDatabaseOptions(
      version: 1,
      onCreate: SqliteCompletionStore.create,
    ),
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('azs-test-');
    db = await open();
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'timeout survives restart, isolates account and environment, resumes after backoff',
    () async {
      var now = DateTime.utc(2027, 1, 1);
      final store = SqliteCompletionStore('test', () => Future.value(db));
      final queue = MaintenanceOutbox(store, 'tech', clock: () => now);
      await expectLater(
        queue.submit(_cycle(), (id, version) async {
          expect((await db.query('completions')).single['version'], 1);
          throw TimeoutException('test');
        }),
        throwsA(isA<CompletionPending>()),
      );
      expect(queue.status.value.waiting, 1);
      queue.close();
      await db.close();
      db = await open();
      expect(
        (await db.query('completions')).single.toString(),
        isNot(contains('Не сохраняется')),
      );
      expect((await store.status('other')).waiting, 0);
      expect(
        (await SqliteCompletionStore('prod', open).status('tech')).waiting,
        0,
      );
      final retry = MaintenanceOutbox(store, 'tech', clock: () => now);
      addTearDown(retry.close);
      var attempts = 0;
      Future<MaintenanceCycle> deliver(String id, int version) async {
        attempts++;
        expect(id, 'cycle');
        expect(version, 1);
        return _cycle(completed: true);
      }

      await retry.flush(deliver);
      expect(attempts, 0);
      now = now.add(const Duration(seconds: 16));
      await retry.flush(deliver);
      await retry.flush(deliver);
      expect(attempts, 1);
      expect(retry.status.value.waiting, 0);
      expect(await db.query('completions'), isEmpty);
    },
  );

  test(
    'two submissions keep original record and a rejected operation remains available',
    () async {
      var now = DateTime.utc(2027);
      final store = SqliteCompletionStore('test', open);
      final queue = MaintenanceOutbox(store, 'tech', clock: () => now);
      addTearDown(queue.close);
      await expectLater(
        queue.submit(
          _cycle(),
          (id, v) async => throw const BackendApiException(503),
        ),
        throwsA(isA<CompletionPending>()),
      );
      now = now.add(const Duration(minutes: 1));
      await expectLater(
        queue.submit(
          _cycle(),
          (id, v) async => throw const BackendApiException(409),
        ),
        throwsA(isA<BackendApiException>()),
      );
      final record = (await db.query('completions')).single;
      expect(record['recorded_at'], DateTime.utc(2027).millisecondsSinceEpoch);
      expect(record['attempts'], 2);
      expect(queue.status.value.conflicts, 1);
      expect(await store.conflictsById('tech', ['cycle']), {'cycle': true});
      expect(await store.conflictsById('other', ['cycle']), isEmpty);
      expect(
        await store.due('tech', now.add(const Duration(days: 2))),
        isEmpty,
      );
    },
  );
}
