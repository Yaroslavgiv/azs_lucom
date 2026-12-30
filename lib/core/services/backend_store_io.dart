import 'package:sqflite/sqflite.dart';

import 'backend_outbox.dart';

CompletionStore completionStore(String server) => SqliteCompletionStore(
  server,
  () => openDatabase(
    'azs_api_outbox.db',
    version: 1,
    onCreate: SqliteCompletionStore.create,
  ),
);

class SqliteCompletionStore implements CompletionStore {
  SqliteCompletionStore(this.server, this.open);
  final String server;
  final Future<Database> Function() open;

  static Future<void> create(Database db, int version) => db.execute('''
    CREATE TABLE completions (
      server TEXT NOT NULL, owner TEXT NOT NULL, cycle TEXT NOT NULL,
      version INTEGER NOT NULL, recorded_at INTEGER NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0, retry_at INTEGER,
      PRIMARY KEY(server, owner, cycle, version)
    )
  ''');

  @override
  Future<void> put(String owner, Completion operation, DateTime now) async {
    final ms = now.millisecondsSinceEpoch;
    final db = await open();
    await db.transaction((txn) async {
      await txn.rawInsert(
        '''INSERT OR IGNORE INTO completions
        (server,owner,cycle,version,recorded_at,retry_at) VALUES (?,?,?,?,?,?)''',
        [server, owner, operation.id, operation.version, ms, ms],
      );
      final rows = await txn.rawQuery(
        '''SELECT retry_at FROM completions
        WHERE server=? AND owner=? AND cycle=? AND version=?''',
        [server, owner, operation.id, operation.version],
      );
      if (rows.single['retry_at'] == null) {
        throw StateError('Unresolved completion');
      }
    });
  }

  @override
  Future<List<Completion>> due(String owner, DateTime now) async {
    final rows = await (await open()).rawQuery(
      '''SELECT cycle,version,attempts FROM completions
      WHERE server=? AND owner=? AND retry_at<=? ORDER BY recorded_at,cycle LIMIT 20''',
      [server, owner, now.millisecondsSinceEpoch],
    );
    return [
      for (final row in rows)
        (
          id: row['cycle'] as String,
          version: row['version'] as int,
          attempts: row['attempts'] as int,
        ),
    ];
  }

  @override
  Future<void> acknowledge(String owner, Completion operation) async {
    await (await open()).rawDelete(
      '''DELETE FROM completions
      WHERE server=? AND owner=? AND cycle=? AND version=?''',
      [server, owner, operation.id, operation.version],
    );
  }

  @override
  Future<void> postpone(
    String owner,
    Completion operation,
    DateTime? retryAt,
  ) async {
    await (await open()).rawUpdate(
      '''UPDATE completions SET attempts=attempts+1,retry_at=?
      WHERE server=? AND owner=? AND cycle=? AND version=? AND retry_at IS NOT NULL''',
      [
        retryAt?.millisecondsSinceEpoch,
        server,
        owner,
        operation.id,
        operation.version,
      ],
    );
  }

  @override
  Future<Map<String, bool>> conflictsById(
    String owner,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return {};
    final fields = List.filled(ids.length, '?').join(',');
    final rows = await (await open()).rawQuery(
      '''SELECT cycle, max(retry_at IS NULL) conflict
      FROM completions WHERE server=? AND owner=? AND cycle IN ($fields) GROUP BY cycle''',
      [server, owner, ...ids],
    );
    return {
      for (final row in rows) row['cycle'] as String: row['conflict'] == 1,
    };
  }

  @override
  Future<DeliveryStatus> status(String owner) async {
    final rows = await (await open()).rawQuery(
      '''SELECT count(retry_at) waiting,
      count(*)-count(retry_at) conflicts FROM completions WHERE server=? AND owner=?''',
      [server, owner],
    );
    return (
      waiting: rows.single['waiting'] as int,
      conflicts: rows.single['conflicts'] as int,
    );
  }
}
