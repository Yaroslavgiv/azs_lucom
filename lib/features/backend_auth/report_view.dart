import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_report.dart';
import '../../core/models/backend_request.dart' show requestStatuses;
import '../../core/services/backend_api.dart';
import '../../core/services/export_service.dart';
import 'session.dart';

typedef _Choice = ({String id, String label});

class ReportView extends StatefulWidget {
  const ReportView({
    super.key,
    required this.session,
    required this.profile,
    this.managementId,
    this.departmentId,
    this.crewId,
  });
  final BackendSession session;
  final BackendProfile profile;
  final String? managementId, departmentId, crewId;
  @override
  State<ReportView> createState() => _ReportViewState();
}

class _ReportViewState extends State<ReportView> {
  late ReportKind _kind;
  _Choice? _region, _assignee;
  DateTime? _month;
  String? _status, _error;
  ReportPage? _page;
  Timer? _guard;
  bool _busy = false;

  bool _allowed(BackendProfile profile, ReportKind kind) =>
      profile.role == 'manager' &&
      profile.permissions.containsAll({
        'station.read',
        'organization.read',
        kind.permission,
      });
  Iterable<ReportKind> get _available =>
      ReportKind.values.where((kind) => _allowed(widget.profile, kind));
  bool get _requests => _kind == ReportKind.requests;
  ReportQuery _query(int offset) => ReportQuery(
    _kind,
    managementId: widget.managementId,
    departmentId: widget.departmentId,
    crewId: widget.crewId,
    regionId: _region?.id,
    assigneeId: _assignee?.id,
    month: _month,
    status: _status,
    offset: offset,
  );

