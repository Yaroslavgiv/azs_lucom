import 'dart:async';
import 'dart:convert';

import 'package:azs_app/core/models/backend_maintenance.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:azs_app/core/services/backend_maintenance_export.dart';
import 'package:azs_app/features/backend_auth/maintenance_view.dart';
import 'package:azs_app/features/backend_auth/session.dart';
import 'package:excel/excel.dart' show Excel, TextCellValue;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _pending = {
  'id': 'cycle',
  'station_id': 'station',
  'station_number': '005',
  'station_name': 'Тестовая',
  'address': '=1+2',
  'region_id': 'region',
  'region_name': 'Регион',
  'period_month': '2027-01-01',
  'status': 'pending',
  'assignee_id': 'specialist',
  'assignee_name': 'Тестовый специалист',
  'version': 3,
  'can_complete': true,
};

final _completed = {
  ..._pending,
  'status': 'completed',
  'completed_at': '2027-01-02T03:04:05Z',
  'completed_by': 'specialist',
  'completed_by_name': 'Тестовый специалист',
  'can_complete': false,
  'version': 4,
};

const _specialist = BackendProfile(
  id: 'specialist',
  role: 'specialist',
  permissions: {'maintenance.read', 'maintenance.complete'},
);

const _manager = BackendProfile(
  id: 'manager',
  role: 'manager',
  permissions: {'maintenance.read'},
);

MaintenancePage _page({bool completed = false, int total = 1}) =>
    MaintenancePage.fromJson({
      'items': [completed ? _completed : _pending],
      'total': total,
      'current_month': '2027-01-01',
    });

class _Session implements BackendSession {
  final queries = <MaintenanceQuery>[];
  final reply = Completer<MaintenanceCycle>();
  int mutations = 0;
  bool changed = false;
  int total = 1;

  @override
  bool get expired => false;
  @override
  Future<BackendProfile> refreshProfile() async => _manager;
  @override
  Future<MaintenancePage> fetchMaintenance(MaintenanceQuery query) async {
    queries.add(query);
    return _page(completed: changed, total: total);
  }

