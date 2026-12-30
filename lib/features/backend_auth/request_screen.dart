import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/models/backend_administration.dart';
import '../../core/models/backend_organization.dart';
import '../../core/models/backend_request.dart';
import '../../core/services/backend_api.dart';
import 'session.dart';

String newRequestCommandId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class RequestScreen extends StatefulWidget {
  const RequestScreen({
    super.key,
    required this.session,
    required this.station,
    required this.role,
    required this.canCreate,
    required this.canAct,
  });

  final BackendSession session;
  final StationSummary station;
  final String role;
  final bool canCreate;
  final bool canAct;

  @override
  State<RequestScreen> createState() => _RequestScreenState();
}

class _RequestScreenState extends State<RequestScreen> {
  ResultPage<RequestData>? _page;
  RequestDetailData? _detail;
  bool _busy = false;
  String? _error;
  int _offset = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy && mounted && widget.session.expired) {
        widget.session.clear();
        Navigator.pop(context);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _execute(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } on BackendApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.statusCode == 409
              ? 'Действие недопустимо или заявка изменилась.'
              : 'Не удалось подтвердить доступ.';
          if (widget.session.expired) {
            _page = null;
            _detail = null;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _page = null;
          _detail = null;
          _error = 'Не удалось получить данные сервера.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _execute(() async {
    final page = await widget.session.fetchRequests(widget.station.id, _offset);
    if (mounted) {
      setState(() {
        _page = page;
        _detail = null;
      });
    }
  });

  Future<void> _open(String id) => _execute(() async {
    final detail = await widget.session.fetchRequest(id);
    if (mounted) setState(() => _detail = detail);
  });

  Future<void> _create() => _execute(() async {
    final categories = <ReferenceEntry>[];
    for (var offset = 0; ; offset += 50) {
      final page = await widget.session.fetchRequestCategories(offset);
      categories.addAll(page.items);
      if (offset + 50 >= page.total || page.items.isEmpty) break;
    }
    if (!mounted) return;
    if (categories.isEmpty) {
      setState(() => _error = 'Справочник категорий заявок ещё не заполнен.');
      return;
    }
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _CreateDialog(categories: categories),
    );
    if (result == null || !mounted || widget.session.expired) return;
    final created = await widget.session.createRequest(
      widget.station.id,
      newRequestCommandId(),
      result.$1,
      result.$2,
    );
    final detail = await widget.session.fetchRequest(created.id);
    final page = await widget.session.fetchRequests(widget.station.id, 0);
    if (!mounted) return;
    setState(() {
      _page = page;
      _offset = 0;
      _detail = detail;
    });
  });

  Map<String, String> _actions(RequestData row) {
    if (!widget.canAct) return {};
    final result = <String, String>{};
    if (widget.role == 'specialist') {
      if (row.status == 'new' || row.status == 'returned') {
        result['start'] = 'Начать работу';
      }
      if (row.status == 'in_progress') result['submit'] = 'Передать результат';
    } else if (widget.role == 'manager') {
      if (row.status == 'review') {
        result['accept'] = 'Принять';
        result['return'] = 'Вернуть';
      }
      if (row.status == 'new' || row.status == 'assignment_exception') {
        result['cancel'] = 'Отменить';
      }
    }
    if (row.status != 'closed' && row.status != 'cancelled') {
      result['comment'] = 'Комментарий';
    }
    return result;
  }

  Future<void> _act(RequestData row, String action, String label) =>
      _execute(() async {
        final needsText = [
          'submit',
          'return',
          'cancel',
          'comment',
        ].contains(action);
        final text = await showDialog<String>(
          context: context,
          builder: (_) => _CommandDialog(label: label, needsText: needsText),
        );
        if (text == null || !mounted || widget.session.expired) return;
        await widget.session.actOnRequest(
          row,
          newRequestCommandId(),
          action,
          needsText ? text : null,
        );
        final detail = await widget.session.fetchRequest(row.id);
        if (mounted) setState(() => _detail = detail);
      });

  Widget _status(RequestData item) => Text(
    item.summary,
    style:
        item.overdue ||
            (item.critical && !{'closed', 'cancelled'}.contains(item.status))
        ? TextStyle(
            color: Theme.of(context).colorScheme.error,
            fontWeight: FontWeight.w600,
          )
        : null,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Заявки — ${widget.station.number}')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) Text(_error!),
            if (_page != null && widget.canCreate)
              FilledButton(
                onPressed: _busy ? null : _create,
                child: const Text('Создать заявку'),
              ),
            if (_detail case final detail?) ...[
              OutlinedButton(
                onPressed: _busy ? null : _load,
                child: const Text('К списку'),
              ),
              Text(
                detail.request.description,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              _status(detail.request),
              if (detail.request.result != null)
                Text('Результат: ${detail.request.result}'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _actions(detail.request).entries)
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _act(detail.request, entry.key, entry.value),
                      child: Text(entry.value),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('История'),
              for (final event in detail.history)
                ListTile(
                  title: Text(event.status),
                  subtitle: Text(
                    event.reason ?? event.occurredAt.toLocal().toString(),
                  ),
                ),
              if (detail.comments.isNotEmpty) const Text('Комментарии'),
              for (final text in detail.comments) Text(text),
            ] else if (_page case final page?) ...[
              Text('Всего: ${page.total}'),
              for (final request in page.items)
                ListTile(
                  title: Text(request.description),
                  subtitle: _status(request),
                  onTap: _busy ? null : () => _open(request.id),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: !_busy && _offset > 0
                        ? () {
                            _offset -= 50;
                            _load();
                          }
                        : null,
                    child: const Text('Назад'),
                  ),
                  TextButton(
                    onPressed: !_busy && _offset + 50 < page.total
                        ? () {
                            _offset += 50;
                            _load();
                          }
                        : null,
                    child: const Text('Далее'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _CreateDialog extends StatefulWidget {
  const _CreateDialog({required this.categories});
  final List<ReferenceEntry> categories;

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  String? _category;
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Новая заявка'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          decoration: const InputDecoration(labelText: 'Категория'),
          isExpanded: true,
          items: [
            for (final category in widget.categories)
              DropdownMenuItem(value: category.id, child: Text(category.name)),
          ],
          onChanged: (id) => setState(() => _category = id),
        ),
        TextField(
          controller: _text,
          maxLength: 10000,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Описание'),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: _category == null || _text.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, (_category!, _text.text.trim())),
        child: const Text('Создать'),
      ),
    ],
  );
}

class _CommandDialog extends StatefulWidget {
  const _CommandDialog({required this.label, required this.needsText});
  final String label;
  final bool needsText;
  @override
  State<_CommandDialog> createState() => _CommandDialogState();
}

class _CommandDialogState extends State<_CommandDialog> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.label),
    content: widget.needsText
        ? TextField(
            controller: _text,
            maxLength: 10000,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Текст'),
            onChanged: (_) => setState(() {}),
          )
        : null,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: widget.needsText && _text.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _text.text.trim()),
        child: const Text('Подтвердить'),
      ),
    ],
  );
}