  @override
  void initState() {
    super.initState();
    _kind = _available.firstOrNull ?? ReportKind.requests;
    _load();
    _guard = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && !_busy && widget.session.expired) {
        widget.session.clear();
        Navigator.pop(context);
      }
    });
  }

  @override
  void dispose() {
    _guard?.cancel();
    super.dispose();
  }

  Future<void> _load({int offset = 0, Rect? exportOrigin}) async {
    if (_busy) return;
    final visible = _page;
    final exporting = exportOrigin != null;
    if (exporting && visible == null) return;
    final query = exporting ? visible!.query : _query(offset);
    setState(() {
      _busy = true;
      _error = null;
      if (!exporting) _page = null;
    });
    try {
      final profile = exporting
          ? await widget.session.refreshProfile()
          : widget.profile;
      if (!mounted) return;
      if (profile.id != widget.profile.id || !_allowed(profile, query.kind)) {
        widget.session.clear();
        throw const BackendApiException(403);
      }
      final fresh = await widget.session.fetchReport(query);
      if (!mounted || widget.session.expired) {
        throw const BackendApiException(401);
      }
      _page = fresh;
      if (exportOrigin != null) {
        if (!visible!.unchanged(fresh)) {
          _error =
              'Данные изменились. Проверьте обновлённую страницу перед выгрузкой.';
          return;
        }
        try {
          await ExportService.share(fresh, exportOrigin);
        } catch (_) {
          _error = 'Не удалось выгрузить файл. Повторите попытку.';
        }
      }
    } on BackendApiException catch (e) {
      _page = null;
      _error = {401, 403}.contains(e.statusCode)
          ? 'Нет доступа к отчёту.'
          : 'Не удалось получить отчёт.';
    } catch (_) {
      _page = null;
      _error = 'Не удалось загрузить отчёт. Проверьте подключение.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _period() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _month ?? DateTime.now(),
      firstDate: DateTime(2),
      lastDate: DateTime(9998, 12, 31),
      helpText: 'Выберите любой день месяца',
      confirmText: 'Выбрать',
      cancelText: 'Отмена',
    );
    if (!mounted || date == null || _busy) return;
    _month = DateTime(date.year, date.month);
    await _load();
  }

  Widget _filters() => Wrap(
    spacing: 8,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final kind in _available)
        ChoiceChip(
          label: Text(kind.label),
          selected: kind == _kind,
          onSelected: _busy
              ? null
              : (_) {
                  if (_kind == kind) return;
                  _kind = kind;
                  _assignee = null;
                  _status = null;
                  _load();
                },
        ),
      OutlinedButton.icon(
        onPressed: _busy ? null : _period,
        icon: const Icon(Icons.calendar_month),
        label: Text(
          _month == null
              ? 'Все месяцы'
              : _month!.toIso8601String().substring(0, 7),
        ),
      ),
      if (_requests)
        DropdownButton<String>(
          value: _status ?? '',
          items: [
            const DropdownMenuItem(value: '', child: Text('Все статусы')),
            for (final entry in requestStatuses.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _busy
              ? null
              : (value) {
                  _status = value == '' ? null : value;
                  _load();
                },
        ),
      if (_region != null)
        InputChip(
          label: Text(_region!.label),
          onDeleted: _busy
              ? null
              : () {
                  _region = null;
                  _load();
                },
        ),
      if (_assignee != null)
        InputChip(
          label: Text(_assignee!.label),
          onDeleted: _busy
              ? null
              : () {
                  _assignee = null;
                  _load();
                },
        ),
      if (_month != null ||
          _status != null ||
          _region != null ||
          _assignee != null)
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  _assignee = null;
                  _region = null;
                  _month = null;
                  _status = null;
                  _load();
                },
          child: const Text('Сбросить фильтры отчёта'),
        ),
    ],
  );

  Widget _row(ReportRow item) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '№ ${item.number} · ${item.name}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (item.address != null) Text(item.address!),
          Text('${item.category} · ${item.description}'),
          if (_requests) ...[
            Text(
              [
                item.statusLabel,
                if (item.critical) 'Критическая',
                if (item.dueAt != null) 'Срок ${_timestamp(item.dueAt!)}',
              ].join(' · '),
            ),
          ] else
            Text(
              [
                '${item.quantity} шт.',
                if (item.serialNumber != null)
                  'Серийный номер ${item.serialNumber}',
                ?item.condition,
              ].join(' · '),
            ),
          Text(
            '${_requests ? "Создана" : "Обновлено"} ${_timestamp(item.recordedAt)}',
          ),
          SelectableText(
            'ID ${item.id}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: Text(item.regionName),
                tooltip: 'Показать только этот регион',
                onPressed: _busy
                    ? null
                    : () {
                        _region = (id: item.regionId, label: item.regionName);
                        _load();
                      },
              ),
              if (_requests &&
                  item.assigneeId != null &&
                  item.assigneeName != null)
                ActionChip(
                  label: Text(item.assigneeName!),
                  tooltip: 'Показать только этого исполнителя',
                  onPressed: _busy
                      ? null
                      : () {
                          _assignee = (
                            id: item.assigneeId!,
                            label: item.assigneeName!,
                          );
                          _load();
                        },
                ),
            ],
          ),
        ],
      ),
    ),
  );

  String _timestamp(DateTime date) =>
      '${date.toUtc().toIso8601String().substring(0, 16).replaceFirst("T", " ")} UTC';

  Widget _export(BuildContext context) => OutlinedButton.icon(
    onPressed: _busy
        ? null
        : () {
            final box = context.findRenderObject()! as RenderBox;
            _load(exportOrigin: box.localToGlobal(Offset.zero) & box.size);
          },
    icon: const Icon(Icons.download),
    label: const Text('XLSX · текущая страница'),
  );

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final offset = page?.query.offset ?? 0;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Отчёты'),
          actions: [
            IconButton(
              onPressed: _busy ? null : () => _load(offset: offset),
              tooltip: 'Обновить',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: ListView(
              key: ValueKey((_kind, offset)),
              padding: const EdgeInsets.all(16),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) Text(_error!),
                if (!widget.session.expired) ...[
                  _filters(),
                  const SizedBox(height: 8),
                  Text(
                    _requests
                        ? 'Месяц создания заявки. Нажмите на регион или исполнителя в строке, чтобы отфильтровать список.'
                        : 'Месяц последнего изменения карточки. Нажмите на регион в строке, чтобы отфильтровать список.',
                  ),
                  if (widget.crewId != null ||
                      widget.departmentId != null ||
                      widget.managementId != null)
                    const Text(
                      'Действует фильтр подразделения с главного экрана.',
                    ),
                  if (page != null) ...[
                    Text(
                      'Период по времени ${page.timezone} · Проверено ${_timestamp(page.checkedAt)}',
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      children: [
                        Text(
                          'На экране ${page.items.length} из ${page.total} · Стр. ${offset ~/ ReportQuery.size + 1}',
                        ),
                        Builder(builder: _export),
                        TextButton(
                          onPressed: _busy || offset == 0
                              ? null
                              : () => _load(offset: offset - ReportQuery.size),
                          child: const Text('Назад'),
                        ),
                        TextButton(
                          onPressed:
                              _busy || offset + ReportQuery.size >= page.total
                              ? null
                              : () => _load(offset: offset + ReportQuery.size),
                          child: const Text('Далее'),
                        ),
                      ],
                    ),
                    if (page.items.isEmpty)
                      const Text('Нет записей по заданным фильтрам'),
                    for (final item in page.items) _row(item),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
