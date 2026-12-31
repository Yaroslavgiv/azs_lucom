import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/services/backend_api.dart';
import 'session.dart';
import '../../core/services/backend_outbox.dart';
import '../../core/services/backend_store_stub.dart'
    if (dart.library.io) '../../core/services/backend_store_io.dart';
import 'web_identity_stub.dart'
    if (dart.library.js_interop) 'web_identity.dart';
import '../../core/models/backend_organization.dart';
import 'organization_panel.dart';
import 'station_editor.dart';
import 'maintenance_view.dart';
import 'report_view.dart';
import 'administration_screen.dart';
import 'web_overview.dart';

final backendSessionProvider = Provider<BackendSession>((ref) {
  const issuer = String.fromEnvironment('AZS_OIDC_ISSUER');
  const apiUrl = String.fromEnvironment('AZS_API_URL');
  final client = http.Client();
  ref.onDispose(client.close);
  final session = BackendSession(
    kIsWeb ? createWebIdentity(issuer) : AppAuthIdentitySession(issuer),
    BackendApi(baseUri: Uri.parse(apiUrl), client: client),
    completions: completionStore('$issuer|$apiUrl'),
  );
  ref.onDispose(session.clear);
  return session;
});

class BackendApp extends StatelessWidget {
  const BackendApp({super.key});

  @override
  Widget build(BuildContext context) {
    const issuer = String.fromEnvironment('AZS_OIDC_ISSUER');
    const apiUrl = String.fromEnvironment('AZS_API_URL');
    bool https(String value) {
      final uri = Uri.tryParse(value);
      return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty;
    }

    final supported =
        kIsWeb ||
        {
          TargetPlatform.android,
          TargetPlatform.iOS,
        }.contains(defaultTargetPlatform);
    return MaterialApp(
      title: 'АЗС',
      theme: ThemeData(colorSchemeSeed: Colors.deepOrange, useMaterial3: true),
      home: !supported || !https(issuer) || !https(apiUrl)
          ? const Scaffold(
              body: Center(
                child: Text(
                  'Платформа или HTTPS-конфигурация не поддерживается.',
                ),
              ),
            )
          : const BackendProfileScreen(),
    );
  }
}

class BackendProfileScreen extends ConsumerStatefulWidget {
  const BackendProfileScreen({super.key});

  @override
  ConsumerState<BackendProfileScreen> createState() =>
      _BackendProfileScreenState();
}

