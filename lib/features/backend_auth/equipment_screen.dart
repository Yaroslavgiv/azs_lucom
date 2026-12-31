import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_equipment.dart';
import '../../core/models/backend_maintenance.dart';
import '../../core/models/backend_organization.dart';
import '../../core/services/backend_api.dart';
import 'request_screen.dart' show newRequestCommandId;
import 'session.dart';

enum _Mode { list, history, card, event }

enum _Picker {
  category('Категория'),
  request('Заявка'),
  maintenance('Выполненное ТО');

  const _Picker(this.label);
  final String label;
}

typedef _Choice = ({String id, String label});

String _localTime(DateTime value) {
  final date = value.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(date.day)}.${pad(date.month)}.${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}

class EquipmentScreen extends StatefulWidget {
  const EquipmentScreen({
    super.key,
    required this.session,
    required this.station,
    required this.profile,
  });

  final BackendSession session;
  final StationSummary station;
  final BackendProfile profile;

  @override
  State<EquipmentScreen> createState() => _EquipmentScreenState();
}

class _EquipmentScreenState extends State<EquipmentScreen> {
  final _form = GlobalKey<FormState>();
  final _model = TextEditingController();
  final _quantity = TextEditingController();
  final _serial = TextEditingController();
  final _condition = TextEditingController();
  final _note = TextEditingController();
  final _links = <_Picker, _Choice>{};
  final _scroll = ScrollController();

  _Mode _mode = _Mode.list;
  _Picker? _picker;
  EquipmentRecord? _selected;
  EquipmentEventType _event = EquipmentEventType.fault;
  String? _draftId;
  ResultPage<EquipmentRecord>? _items;
  ResultPage<EquipmentEvent>? _events;
  ResultPage<_Choice>? _choices;
  int _listOffset = 0;
  int _historyOffset = 0;
  int _pickerOffset = 0;
  bool _busy = false;
  String? _error;
  Timer? _timer;

  String get _station => widget.station.id;
  bool get _write =>
      widget.profile.role == 'specialist' &&
      widget.profile.permissions.contains('equipment.write');