  @override
  Future<MaintenanceCycle> completeMaintenance(MaintenanceCycle cycle) {
    mutations++;
    return reply.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(_Session session, {bool journal = false}) => MaterialApp(
  home: journal
      ? MaintenanceView(session: session, profile: _manager, crewId: 'crew')
      : Scaffold(
          body: MaintenanceView(
            session: session,
            profile: _specialist,
            stationId: 'station',
          ),
        ),
);

void main() {
  test('Maintenance API passes scope, month, page and version only', () async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.test'),
      client: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer token');
        expect(request.followRedirects, isFalse);
        if (request.method == 'GET') {
          expect(request.url.path, '/api/v1/maintenance');
          expect(request.url.queryParameters, {
            'station_id': 'station',
            'management_id': 'management',
            'department_id': 'department',
            'crew_id': 'crew',
            'region_id': 'region',
            'assignee_id': 'specialist',
            'month': '2027-01-01',
            'status': 'pending',
            'offset': '50',
            'limit': '50',
          });
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'items': [_pending],
                'total': 51,
                'current_month': '2027-01-01',
              }),
            ),
            200,
          );
        }
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/maintenance/cycle/complete');
        expect(jsonDecode(request.body), {'version': 3});
        return http.Response.bytes(utf8.encode(jsonEncode(_completed)), 200);
      }),
    );
    final page = await api.fetchMaintenance(
      'token',
      MaintenanceQuery(
        stationId: 'station',
        managementId: 'management',
        departmentId: 'department',
        crewId: 'crew',
        regionId: 'region',
        assigneeId: 'specialist',
        month: DateTime(2027),
        status: MaintenanceStatus.pending,
        offset: 50,
      ),
    );
    expect(page.items.single.stationName, 'Тестовая');
    expect(page.total, 51);
    final result = await api.completeMaintenance('token', page.items.single);
    expect(result.status, MaintenanceStatus.completed);
    expect(result.completedAt, DateTime.utc(2027, 1, 2, 3, 4, 5));
  });

  testWidgets('Station card completes in one action and ignores double tap', (
    tester,
  ) async {
    final session = _Session();
    await tester.pumpWidget(_app(session));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
    expect(session.queries.single.toParams(), {
      'station_id': 'station',
      'offset': '0',
      'limit': '1',
    });
    final action = find.text('Отметить ТО выполненным');
    await tester.tap(action);
    await tester.tap(action);
    await tester.pump();
    expect(session.mutations, 1);
    expect(find.text('Выполнено'), findsNothing);
    session.reply.complete(MaintenanceCycle.fromJson(_completed));
    await tester.pumpAndSettle();
    expect(action, findsNothing);
    expect(find.text('Выполнено'), findsOneWidget);
    expect(find.text('XLSX этой страницы'), findsNothing);
  });

  testWidgets('Conflict hides stale action until refresh', (tester) async {
    final session = _Session();
    await tester.pumpWidget(_app(session));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отметить ТО выполненным'));
    session.reply.completeError(const BackendApiException(409));
    await tester.pumpAndSettle();
    expect(find.textContaining('запись изменилась'), findsOneWidget);
    expect(find.text('Выполнено'), findsNothing);
    session.changed = true;
    await tester.tap(find.text('Обновить ТО'));
    await tester.pumpAndSettle();
    expect(find.text('Выполнено'), findsOneWidget);
  });

  testWidgets(
    'Manager filters keep crew, month rollover resets paging, changed export blocked',
    (tester) async {
      final session = _Session()..total = 51;
      await tester.pumpWidget(_app(session, journal: true));
      await tester.pumpAndSettle();
      expect(find.text('Отметить ТО выполненным'), findsNothing);
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Далее'));
      expect(session.queries.last.offset, 50);
      await tap(find.byTooltip('Предыдущий месяц'));
      expect(session.queries.last.month, DateTime(2026, 12));
      expect(session.queries.last.offset, 0);
      await tap(find.text('Просрочено'));
      await tap(find.byTooltip('Только этот регион'));
      await tap(find.byTooltip('Только этот исполнитель'));
      expect(session.queries.last.toParams(), {
        'crew_id': 'crew',
        'region_id': 'region',
        'assignee_id': 'specialist',
        'month': '2026-12-01',
        'status': 'overdue',
        'offset': '0',
        'limit': '50',
      });
      session.changed = true;
      await tap(find.text('XLSX этой страницы'));
      expect(
        session.queries.last.toParams(),
        session.queries[session.queries.length - 2].toParams(),
      );
      expect(find.textContaining('Данные изменились'), findsOneWidget);
    },
  );

  test('XLSX retains visible IDs, text, filters and timestamps', () {
    final page = _page(completed: true);
    expect(
      MaintenanceExportService.unchanged(page, _page(completed: true)),
      isTrue,
    );
    expect(MaintenanceExportService.unchanged(page, _page()), isFalse);
    final bytes = MaintenanceExportService.encode(
      query: const MaintenanceQuery(
        crewId: 'crew',
        status: MaintenanceStatus.completed,
      ),
      page: page,
      checkedAt: DateTime.utc(2027, 1, 2, 4),
    );
    final book = Excel.decodeBytes(bytes);
    final rows = book['ТО'].rows;
    expect(rows.length, 2);
    expect(rows[1][1]!.value.toString(), '005');
    expect(rows[1][3]!.value, isA<TextCellValue>());
    expect(rows[1][4]!.value.toString(), 'выполнено 2027-01');
    expect(rows[1][9]!.value.toString(), 'cycle');
    final params = {
      for (final row in book['Параметры'].rows)
        row.first!.value.toString(): row.last!.value.toString(),
    };
    expect(params['crew_id'], 'crew');
    expect(params['status'], 'completed');
    expect(params['Данные проверены по API (UTC)'], '2027-01-02T04:00:00.000Z');
  });
}