class _BackendProfileScreenState extends ConsumerState<BackendProfileScreen>
    with WidgetsBindingObserver {
  BackendProfile? _profile;
  ResultPage<CrewSummary>? _crews;
  ResultPage<StationSummary>? _stations;
  String? _crewId;
  String? _managementId;
  String? _departmentId;
  int _crewOffset = 0;
  int _stationOffset = 0;
  StationFilter? _attention;
  Map<StationFilter, int>? _counts;
  String? _error;
  bool _busy = false;
  bool _showOverview = true;
  bool _showMap = false;
  DateTime? _lastUpdated;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _checkExpiry());
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _execute(ref.read(backendSessionProvider).restoreBrowser);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkExpiry();
  }

  void _checkExpiry() {
    if (!_busy &&
        _profile != null &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      unawaited(ref.read(backendSessionProvider).retryCompletions());
    }
    if (!_busy &&
        _profile != null &&
        ref.read(backendSessionProvider).expired) {
      ref.read(backendSessionProvider).clear();
      setState(() {
        _profile = null;
        _crews = null;
        _stations = null;
        _resetScope();
        _error = 'Сессия истекла. Войдите снова.';
      });
    }
  }

  Future<void> _execute(Future<BackendProfile?> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _profile = null;
      _crews = null;
      _stations = null;
    });
    try {
      final profile = await operation();
      if (!mounted) return;
      final session = ref.read(backendSessionProvider);
      final crews = profile?.permissions.contains('organization.read') == true
          ? await session.fetchCrews(
              managementId: _managementId,
              departmentId: _departmentId,
              offset: _crewOffset,
            )
          : null;
      final stations = profile?.permissions.contains('station.read') == true
          ? await session.fetchStations(
              crewId: _crewId,
              managementId: _managementId,
              departmentId: _departmentId,
              attention: _attention,
              offset: _stationOffset,
            )
          : null;
      final counts =
          kIsWeb &&
              _showOverview &&
              profile?.role == 'manager' &&
              profile!.permissions.containsAll({
                'request.read',
                'maintenance.read',
                'organization.read',
                'station.read',
              })
          ? await session.overview(
              crewId: _crewId,
              departmentId: _departmentId,
              managementId: _managementId,
            )
          : null;
      if (mounted) {
        setState(() {
          _counts = counts;
          _profile = profile;
          _crews = crews;
          _stations = stations;
          if (profile != null) _lastUpdated = DateTime.now();
          if (profile == null) {
            _resetScope();
          }
        });
      }
    } catch (_) {
      if (mounted) {
        ref.read(backendSessionProvider).clear();
        _resetScope();
        setState(
          () => _error = 'Не удалось подтвердить сессию. Войдите снова.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openStation(
    BackendProfile profile, [
    StationSummary? station,
  ]) async {
    if (_busy) return;
    final session = ref.read(backendSessionProvider);
    final saved = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => StationEditor(
          session: session,
          station: station,
          profile: profile,
          canManage: profile.permissions.contains('station.manage'),
          canAssign: profile.permissions.contains('assignment.manage'),
        ),
      ),
    );
    if (!mounted) return;
    if (station == null && saved == true) {
      // The server returns new stations first, possibly outside the old filters.
      _resetScope();
      _showOverview = false;
    }
    await _execute(session.refreshProfile);
  }

  void _changeView(bool overview, [StationFilter? filter]) {
    _showOverview = overview;
    _stationOffset = 0;
    _attention = filter;
    _execute(ref.read(backendSessionProvider).refreshProfile);
  }

  void _resetScope() {
    _attention = null;
    _counts = null;
    _managementId = null;
    _departmentId = null;
    _crewId = null;
    _crewOffset = 0;
    _stationOffset = 0;
  }

  Future<void> _openMaintenance(BackendProfile profile) async {
    final session = ref.read(backendSessionProvider);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MaintenanceView(
          session: session,
          profile: profile,
          managementId: _managementId,
          departmentId: _departmentId,
          crewId: _crewId,
        ),
      ),
    );
    if (mounted) await _execute(session.refreshProfile);
  }

  Future<void> _openReports(BackendProfile profile) async {
    final session = ref.read(backendSessionProvider);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportView(
          session: session,
          profile: profile,
          managementId: _managementId,
          departmentId: _departmentId,
          crewId: _crewId,
        ),
      ),
    );
    if (mounted) await _execute(session.refreshProfile);
  }

  Future<void> _openAdministration(BackendProfile profile) async {
    final session = ref.read(backendSessionProvider);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AdministrationScreen(session: session, profile: profile),
      ),
    );
    if (mounted) await _execute(session.refreshProfile);
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final role = switch (profile?.role) {
      'specialist' => 'Специалист',
      'manager' => 'Руководитель',
      'admin' => 'Администратор',
      _ => 'Неизвестная роль',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('АЗС — тестовый сервер')),
      body: Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy) const CircularProgressIndicator(),
                if (_error != null) Text(_error!),
                if (!_busy && profile == null)
                  FilledButton(
                    onPressed: () =>
                        _execute(ref.read(backendSessionProvider).signIn),
                    child: const Text('Войти через Keycloak'),
                  ),
                if (profile != null) ...[
                  Text(role, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 12),
                  const Text('Сервер подтвердил доступ к профилю.'),
                  if (ref.read(backendSessionProvider).outbox case final queue?)
                    _DeliverySummary(queue),
                  if (profile.role == 'manager' &&
                      profile.permissions.containsAll({
                        'organization.read',
                        'station.read',
                      }) &&
                      (profile.permissions.contains('request.read') ||
                          profile.permissions.contains('equipment.read')))
                    OutlinedButton.icon(
                      onPressed: () => _openReports(profile),
                      icon: const Icon(Icons.assessment_outlined),
                      label: const Text('Отчёты'),
                    ),
                  if (profile.permissions.contains('maintenance.read'))
                    OutlinedButton.icon(
                      onPressed: () => _openMaintenance(profile),
                      icon: const Icon(Icons.build_outlined),
                      label: const Text('Журнал ТО'),
                    ),
                  if (profile.permissions.contains('reference.read'))
                    OutlinedButton(
                      onPressed: () => _openAdministration(profile),
                      child: Text(
                        profile.permissions.contains('user.manage')
                            ? 'Администрирование'
                            : 'Справочники',
                      ),
                    ),
                  if (kIsWeb && _stations != null) ...[
                    const SizedBox(height: 16),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: true, label: Text('Обзор')),
                        ButtonSegment(value: false, label: Text('АЗС')),
                      ],
                      selected: {_showOverview},
                      onSelectionChanged: (value) => _changeView(value.first),
                    ),
                    if (_showOverview)
                      WebOverview(
                        stationCount: _stations!.total,
                        crewCount: _crews?.total,
                        onStations: () => _changeView(false),
                        counts: _counts,
                        onFilter: (filter) => _changeView(false, filter),
                      ),
                  ],
                  if (profile.permissions.contains('station.manage'))
                    FilledButton.icon(
                      onPressed: () => _openStation(profile),
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить АЗС'),
                    ),
                  if (_lastUpdated != null)
                    Text(
                      'Данные сервера обновлены: ${TimeOfDay.fromDateTime(_lastUpdated!).format(context)}',
                    ),
                  if (_stations != null && (!kIsWeb || !_showOverview)) ...[
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Список')),
                        ButtonSegment(value: true, label: Text('Карта')),
                      ],
                      selected: {_showMap},
                      onSelectionChanged: (value) =>
                          setState(() => _showMap = value.first),
                    ),
                    if (_attention case final filter?)
                      InputChip(
                        label: Text(filter.label),
                        onDeleted: () => _changeView(false),
                      ),
                    OrganizationPanel(
                      showMap: _showMap,
                      onRefresh: () => _execute(
                        ref.read(backendSessionProvider).refreshProfile,
                      ),
                      managementId: _managementId,
                      departmentId: _departmentId,
                      crews: _crews,
                      stations: _stations!,
                      crewId: _crewId,
                      crewOffset: _crewOffset,
                      stationOffset: _stationOffset,
                      onCrew: (id) {
                        _crewId = id;
                        _stationOffset = 0;
                        _execute(
                          ref.read(backendSessionProvider).refreshProfile,
                        );
                      },
                      onManagement: (id) {
                        _managementId = id;
                        _departmentId = null;
                        _crewId = null;
                        _crewOffset = 0;
                        _stationOffset = 0;
                        _execute(
                          ref.read(backendSessionProvider).refreshProfile,
                        );
                      },
                      onDepartment: (id) {
                        _departmentId = id;
                        _crewId = null;
                        _crewOffset = 0;
                        _stationOffset = 0;
                        _execute(
                          ref.read(backendSessionProvider).refreshProfile,
                        );
                      },
                      onReset: () {
                        _resetScope();
                        _execute(
                          ref.read(backendSessionProvider).refreshProfile,
                        );
                      },
                      onCrewPage: (offset) {
                        _crewOffset = offset;
                        _execute(
                          ref.read(backendSessionProvider).refreshProfile,
                        );
                      },
                      onStation: (station) => _openStation(profile, station),
                      onStationPage: (offset) {
                        _stationOffset = offset;
                        _execute(
                          ref.read(backendSessionProvider).refreshProfile,
                        );
                      },
                    ),
                  ],
                  OutlinedButton(
                    onPressed: () => _execute(
                      ref.read(backendSessionProvider).refreshProfile,
                    ),
                    child: const Text('Проверить сессию'),
                  ),
                  TextButton(
                    onPressed: () => _execute(() async {
                      await ref.read(backendSessionProvider).signOut();
                      return null;
                    }),
                    child: const Text('Выйти'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeliverySummary extends StatelessWidget {
  const _DeliverySummary(this.queue);
  final MaintenanceOutbox queue;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([queue.status, queue.storageError]),
    builder: (context, _) {
      if (queue.storageError.value) {
        return const Text('Не удалось проверить очередь ТО на устройстве.');
      }
      final status = queue.status.value;
      if (status.waiting == 0 && status.conflicts == 0) {
        return const SizedBox.shrink();
      }
      return Text(
        'Отметки ТО на устройстве · ожидают отправки: ${status.waiting} · требуют проверки: ${status.conflicts}. Обновите журнал ТО.',
      );
    },
  );
}