  @override
  void initState() {
    super.initState();
    _list();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && !_busy && widget.session.expired) {
        widget.session.clear();
        Navigator.pop(context);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final field in [_model, _quantity, _serial, _condition, _note]) {
      field.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _execute(Future<void> Function() action) async {
    if (_busy) return;
    _top();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on BackendApiException catch (error) {
      if ({401, 403, 404}.contains(error.statusCode)) {
        _items = null;
        _events = null;
        _choices = null;
        _picker = null;
        _selected = null;
        _mode = _Mode.list;
      }
      _error = switch (error.statusCode) {
        409 =>
          'Карточка, категория или связанная запись изменилась. Обновите список.',
        422 => 'Проверьте поля и выбранные связи.',
        401 || 403 || 404 => 'Нет доступа к оборудованию или связанной записи.',
        _ => 'Сервер не подтвердил операцию. Повторите попытку.',
      };
    } catch (_) {
      _error = 'Нет ответа сервера. Проверьте подключение и повторите попытку.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _list([int? offset]) => _execute(() async {
    final target = offset ?? _listOffset;
    final page = await widget.session.fetchEquipment(_station, target);
    _listOffset = target;
    _items = page;
    _mode = _Mode.list;
    _selected = null;
    _events = null;
  });

  Future<void> _history(EquipmentRecord? item, [int offset = 0]) =>
      _execute(() async {
        _events = await widget.session.fetchEquipmentHistory(
          _station,
          offset,
          equipmentId: item?.id,
        );
        _historyOffset = offset;
        _selected = item;
        _mode = _Mode.history;
      });

  void _start(_Mode mode, EquipmentRecord? item) {
    _top();
    setState(() {
      _mode = mode;
      _selected = item;
      _error = null;
      // Preserve the same command ID across online retries while this form is open.
      _draftId = newRequestCommandId();
      _event = EquipmentEventType.fault;
      _links.clear();
      if (item != null) {
        _links[_Picker.category] = (
          id: item.fields.categoryId,
          label: item.categoryName,
        );
      }
      _model.text = item?.fields.model ?? '';
      _quantity.text = item?.fields.quantity.toString() ?? '1';
      _serial.text = item?.fields.serialNumber ?? '';
      _condition.text = item?.fields.condition ?? '';
      _note.clear();
    });
  }

  Future<void> _pick(_Picker picker, [int offset = 0]) => _execute(() async {
    final session = widget.session;
    switch (picker) {
      case _Picker.category:
        final page = await session.fetchEquipmentCategories(offset);
        _choices = ResultPage([
          for (final category in page.items)
            if (category.active) (id: category.id, label: category.name),
        ], page.total);
      case _Picker.request:
        final page = await session.fetchRequests(_station, offset);
        _choices = ResultPage([
          for (final request in page.items)
            (
              id: request.id,
              label: '${request.statusLabel} · ${request.description}',
            ),
        ], page.total);
      case _Picker.maintenance:
        final page = await session.fetchMaintenance(
          MaintenanceQuery(
            stationId: _station,
            status: MaintenanceStatus.completed,
            offset: offset,
          ),
        );
        _choices = ResultPage([
          for (final cycle in page.items)
            (
              id: cycle.id,
              label:
                  'ТО за ${cycle.period.month.toString().padLeft(2, '0')}.${cycle.period.year}',
            ),
        ], page.total);
    }
    _picker = picker;
    _pickerOffset = offset;
  });

  Future<void> _save() async {
    if (!_write || !_form.currentState!.validate()) return;
    final category = _links[_Picker.category];
    if (_mode == _Mode.card && category == null) {
      setState(() => _error = 'Выберите категорию оборудования.');
      return;
    }
    String? optional(String value) =>
        value.trim().isEmpty ? null : value.trim();
    await _execute(() async {
      final item = _selected;
      if (_mode == _Mode.card) {
        await widget.session.saveEquipment(
          _station,
          item?.id ?? _draftId!,
          EquipmentFields(
            categoryId: category!.id,
            model: _model.text.trim(),
            quantity: int.parse(_quantity.text.trim()),
            serialNumber: optional(_serial.text),
            condition: optional(_condition.text),
          ),
          expectedVersion: item?.version,
        );
      } else {
        await widget.session.addEquipmentEvent(
          _station,
          item!.id,
          EquipmentEventInput(
            id: _draftId!,
            type: _event,
            note: _note.text.trim(),
            requestId: _links[_Picker.request]?.id,
            maintenanceId: _links[_Picker.maintenance]?.id,
          ),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Сохранено на сервере')));
      // Do not leave a submitted draft on screen if the following read fails.
      if (_mode == _Mode.event) {
        _mode = _Mode.history;
        _events = null;
        _historyOffset = 0;
        _events = await widget.session.fetchEquipmentHistory(
          _station,
          0,
          equipmentId: item!.id,
        );
      } else {
        _mode = _Mode.list;
        _items = null;
        if (item == null) _listOffset = 0;
        _items = await widget.session.fetchEquipment(_station, _listOffset);
      }
    });
  }

  Widget _paging(int offset, int total, ValueChanged<int> load) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    alignment: WrapAlignment.spaceBetween,
    children: [
      TextButton(
        onPressed: _busy || offset == 0 ? null : () => load(offset - 50),
        child: const Text('Назад'),
      ),
      Text('Стр. ${offset ~/ 50 + 1}'),
      TextButton(
        onPressed: _busy || offset + 50 >= total
            ? null
            : () => load(offset + 50),
        child: const Text('Далее'),
      ),
    ],
  );

  Widget _link(_Picker type) => Row(
    children: [
      Expanded(
        child: OutlinedButton(
          onPressed: _busy ? null : () => _pick(type),
          child: Text(
            _links[type]?.label ?? 'Выбрать · ${type.label}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
      if (_links.containsKey(type) && type != _Picker.category)
        IconButton(
          tooltip: 'Убрать связь',
          icon: const Icon(Icons.link_off),
          onPressed: _busy ? null : () => setState(() => _links.remove(type)),
        ),
    ],
  );

  Widget _editor() => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_mode == _Mode.card) ...[
          _link(_Picker.category),
          TextFormField(
            controller: _model,
            maxLength: 250,
            decoration: const InputDecoration(
              labelText: 'Наименование или модель',
            ),
            validator: (value) =>
                value!.trim().isEmpty ? 'Укажите модель' : null,
          ),
          TextFormField(
            controller: _quantity,
            maxLength: 10,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Количество'),
            validator: (value) {
              final number = int.tryParse(value!.trim(), radix: 10);
              return number == null || number < 1 || number > 2147483647
                  ? 'Введите целое число от 1 до 2147483647'
                  : null;
            },
          ),
          TextFormField(
            controller: _serial,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: 'Серийный номер (необязательно)',
            ),
          ),
          TextFormField(
            controller: _condition,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Состояние (необязательно)',
            ),
          ),
        ] else ...[
          DropdownButtonFormField<EquipmentEventType>(
            initialValue: _event,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Событие'),
            items: [
              for (final type in EquipmentEventType.values)
                if (type != EquipmentEventType.change)
                  DropdownMenuItem(value: type, child: Text(type.label)),
            ],
            onChanged: _busy ? null : (type) => setState(() => _event = type!),
          ),
          TextFormField(
            controller: _note,
            maxLength: 2000,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Описание события'),
            validator: (value) =>
                value!.trim().isEmpty ? 'Опишите событие' : null,
          ),
          const Text('Связанные работы (необязательно)'),
          if (widget.profile.permissions.contains('request.read'))
            _link(_Picker.request),
          if (widget.profile.permissions.contains('maintenance.read'))
            _link(_Picker.maintenance),
        ],
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('Сохранить'),
        ),
        TextButton(
          onPressed: _busy ? null : _list,
          child: const Text('Отмена'),
        ),
      ],
    ),
  );

  Widget _record(EquipmentRecord item) {
    final fields = item.fields;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(fields.model, style: Theme.of(context).textTheme.titleMedium),
            Text('${item.categoryName} · ${fields.quantity} шт.'),
            if (fields.serialNumber != null)
              Text('Серийный номер: ${fields.serialNumber}'),
            if (fields.condition != null)
              Text('Состояние: ${fields.condition}'),
            Text('Обновлено ${_localTime(item.updatedAt)}'),
            Wrap(
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _history(item),
                  child: const Text('История'),
                ),
                if (_write) ...[
                  TextButton(
                    onPressed: _busy ? null : () => _start(_Mode.card, item),
                    child: const Text('Изменить'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _start(_Mode.event, item),
                    child: const Text('Добавить событие'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(EquipmentEvent event) {
    const labels = {
      'category_name': 'Категория',
      'model': 'Модель',
      'quantity': 'Количество',
      'serial_number': 'Серийный номер',
      'condition': 'Состояние',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${event.equipmentModel ?? 'Оборудование'} · ${event.type.label}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '${_localTime(event.occurredAt)} · ${event.actorName ?? 'Система'}',
            ),
            if (event.note != null) Text(event.note!),
            for (final field in labels.entries)
              if (event.before?[field.key] != event.after?[field.key])
                Text(
                  '${field.value}: ${event.before?[field.key] ?? '—'} → ${event.after?[field.key] ?? '—'}',
                ),
            if (event.requestId != null) Text('Заявка: ${event.requestId}'),
            if (event.maintenanceId != null) Text('ТО: ${event.maintenanceId}'),
          ],
        ),
      ),
    );
  }

  List<Widget> _content() {
    final picker = _picker;
    if (picker != null) {
      final page = _choices!;
      return [
        Text(picker.label, style: Theme.of(context).textTheme.titleMedium),
        TextButton(
          onPressed: _busy ? null : () => setState(() => _picker = null),
          child: const Text('К форме'),
        ),
        if (page.items.isEmpty)
          Text(
            picker == _Picker.category
                ? 'Нет категорий оборудования. Администратор может добавить их в справочнике с типом equipment.'
                : 'Нет доступных записей',
          ),
        for (final choice in page.items)
          ListTile(
            title: Text(
              choice.label,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: _busy
                ? null
                : () => setState(() {
                    _links[picker] = choice;
                    _picker = null;
                  }),
          ),
        if (_pickerOffset > 0 || page.total > 50)
          _paging(_pickerOffset, page.total, (offset) => _pick(picker, offset)),
      ];
    }
    if (_mode == _Mode.card || _mode == _Mode.event) {
      return [
        Text(
          _selected?.fields.model ?? 'Новое оборудование',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        AbsorbPointer(absorbing: _busy, child: _editor()),
      ];
    }
    if (_mode == _Mode.history) {
      final page = _events;
      return [
        OutlinedButton(
          onPressed: _busy ? null : _list,
          child: const Text('К оборудованию'),
        ),
        Text(
          _selected?.fields.model ?? 'История по АЗС',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (page != null) ...[
          if (page.items.isEmpty) const Text('Событий пока нет'),
          for (final event in page.items) _entry(event),
          if (_historyOffset > 0 || page.total > 50)
            _paging(
              _historyOffset,
              page.total,
              (offset) => _history(_selected, offset),
            ),
        ],
      ];
    }
    final page = _items;
    return [
      Wrap(
        spacing: 8,
        children: [
          if (_write && page != null)
            FilledButton(
              onPressed: _busy ? null : () => _start(_Mode.card, null),
              child: const Text('Добавить оборудование'),
            ),
          OutlinedButton(
            onPressed: _busy ? null : () => _history(null),
            child: const Text('История по АЗС'),
          ),
        ],
      ),
      if (page != null) ...[
        Text('Карточек: ${page.total}'),
        if (page.items.isEmpty) const Text('Оборудование пока не добавлено'),
        for (final item in page.items) _record(item),
        if (_listOffset > 0 || page.total > 50)
          _paging(_listOffset, page.total, _list),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text('Оборудование · № ${widget.station.number}'),
        actions: [
          if (_mode == _Mode.list || _mode == _Mode.history)
            IconButton(
              tooltip: 'Обновить',
              icon: const Icon(Icons.refresh),
              onPressed: _busy
                  ? null
                  : () => _mode == _Mode.list
                        ? _list()
                        : _history(_selected, _historyOffset),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              if (!widget.session.expired) ..._content(),
            ],
          ),
        ),
      ),
    ),
  );
}
