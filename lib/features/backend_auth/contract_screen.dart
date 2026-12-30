import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/backend_administration.dart';
import '../../core/models/backend_organization.dart';
import '../../core/services/backend_api.dart';
import 'session.dart';

class ContractScreen extends StatefulWidget {
  const ContractScreen({
    super.key,
    required this.session,
    required this.category,
  });
  final BackendSession session;
  final ReferenceEntry category;

  @override
  State<ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<ContractScreen> {
  final _version = TextEditingController();
  final _date = TextEditingController();
  final _minutes = TextEditingController();
  bool _critical = false;
  bool _busy = false;
  String? _error;
  ResultPage<ContractTerms>? _page;
  int _offset = 0;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _load(0);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && !_busy && widget.session.expired) {
        widget.session.clear();
        Navigator.pop(context);
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _version.dispose();
    _minutes.dispose();
    _date.dispose();
    super.dispose();
  }

  Future<void> _load(int offset, {ContractTerms? publish}) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
      _page = null;
    });
    try {
      if (publish != null) {
        await widget.session.publishTerms(widget.category.id, publish);
        if (!mounted) return;
        _version.clear();
        _date.clear();
        _minutes.clear();
        _critical = false;
      }
      final data = await widget.session.contracts(widget.category.id, offset);
      if (mounted) {
        setState(() {
          _page = data;
          _offset = offset;
        });
      }
    } on BackendApiException catch (error) {
      _error = switch (error.statusCode) {
        409 =>
          'Нужна новая дата, не раньше сегодняшней и позже последней редакции. Проверьте историю.',
        422 => 'Проверьте значения полей.',
        _ => 'Нет доступа к договорным параметрам.',
      };
    } catch (_) {
      _error =
          'Нет ответа сервера. Обновите историю перед повторной отправкой.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final date = _date.text.trim();
    final parsed = DateTime.tryParse(date);
    final minutes = int.tryParse(_minutes.text.trim());
    if (_version.text.trim().isEmpty ||
        minutes == null ||
        minutes < 1 ||
        parsed == null ||
        parsed.toIso8601String().split('T').first != date) {
      setState(
        () => _error =
            'Укажите редакцию, дату ГГГГ-ММ-ДД и положительное число минут.',
      );
      return;
    }
    _load(
      0,
      publish: ContractTerms(_version.text.trim(), date, minutes, _critical),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Договорные сроки')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                widget.category.name,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                'Календарные минуты с момента создания заявки, круглосуточно. Новая редакция применяется только к новым заявкам с указанной даты.',
              ),
              TextField(
                controller: _version,
                enabled: !_busy,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Редакция договора',
                ),
              ),
              TextField(
                controller: _date,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Дата начала (ГГГГ-ММ-ДД)',
                ),
              ),
              TextField(
                controller: _minutes,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Срок в минутах'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Критическая категория'),
                value: _critical,
                onChanged: _busy ? null : (v) => setState(() => _critical = v),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton(
                onPressed: _busy || _page == null ? null : _save,
                child: const Text('Опубликовать редакцию'),
              ),
              const Divider(height: 32),
              if (_busy) const LinearProgressIndicator(),
              TextButton(
                onPressed: _busy ? null : () => _load(0),
                child: const Text('Обновить историю'),
              ),
              if (_page case final page?) ...[
                if (page.total == 0)
                  const Text('Договорный срок пока не установлен.'),
                for (final item in page.items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${item.version} · ${item.minutes} мин${item.critical ? ' · критическая' : ''}',
                    ),
                    subtitle: Text(
                      'С ${item.start}${item.end == null ? '' : ' до ${item.end} (не включая)'}',
                    ),
                  ),
                if (page.total > 50)
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: _offset > 0
                            ? () => _load(_offset - 50)
                            : null,
                        child: const Text('Назад'),
                      ),
                      TextButton(
                        onPressed: _offset + 50 < page.total
                            ? () => _load(_offset + 50)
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
    ),
  );
}
