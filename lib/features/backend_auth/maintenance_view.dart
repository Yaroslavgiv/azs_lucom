import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_maintenance.dart';
import '../../core/services/backend_api.dart';
import '../../core/services/backend_maintenance_export.dart';
import 'session.dart';
import '../../core/services/backend_outbox.dart';

String _two(int value) => value.toString().padLeft(2, '0');
String _month(DateTime date) => '${_two(date.month)}.${date.year}';
String _timestamp(DateTime date) {
  final local = date.toLocal();
  return '${_two(local.day)}.${_month(local)} ${_two(local.hour)}:${_two(local.minute)}';
}

/// With a station ID this is the current cycle inline in the station card.
/// Otherwise it is the paginated, server-filtered journal.
class MaintenanceView extends StatefulWidget {
  const MaintenanceView({
    super.key,
    required this.session,
    required this.profile,
    this.stationId,
    this.managementId,
    this.departmentId,
    this.crewId,
  });

  final BackendSession session;
  final BackendProfile profile;
  final String? stationId;
  final String? managementId;
  final String? departmentId;
  final String? crewId;

  @override
  State<MaintenanceView> createState() => _MaintenanceViewState();
}

class _MaintenanceViewState extends State<MaintenanceView> {
  MaintenancePage? _page;
  DateTime? _updated;
  MaintenanceStatus? _status;
  DateTime? _period;
  ({String id, String label})? _region;
  ({String id, String label})? _assignee;
  int _offset = 0;
  bool _busy = false;
  bool _submitting = false;
  String? _pending;
  String? _error;
  Timer? _timer;

  bool get _inline => widget.stationId != null;
  bool get _manager => widget.profile.role == 'manager';
  MaintenanceQuery get _query => MaintenanceQuery(
    stationId: widget.stationId,
    managementId: widget.managementId,
    departmentId: widget.departmentId,
    crewId: widget.crewId,
    regionId: _region?.id,
    assigneeId: _assignee?.id,
    month: _period,
    status: _status,
    offset: _offset,
    limit: _inline ? 1 : MaintenanceQuery.pageSize,
  );

