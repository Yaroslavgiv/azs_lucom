import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_administration.dart';
import '../../core/models/backend_organization.dart';
import '../../core/services/backend_api.dart';
import 'session.dart';
import 'contract_screen.dart';

class AdministrationScreen extends StatefulWidget {
  const AdministrationScreen({
    super.key,
    required this.session,
    required this.profile,
  });
  final BackendSession session;
  final BackendProfile profile;

  @override
  State<AdministrationScreen> createState() => _AdministrationScreenState();
}

class _AdministrationScreenState extends State<AdministrationScreen> {
  ResultPage<AdminUser>? _users;
  ResultPage<ReferenceEntry>? _references;
  int _userOffset = 0;
  int _referenceOffset = 0;
  bool _busy = false;
  String? _error;
  Timer? _timer;

  bool get _manageUsers => widget.profile.permissions.contains('user.manage');
  bool get _manageReferences =>
      widget.profile.permissions.contains('reference.manage');

  @override
  void initState() {
    super.initState();
    _execute(() async {});
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy && widget.session.expired && mounted) {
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

  Future<void> _execute(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _users = null;
      _references = null;
    });
    try {
      await action();
      final users = _manageUsers
          ? await widget.session.fetchUsers(offset: _userOffset)
          : null;
      final references = await widget.session.fetchReferences(
        offset: _referenceOffset,
      );
      if (mounted) {
        setState(() {
          _users = users;
          _references = references;
        });
      }
    } on BackendApiException catch (error) {
      if (mounted) {
        setState(
          () => _error = error.statusCode == 409
              ? 'Запись изменилась или действие запрещено текущим состоянием. Обновите список.'
              : 'Доступ к данным не подтверждён.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Не удалось получить данные сервера.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editUser(AdminUser user) async {
    var role = user.role;
    var status = user.status;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(user.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Роль'),
                items: [
                  for (final entry in _roles.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
                onChanged: (value) => update(() => role = value!),
              ),
              DropdownButtonFormField<String>(
                initialValue: status,
                decoration: const InputDecoration(labelText: 'Статус доступа'),
                items: [
                  for (final entry in _states.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
                onChanged: (value) => update(() => status = value!),
              ),
            ],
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
      ),
    );
    if (result != true || !mounted) return;
    await _execute(() async {
      await widget.session.updateUser(user, role, status);
    });
  }

  Future<void> _editReference([ReferenceEntry? entry]) async {
    final kind = TextEditingController(text: entry?.kind);
    final code = TextEditingController(text: entry?.code);
    final name = TextEditingController(text: entry?.name);
    final form = GlobalKey<FormState>();
    String? requiredValue(String? value) =>
        (value ?? '').trim().isEmpty ? 'Заполните поле' : null;
    try {
      final result = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(entry == null ? 'Добавить значение' : 'Новая редакция'),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (entry == null) ...[
                  TextFormField(
                    controller: kind,
                    decoration: const InputDecoration(
                      labelText: 'Тип (код)',
                      helperText: 'Для оборудования укажите equipment',
                      helperMaxLines: 2,
                    ),
                    validator: requiredValue,
                  ),
                  TextFormField(
                    controller: code,
                    decoration: const InputDecoration(labelText: 'Код'),
                    validator: requiredValue,
                  ),
                ],
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Название'),
                  validator: requiredValue,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(context, true);
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      );
      if (result != true || !mounted) return;
      await _execute(() async {
        if (entry == null) {
          await widget.session.createReference(
            kind.text.trim(),
            code.text.trim(),
            name.text.trim(),
          );
        } else {
          await widget.session.reviseReference(entry, name.text.trim());
        }
      });
    } finally {
      kind.dispose();
      code.dispose();
      name.dispose();
    }
  }

  Future<void> _archive(ReferenceEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Архивировать значение?'),
        content: Text(entry.name),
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
      await widget.session.archiveReference(entry);
    });
  }

  static const _roles = {
    'specialist': 'Специалист',
    'manager': 'Руководитель',
    'admin': 'Администратор',
  };
  static const _states = {
    'pending': 'Ожидает',
    'approved': 'Разрешён',
    'rejected': 'Отклонён',
    'disabled': 'Заблокирован',
  };
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(_manageUsers ? 'Администрирование' : 'Справочники'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (!_busy)
            TextButton(
              onPressed: () => _execute(() async {}),
              child: const Text('Обновить'),
            ),
          if (_users case final users?) ...[
            Text(
              'Пользователи: ${users.total}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final user in users.items)
              ListTile(
                title: Text(user.name),
                subtitle: Text(
                  '${_roles[user.role]} · ${_states[user.status]}',
                ),
                onTap: user.id == widget.profile.id
                    ? null
                    : () => _editUser(user),
              ),
            _pages(_userOffset, users.total, (offset) {
              _userOffset = offset;
              _execute(() async {});
            }),
            const Divider(),
          ],
          if (_references case final references?) ...[
            Text(
              'Справочники: ${references.total}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_manageReferences)
              FilledButton(
                onPressed: () => _editReference(),
                child: const Text('Добавить значение'),
              ),
            for (final entry in references.items)
              ListTile(
                title: Text(entry.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${entry.kind} / ${entry.code} · ред. ${entry.revision}',
                    ),
                    if (_manageReferences && entry.kind == 'request_category')
                      TextButton.icon(
                        icon: const Icon(Icons.schedule),
                        label: const Text('Договорные сроки'),
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ContractScreen(
                                session: widget.session,
                                category: entry,
                              ),
                            ),
                          );
                          if (mounted) await _execute(() async {});
                        },
                      ),
                  ],
                ),
                onTap: _manageReferences ? () => _editReference(entry) : null,
                trailing: _manageReferences
                    ? IconButton(
                        icon: const Icon(Icons.archive_outlined),
                        tooltip: 'Архивировать',
                        onPressed: () => _archive(entry),
                      )
                    : null,
              ),
            _pages(_referenceOffset, references.total, (offset) {
              _referenceOffset = offset;
              _execute(() async {});
            }),
          ],
        ],
      ),
    ),
  );

  Widget _pages(int offset, int total, ValueChanged<int> onPage) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      TextButton(
        onPressed: offset > 0 ? () => onPage(offset - 50) : null,
        child: const Text('Назад'),
      ),
      TextButton(
        onPressed: offset + 50 < total ? () => onPage(offset + 50) : null,
        child: const Text('Далее'),
      ),
    ],
  );
}
