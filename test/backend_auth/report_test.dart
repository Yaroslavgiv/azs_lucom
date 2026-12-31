import 'dart:convert';

import 'package:azs_app/core/models/backend_report.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:azs_app/core/services/export_service.dart';
import 'package:azs_app/features/backend_auth/report_view.dart';
import 'package:azs_app/features/backend_auth/session.dart';
import 'package:excel/excel.dart' show Excel, TextCellValue;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const common = {
  'id': 'one',
  'version': 1,
  'station_id': 'station',
  'station_number': '005',
  'station_name': 'Учебная',
  'region_id': 'region',
  'region_code': 'test',
  'region_name': 'Регион',
  'category': 'Категория',
  'description': '=1+2',
  'recorded_at': '2030-01-03T02:05:00Z',
};
const request = {
  ...common,
  'status': 'new',
  'critical': false,
  'assignee_id': 'tech',
  'assignee_name': 'Иван',
};
const equipment = {...common, 'quantity': 2, 'serial_number': '007'};
Map<String, dynamic> response(List<Map<String, Object>> rows) => {
  'items': rows,
  'total': rows.length,
  'timezone': 'UTC',
  'checked_at': '2030-03-01T10:00:00Z',
};

const manager = BackendProfile(
  id: 'head',
  role: 'manager',
  permissions: {
    'station.read',
    'organization.read',
    'request.read',
    'equipment.read',
  },
);

class _Session implements BackendSession {
  bool revoked = false;
  bool changed = false;
  final queries = <ReportQuery>[];
  @override
  bool get expired => false;
  @override
  void clear() {}
  @override
  Future<BackendProfile> refreshProfile() async => revoked
      ? const BackendProfile(id: 'head', role: 'specialist', permissions: {})
      : manager;
  @override
  Future<ReportPage> fetchReport(ReportQuery query) async {
    queries.add(query);
    return ReportPage.fromJson(
      query,
      response([
        if (query.kind == ReportKind.requests)
          {...request, if (changed) 'version': 2}
        else
          equipment,
      ]),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'Report API sends the complete displayed filter with authentication',
    () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((req) async {
          expect(req.headers['Authorization'], 'Bearer token');
          expect(req.url.path, '/api/v1/reports/requests');
          expect(req.url.queryParameters, {
            'crew_id': 'crew',
            'management_id': 'org',
            'department_id': 'dept',
            'region_id': 'region',
            'assignee_id': 'tech',
            'status': 'new',
            'month': '2030-01-01',
            'offset': '50',
            'limit': '50',
          });
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                ...response([request]),
                'total': 51,
              }),
            ),
            200,
          );
        }),
      );
      final page = await api.fetchReport(
        'token',
        ReportQuery(
          ReportKind.requests,
          managementId: 'org',
          departmentId: 'dept',
          crewId: 'crew',
          regionId: 'region',
          assigneeId: 'tech',
          status: 'new',
          month: DateTime(2030, 1),
          offset: 50,
        ),
      );
      expect(page.items.single.statusLabel, 'Новая');
      expect(page.total, 51);
      final book = Excel.decodeBytes(ExportService.encode(page));
      final rows = book['Заявки'].rows;
      expect(rows.length, 2);
      expect(rows[1][1]!.value.toString(), '005');
      expect(rows[1][4]!.value, isA<TextCellValue>());
      expect(rows[1][4]!.value.toString(), '=1+2');
      expect(rows[1][10]!.value.toString(), page.items.single.id);
      final info = {
        for (final row in book['Параметры'].rows)
          row.first!.value.toString(): row.last!.value.toString(),
      };
      expect(info['Всего по фильтрам'], '51');
      expect(info['Записей в файле'], '1');
      for (final entry in page.query.params().entries) {
        expect(info[entry.key], entry.value);
      }
    },
  );

  test('Equipment groups preserve station, IDs, serial and text values', () {
    const query = ReportQuery(ReportKind.equipment);
    final page = ReportPage.fromJson(
      query,
      response([
        equipment,
        {...equipment, 'id': 'two'},
        {
          ...equipment,
          'station_id': 'second',
          'station_number': '006',
          'id': 'three',
        },
      ]),
    );
    final rows = Excel.decodeBytes(
      ExportService.encode(page),
    )['Оборудование'].rows;
    expect(rows.length, 9);
    expect(rows[0][0]!.value.toString(), '№ 005 — Учебная');
    expect(rows[5][0]!.value.toString(), '№ 006 — Учебная');
    expect(rows[3][1]!.value, isA<TextCellValue>());
    expect(rows[3][3]!.value.toString(), '007');
    expect([
      for (final i in [3, 4, 8]) rows[i][6]!.value.toString(),
    ], page.items.map((row) => row.id));
    expect(
      () => ReportPage.fromJson(query, response([equipment, equipment])),
      throwsFormatException,
    );
    final empty = Excel.decodeBytes(
      ExportService.encode(ReportPage.fromJson(query, response([]))),
    );
    expect(
      empty['Оборудование'].rows.first.first!.value.toString(),
      'Сообщение',
    );
  });

  testWidgets('Report rechecks manager, scope and row version before sharing', (
    tester,
  ) async {
    final session = _Session();
    await tester.pumpWidget(
      MaterialApp(
        home: ReportView(session: session, profile: manager, crewId: 'crew'),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Регион');
    await tap('Иван');
    expect(session.queries.last.assigneeId, 'tech');
    expect(session.queries.last.regionId, 'region');
    session.changed = true;
    await tap('XLSX · текущая страница');
    expect(find.textContaining('Данные изменились'), findsOneWidget);
    expect(session.queries.last.crewId, 'crew');
    expect(session.queries.last, session.queries[session.queries.length - 2]);
    await tap('Оборудование');
    expect(session.queries.last.assigneeId, isNull);
    expect(session.queries.last.regionId, 'region');
    expect(session.queries.last.kind, ReportKind.equipment);
    session.revoked = true;
    final calls = session.queries.length;
    await tap('XLSX · текущая страница');
    expect(session.queries.length, calls);
    expect(find.textContaining('Нет доступа'), findsOneWidget);
    expect(find.textContaining('=1+2'), findsNothing);
  });
}
