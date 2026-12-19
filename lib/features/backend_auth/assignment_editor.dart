import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_assignment.dart';
import '../../core/models/backend_organization.dart';
import '../../core/services/backend_api.dart';
import 'session.dart';

class AssignmentEditor extends StatefulWidget {
  const AssignmentEditor({
    super.key,
    required this.session,
    required this.station,
  });
  final BackendSession session;
  final StationSummary station;

  @override
  State<AssignmentEditor> createState() => _AssignmentEditorState();
}

class _AssignmentEditorState extends State<AssignmentEditor> {
  AssignmentRecord? _current;
  List<AssignmentRecord> _history = [];
  List<CrewSummary> _crews = [];
  List<AssignmentTarget> _specialists = [];
  String? _crewId;
  String? _specialistId;
  int _offset = 0;
  int _crewTotal = 0;
  bool _busy = false;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy && widget.session.expired && mounted) {
        widget.session.clear();
        Navigator.pop(context, false);
      }
    });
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
    } on BackendApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.statusCode == 409
              ? 'Закрепление изменилось или имеются незакрытые работы. Обновите данные.'
              : 'Доступ к закреплению не подтверждён.';
          _current = null;
          _history = [];
          _crews = [];
          _specialists = [];
          _crewId = null;
          _specialistId = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Не удалось получить данные сервера.';
          _current = null;
          _history = [];
          _crews = [];
          _specialists = [];
          _crewId = null;
          _specialistId = null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _execute(() async {
    final current = await widget.session.fetchAssignment(widget.station.id);
    final history = await widget.session.fetchAssignmentHistory(
      widget.station.id,
    );
    final crews = await widget.session.fetchCrews(offset: _offset);
    if (!mounted) return;
    setState(() {
      _current = current;
      _history = history;
      _crews = crews.items;
      _crewTotal = crews.total;
      _crewId = null;
      _specialistId = null;
      _specialists = [];
    });
  });

  Future<void> _selectCrew(String? crewId) => _execute(() async {
    if (crewId == null) return;
    final specialists = await widget.session.fetchSpecialists(crewId);
    if (!mounted) return;
    setState(() {
      _crewId = crewId;
      _specialistId = null;
      _specialists = specialists;
    });
  });

  Future<void> _save() async {
    final current = _current;
    final crew = _crewId;
    final specialist = _specialistId;
    if (current == null || crew == null || specialist == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Изменить закрепление?'),
        content: const Text(
          'Прежнее закрепление останется в истории. Открытые работы блокируют перевод.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Подтвердить'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    await _execute(() async {
      await widget.session.transferAssignment(
        widget.station.id,
        current.id,
        crew,
        specialist,
      );
      if (mounted) Navigator.pop(context, true);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text('Закрепление АЗС ${widget.station.number}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (!_busy)
            TextButton(onPressed: _load, child: const Text('Обновить')),
          if (_current != null) ...[
            Text(
              'Текущая бригада: ${_current!.crewName} / ${_current!.specialistName ?? "Не назначен"}',
            ),
            DropdownButtonFormField<String>(
              key: ValueKey("crew-$_offset-$_crewId"),
              initialValue: _crewId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Новая бригада'),
              items: [
                for (final crew in _crews)
                  DropdownMenuItem(
                    value: crew.id,
                    child: Text('${crew.department} / ${crew.name}'),
                  ),
              ],
              onChanged: _busy ? null : _selectCrew,
            ),
            Row(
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
                  onPressed: !_busy && _offset + 50 < _crewTotal
                      ? () {
                          _offset += 50;
                          _load();
                        }
                      : null,
                  child: const Text('Далее'),
                ),
              ],
            ),
            DropdownButtonFormField<String>(
              key: ValueKey(_crewId),
              initialValue: _specialistId,
              isExpanded: true,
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
                  : (value) => setState(() => _specialistId = value),
            ),
            FilledButton(
              onPressed: _busy || _crewId == null || _specialistId == null
                  ? null
                  : _save,
              child: const Text('Изменить закрепление'),
            ),
            const Divider(),
            Text(
              'История: ${_history.length}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final record in _history)
              ListTile(
                title: Text(
                  '${record.crewName} / ${record.specialistName ?? "Не назначен"}',
                ),
                subtitle: Text(
                  '${record.startsAt.toLocal()} — ${record.endsAt?.toLocal() ?? "по настоящее время"}',
                ),
              ),
          ],
        ],
      ),
    ),
  );
}
