import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_assignment.dart';
import '../../core/models/backend_organization.dart';
import '../../core/models/backend_station.dart';
import '../../core/services/backend_api.dart';
import '../../core/services/backend_route.dart';
import 'assignment_editor.dart';
import 'session.dart';
import 'request_screen.dart';
import 'maintenance_view.dart';
import 'equipment_screen.dart';

class StationEditor extends StatefulWidget {
  const StationEditor({
    super.key,
    required this.session,
    required this.canManage,
    required this.canAssign,
    required this.profile,
    this.station,
  });

  final BackendSession session;
  final bool canManage;
  final bool canAssign;
  final BackendProfile profile;
  final StationSummary? station;

  @override
  State<StationEditor> createState() => _StationEditorState();
}

class _StationEditorState extends State<StationEditor> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();
  final _contact = TextEditingController();
  StationCardData? _card;
  List<RegionOption> _regions = [];
  List<CrewSummary> _crews = [];
  List<AssignmentTarget> _specialists = [];
  String? _regionId;
  String? _crewId;
  String? _specialistId;
  int _crewOffset = 0;
  int _crewTotal = 0;
  bool _busy = false;
  bool _loaded = false;
  String? _error;
  Timer? _timer;

  bool get _creating => widget.station == null;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy && mounted && widget.session.expired) {
        widget.session.clear();
        Navigator.pop(context, false);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final controller in [
      _number,
      _name,
      _address,
      _latitude,
      _longitude,
      _contact,
    ]) {
      controller.dispose();
    }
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
    } on BackendApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = switch (error.statusCode) {
            409 => 'Возможный дубль, изменённая запись или незакрытые работы.',
            422 => 'Проверьте введённые данные.',
            _ => 'Не удалось подтвердить доступ к станции.',
          };
          if (widget.session.expired) _loaded = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = false;
          _error = 'Не удалось получить данные сервера.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _execute(() async {
    final card = _creating
        ? null
        : await widget.session.fetchStationCard(widget.station!.id);
    final regions = widget.canManage
        ? await widget.session.fetchRegions()
        : <RegionOption>[];
    final crews = _creating
        ? await widget.session.fetchCrews(offset: _crewOffset)
        : null;
    if (!mounted) return;
    setState(() {
      _card = card;
      _regions = regions;
      _crews = crews?.items ?? [];
      _crewTotal = crews?.total ?? 0;
      _number.text = card?.number ?? '';
      _name.text = card?.name ?? '';
      _address.text = card?.address ?? '';
      _latitude.text = card?.latitude?.toString() ?? '';
      _longitude.text = card?.longitude?.toString() ?? '';
      _contact.text = card?.managerContact ?? '';
      _regionId = card?.regionId;
      _loaded = true;
    });
  });

  Future<void> _loadCrewPage(int offset) => _execute(() async {
    final page = await widget.session.fetchCrews(offset: offset);
    if (!mounted) return;
    setState(() {
      _crewOffset = offset;
      _crewTotal = page.total;
      _crews = page.items;
      _crewId = null;
      _specialistId = null;
      _specialists = [];
    });
  });

  Future<void> _selectCrew(String? id) => _execute(() async {
    if (id == null) return;
    final specialists = await widget.session.fetchSpecialists(id);
    if (!mounted) return;
    setState(() {
      _crewId = id;
      _specialistId = null;
      _specialists = specialists;
    });
  });

  double? _coordinate(String input, double bound) {
    final value = double.tryParse(input.trim().replaceAll(',', '.'));
    return value != null && value.isFinite && value.abs() <= bound
        ? value
        : null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() ||
        _regionId == null ||
        (_creating && (_crewId == null || _specialistId == null))) {
      setState(
        () => _error = 'Заполните обязательные поля, регион и закрепление.',
      );
      return;
    }
    final fields = StationFormData(
      number: _number.text.trim(),
      name: _name.text.trim(),
      address: _address.text.trim(),
      latitude: _coordinate(_latitude.text, 90)!,
      longitude: _coordinate(_longitude.text, 180)!,
      regionId: _regionId!,
      managerContact: _contact.text.trim().isEmpty
          ? null
          : _contact.text.trim(),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Подтвердите адрес и координаты'),
        content: Text(
          '${fields.address}\n${fields.latitude}, ${fields.longitude}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _execute(() async {
      if (_creating) {
        await widget.session.createStation(fields, _crewId!, _specialistId!);
      } else {
        await widget.session.updateStation(_card!, fields);
      }
      if (mounted) Navigator.pop(context, true);
    });
  }

  Future<void> _route() async {
    final card = _card;
    const route = BackendRoute(String.fromEnvironment('AZS_ROUTE_PROVIDER'));
    final uri = route.destination(card?.latitude, card?.longitude);
    if (uri == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Открыть внешний маршрут?'),
        content: const Text(
          'Картографическому сервису будут переданы координаты станции.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Открыть'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || widget.session.expired) return;
    try {
      if (!await route.open(uri) && mounted) {
        setState(() => _error = 'Не удалось открыть приложение маршрутизации.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Не удалось открыть приложение маршрутизации.');
      }
    }
  }

  Future<void> _archive() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Архивировать АЗС?'),
        content: const Text(
          'История сохранится. Незакрытые работы блокируют архивирование.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Архивировать'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _execute(() async {
      await widget.session.archiveStation(_card!);
      if (mounted) Navigator.pop(context, true);
    });
  }

  Widget _field(
    TextEditingController controller,
    String label,
    int maxLength, {
    bool required = true,
    double? coordinateBound,
  }) => TextFormField(
    controller: controller,
    readOnly: !widget.canManage || _busy,
    maxLength: maxLength,
    keyboardType: coordinateBound == null
        ? null
        : const TextInputType.numberWithOptions(decimal: true, signed: true),
    decoration: InputDecoration(labelText: label, counterText: ''),
    validator: (value) {
      if (coordinateBound != null) {
        return _coordinate(value ?? '', coordinateBound) == null
            ? 'Неверные координаты'
            : null;
      }
      return required && (value ?? '').trim().isEmpty
          ? 'Обязательное поле'
          : null;
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_creating ? 'Новая АЗС' : 'Карточка АЗС')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) Text(_error!),
            if (_loaded)
              Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _field(_number, 'Номер', 80),
                    _field(_name, 'Название', 200),
                    if (!_creating &&
                        widget.profile.permissions.contains('maintenance.read'))
                      MaintenanceView(
                        session: widget.session,
                        profile: widget.profile,
                        stationId: widget.station!.id,
                      ),
                    _field(_address, 'Адрес', 500),
                    _field(_latitude, 'Широта', 32, coordinateBound: 90),
                    _field(_longitude, 'Долгота', 32, coordinateBound: 180),
                    _field(_contact, 'Контакт менеджера', 300, required: false),
                    if (widget.canManage)
                      DropdownButtonFormField<String>(
                        initialValue: _regions.any((r) => r.id == _regionId)
                            ? _regionId
                            : null,
                        decoration: const InputDecoration(labelText: 'Регион'),
                        items: [
                          for (final region in _regions)
                            DropdownMenuItem(
                              value: region.id,
                              child: Text(region.name),
                            ),
                        ],
                        onChanged: _busy
                            ? null
                            : (id) => setState(() => _regionId = id),
                      )
                    else if (_card != null)
                      Text('Регион: ${_card!.regionName}'),
                    if (_creating) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey(_crewOffset),
                        initialValue: _crewId,
                        decoration: const InputDecoration(labelText: 'Бригада'),
                        items: [
                          for (final crew in _crews)
                            DropdownMenuItem(
                              value: crew.id,
                              child: Text(crew.name),
                            ),
                        ],
                        onChanged: _busy ? null : _selectCrew,
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TextButton(
                            onPressed: !_busy && _crewOffset > 0
                                ? () => _loadCrewPage(_crewOffset - 50)
                                : null,
                            child: const Text('Назад'),
                          ),
                          TextButton(
                            onPressed: !_busy && _crewOffset + 50 < _crewTotal
                                ? () => _loadCrewPage(_crewOffset + 50)
                                : null,
                            child: const Text('Далее'),
                          ),
                        ],
                      ),
                      DropdownButtonFormField<String>(
                        key: ValueKey(_crewId),
                        initialValue: _specialistId,
                        decoration: const InputDecoration(
                          labelText: 'Ответственный специалист',
                        ),
                        items: [
                          for (final specialist in _specialists)
                            DropdownMenuItem(
                              value: specialist.id,
                              child: Text(specialist.name),
                            ),
                        ],
                        onChanged: _busy
                            ? null
                            : (id) => setState(() => _specialistId = id),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (!_creating &&
                        const BackendRoute(
                          String.fromEnvironment('AZS_ROUTE_PROVIDER'),
                        ).enabled &&
                        _card?.latitude != null &&
                        _card?.longitude != null)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _route,
                        icon: const Icon(Icons.directions),
                        label: const Text('Маршрут'),
                      ),
                    if (widget.canManage)
                      FilledButton(
                        onPressed: _busy ? null : _save,
                        child: const Text('Сохранить'),
                      ),
                    if (!_creating &&
                        widget.profile.permissions.contains('equipment.read'))
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => EquipmentScreen(
                                    session: widget.session,
                                    station: widget.station!,
                                    profile: widget.profile,
                                  ),
                                ),
                              ),
                        icon: const Icon(
                          Icons.precision_manufacturing_outlined,
                        ),
                        label: const Text('Оборудование'),
                      ),
                    if (!_creating &&
                        widget.profile.permissions.contains('request.read'))
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => RequestScreen(
                                    session: widget.session,
                                    station: widget.station!,
                                    role: widget.profile.role,
                                    canCreate: widget.profile.permissions
                                        .contains('request.create'),
                                    canAct: widget.profile.permissions.contains(
                                      'request.act',
                                    ),
                                  ),
                                ),
                              ),
                        child: const Text('Заявки'),
                      ),
                    if (!_creating && widget.canAssign)
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute<bool>(
                                    builder: (_) => AssignmentEditor(
                                      session: widget.session,
                                      station: widget.station!,
                                    ),
                                  ),
                                );
                                if (mounted) await _load();
                              },
                        child: const Text('Закрепление и история'),
                      ),
                    if (!_creating && widget.canManage)
                      TextButton(
                        onPressed: _busy ? null : _archive,
                        child: const Text('Архивировать'),
                      ),
                    if (!_creating && widget.canManage)
                      OutlinedButton(
                        onPressed: _busy ? null : _load,
                        child: const Text('Обновить'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