  @override
  void initState() {
    super.initState();
    _load();
    // The station editor has its own session guard.
    if (!_inline) {
      _timer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!_busy && mounted && widget.session.expired) {
          widget.session.clear();
          Navigator.pop(context);
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _execute(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on CompletionPending {
      _error =
          'Отметка сохранена на устройстве и ждёт подтверждения сервера. Обновите журнал после подключения.';
    } on BackendApiException catch (error) {
      _page = null;
      _error = error.statusCode == 409
          ? 'Период закрыт или запись изменилась. Обновите данные.'
          : 'Не удалось подтвердить доступ к ТО.';
    } catch (_) {
      if (widget.session.expired) _page = null;
      _error = _submitting
          ? 'Сервер не подтвердил выполнение ТО. Проверьте запись после подключения.'
          : 'Не удалось получить данные ТО. Проверьте подключение.';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _submitting = false;
        });
      }
    }
  }

  Future<void> _fetch() async {
    _page = await widget.session.fetchMaintenance(_query);
    _updated = DateTime.now();
    _pending = null;
  }

  Future<void> _load({int offset = 0}) => _execute(() async {
    _page = null;
    _offset = offset;
    await _fetch();
  });

  Future<void> _complete(MaintenanceCycle cycle) => _execute(() async {
    _submitting = true;
    late final MaintenanceCycle result;
    try {
      result = await widget.session.completeMaintenance(cycle);
    } on CompletionPending {
      _pending = cycle.id;
      rethrow;
    }
    if (!mounted) return;
    if (result.id != cycle.id || result.status != MaintenanceStatus.completed) {
      _page = null;
      _error = 'Выполнение ТО не подтверждено. Обновите данные.';
      return;
    }
    _submitting = false;
    final page = _page!;
    if (_status == MaintenanceStatus.pending) {
      if (page.items.length == 1 && _offset > 0) {
        _offset -= MaintenanceQuery.pageSize;
      }
      _page = null;
      await _fetch();
    } else {
      _page = MaintenancePage(
        [for (final item in page.items) item.id == cycle.id ? result : item],
        page.total,
        page.currentMonth,
        localConflicts: page.localConflicts,
      );
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ТО выполнено · АЗС № ${result.stationNumber}')),
      );
    }
  });

  Future<void> _export(Rect origin) => _execute(() async {
    final visible = _page!;
    final profile = await widget.session.refreshProfile();
    if (!mounted) return;
    if (profile.role != 'manager' ||
        profile.id != widget.profile.id ||
        !profile.permissions.contains('maintenance.read')) {
      widget.session.clear();
      throw const BackendApiException(403);
    }
    await _fetch();
    if (!mounted || widget.session.expired) return;
    if (!MaintenanceExportService.unchanged(visible, _page!)) {
      _error =
          'Данные изменились. Проверьте обновлённую страницу перед выгрузкой.';
      return;
    }
    try {
      final bytes = MaintenanceExportService.encode(
        query: _query,
        page: _page!,
        checkedAt: _updated!,
      );
      await MaintenanceExportService.share(bytes, origin);
    } catch (_) {
      _error = 'Не удалось выгрузить файл ТО.xlsx.';
    }
  });

  Widget _filters(DateTime current) {
    final month = _period ?? current;
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: 'Предыдущий месяц',
          icon: const Icon(Icons.chevron_left),
          onPressed: _busy || month.year == 1 && month.month == 1
              ? null
              : () {
                  _period = DateUtils.addMonthsToMonthDate(month, -1);
                  _load();
                },
        ),
        ChoiceChip(
          label: Text(_month(month)),
          selected: _period != null,
          onSelected: _busy
              ? null
              : (enabled) {
                  _period = enabled ? month : null;
                  _load();
                },
        ),
        IconButton(
          tooltip: 'Следующий месяц',
          icon: const Icon(Icons.chevron_right),
          onPressed: _busy || !month.isBefore(current)
              ? null
              : () {
                  _period = DateUtils.addMonthsToMonthDate(month, 1);
                  _load();
                },
        ),
        ChoiceChip(
          label: const Text('Все месяцы'),
          selected: _period == null,
          onSelected: _busy
              ? null
              : (_) {
                  _period = null;
                  _load();
                },
        ),
        for (final status in MaintenanceStatus.values)
          FilterChip(
            label: Text(status.label),
            selected: _status == status,
            onSelected: _busy
                ? null
                : (enabled) {
                    _status = enabled ? status : null;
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
      ],
    );
  }

  Widget _entry(MaintenanceCycle row, DateTime current) {
    final local = _pending == row.id ? false : _page?.localConflicts[row.id];
    final completed = row.completedAt;
    final region = row.regionName;
    final assignee = row.assigneeName;
    final title = _inline
        ? 'ТО'
        : 'АЗС № ${row.stationNumber} · ${row.stationName}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$title · ${_month(row.period)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(row.status.label),
            if (local != null)
              Text(
                local
                    ? 'Конфликт отметки на устройстве. Требуется проверка.'
                    : 'Отметка ожидает подтверждения сервера.',
              ),
            if (completed != null)
              Text([_timestamp(completed), ?row.completedByName].join(' · ')),
            if (row.assigneeId == null)
              const Text('Нет назначенного специалиста'),
            if (!_inline && _manager)
              Wrap(
                spacing: 8,
                children: [
                  if (region != null && row.regionId != null)
                    ActionChip(
                      avatar: const Icon(Icons.place_outlined),
                      label: Text(region),
                      tooltip: 'Только этот регион',
                      onPressed: _busy
                          ? null
                          : () {
                              _region = (id: row.regionId!, label: region);
                              _load();
                            },
                    ),
                  if (assignee != null && row.assigneeId != null)
                    ActionChip(
                      avatar: const Icon(Icons.person_outline),
                      label: Text(assignee),
                      tooltip: 'Только этот исполнитель',
                      onPressed: _busy
                          ? null
                          : () {
                              _assignee = (
                                id: row.assigneeId!,
                                label: assignee,
                              );
                              _load();
                            },
                    ),
                ],
              ),
            if (widget.profile.role == 'specialist' &&
                widget.profile.permissions.contains('maintenance.complete') &&
                local == null &&
                row.canComplete &&
                row.status == MaintenanceStatus.pending &&
                row.period == current)
              FilledButton.icon(
                onPressed: _busy ? null : () => _complete(row),
                icon: const Icon(Icons.check),
                label: const Text('Отметить ТО выполненным'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pagination(MaintenancePage page) {
    const size = MaintenanceQuery.pageSize;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          onPressed: _busy || _offset == 0
              ? null
              : () => _load(offset: _offset - size),
          child: const Text('Назад'),
        ),
        Text('Стр. ${_offset ~/ size + 1}'),
        TextButton(
          onPressed: _busy || _offset + page.items.length >= page.total
              ? null
              : () => _load(offset: _offset + size),
          child: const Text('Далее'),
        ),
      ],
    );
  }

  Widget _exportButton(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.download),
    label: const Text('XLSX этой страницы'),
    onPressed: _busy
        ? null
        : () {
            final box = context.findRenderObject()! as RenderBox;
            _export(box.localToGlobal(Offset.zero) & box.size);
          },
  );

  Widget _station(MaintenancePage? page) {
    final latest = page?.items.firstOrNull;
    final hasCurrent =
        page != null && latest != null && latest.period == page.currentMonth;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (hasCurrent)
          _entry(latest, page.currentMonth)
        else if (page != null)
          const Text('Цикл ТО за текущий месяц пока не создан.'),
        if (!_busy &&
            (!hasCurrent || _pending != null || page.localConflicts.isNotEmpty))
          TextButton(onPressed: _load, child: const Text('Обновить ТО')),
      ],
    );
  }

  Widget _journal(MaintenancePage? page) => Scaffold(
    appBar: AppBar(
      title: const Text('Журнал ТО'),
      actions: [
        IconButton(
          tooltip: 'Обновить ТО',
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : () => _load(offset: _offset),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) Text(_error!),
            if (page != null) ...[
              if (widget.managementId != null ||
                  widget.departmentId != null ||
                  widget.crewId != null)
                const Text('Применён фильтр подразделения из списка АЗС'),
              _filters(page.currentMonth),
              Text(
                'По фильтрам: ${page.total} · Обновлено ${_timestamp(_updated!)}',
              ),
              if (_manager) Builder(builder: _exportButton),
              if (page.items.isEmpty)
                const Text('Нет записей по выбранным фильтрам'),
              for (final row in page.items) _entry(row, page.currentMonth),
              if (_offset > 0 || page.total > page.items.length)
                _pagination(page),
            ],
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_submitting,
    child: _inline ? _station(_page) : _journal(_page),
  );
}
