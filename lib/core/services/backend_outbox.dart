import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/backend_maintenance.dart';
import 'backend_api.dart';

/// One local completion is also its own outbox record. The immutable operation
/// key is (server, user, cycle, version); a cycle can only be completed once.
typedef Completion = ({String id, int version, int attempts});
typedef Deliver = Future<MaintenanceCycle> Function(String id, int version);

abstract interface class CompletionStore {
  Future<void> put(String owner, Completion operation, DateTime now);
  Future<List<Completion>> due(String owner, DateTime now);
  Future<void> acknowledge(String owner, Completion operation);
  Future<void> postpone(String owner, Completion operation, DateTime? retryAt);
  Future<Map<String, bool>> conflictsById(String owner, List<String> ids);
  Future<DeliveryStatus> status(String owner);
}

typedef DeliveryStatus = ({int waiting, int conflicts});

class CompletionPending implements Exception {
  const CompletionPending();
}

class MaintenanceOutbox {
  MaintenanceOutbox(this.store, this.owner, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final CompletionStore store;
  final String owner;
  final DateTime Function() _clock;
  final storageError = ValueNotifier(false);
  final status = ValueNotifier<DeliveryStatus>((waiting: 0, conflicts: 0));
  bool _sending = false;
  bool _closed = false;

  void close() {
    _closed = true;
    storageError.dispose();
    status.dispose();
  }

  Future<void> _update() async {
    final counts = await store.status(owner);
    if (!_closed) {
      status.value = counts;
      storageError.value = false;
    }
  }

  Future<MaintenanceCycle> submit(
    MaintenanceCycle cycle,
    Deliver deliver,
  ) async {
    if (_closed || !cycle.canComplete) throw StateError('Inactive operation');
    final op = (id: cycle.id, version: cycle.version, attempts: 0);
    await store.put(owner, op, _clock());
    if (_closed || _sending) {
      await _update();
      throw const CompletionPending();
    }
    _sending = true;
    try {
      return await _send(op, deliver);
    } finally {
      _sending = false;
      await _update();
    }
  }

  Future<MaintenanceCycle> _send(Completion op, Deliver deliver) async {
    try {
      final result = await deliver(op.id, op.version);
      if (result.id != op.id ||
          result.status != MaintenanceStatus.completed ||
          result.version != op.version + 1) {
        throw const BackendApiException(409);
      }
      await store.acknowledge(owner, op);
      return result;
    } on BackendApiException catch (error) {
      if ({404, 409, 422}.contains(error.statusCode)) {
        await store.postpone(owner, op, null);
        rethrow;
      }
      if (error.statusCode < 500 && !{408, 429}.contains(error.statusCode)) {
        rethrow;
      }
    } on http.ClientException {
      // A lost response can mean a successful commit. Replay the same version.
    } on TimeoutException {
      // Retain the local completion until a matching receipt is available.
    }
    final seconds = 15 * (1 << op.attempts.clamp(0, 6));
    await store.postpone(owner, op, _clock().add(Duration(seconds: seconds)));
    throw const CompletionPending();
  }

  Future<void> flush(Deliver deliver) async {
    if (_closed || _sending) return;
    _sending = true;
    try {
      for (final op in await store.due(owner, _clock())) {
        if (_closed) return;
        try {
          await _send(op, deliver);
        } on CompletionPending {
          break;
        } on BackendApiException catch (error) {
          if (!{404, 409, 422}.contains(error.statusCode)) rethrow;
        }
      }
    } finally {
      _sending = false;
      await _update();
    }
  }
}
