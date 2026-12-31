import 'dart:convert';

import 'package:azs_app/core/models/backend_administration.dart';
import 'package:azs_app/core/models/backend_equipment.dart';
import 'package:azs_app/core/models/backend_organization.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:azs_app/features/backend_auth/equipment_screen.dart';
import 'package:azs_app/features/backend_auth/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _record = {
  'id': 'pump',
  'station_id': 'station',
  'category_id': 'cat',
  'category_name': 'Насосы',
  'model': 'Модель 2',
  'quantity': 1,
  'version': 4,
  'updated_at': '2030-01-03T02:05:00Z',
  'updated_by': 'tech',
};
const _event = {
  'id': 'incident',
  'equipment_id': 'pump',
  'equipment_model': 'Модель 2',
  'actor_name': 'Техник',
  'occurred_at': '2030-01-04T02:05:00Z',
  'event_type': 'fault',
  'details': {'note': 'Шум'},
  'request_id': 'ticket',
  'maintenance_id': 'cycle',
};

class _Session implements BackendSession {
  bool empty = true;
  bool revoked = false;
  final commands = <String>[];
  String? selected;
  EquipmentFields? saved;
  @override
  bool get expired => false;
  @override
  Future<ResultPage<EquipmentRecord>> fetchEquipment(
    String stationId,
    int offset,
  ) async {
    if (revoked) throw const BackendApiException(404);
    return empty
        ? const ResultPage([], 0)
        : ResultPage([EquipmentRecord.fromJson(_record)], 1);
  }

  @override
  Future<ResultPage<ReferenceEntry>> fetchEquipmentCategories(
    int offset,
  ) async => const ResultPage([
    ReferenceEntry('cat', 'equipment', 'test', 'Насосы', 1, 1, true),
  ], 1);
  @override
  Future<EquipmentRecord> saveEquipment(
    String stationId,
    String id,
    EquipmentFields fields, {
    int? expectedVersion,
  }) async {
    commands.add(id);
    if (commands.length == 1) throw const BackendApiException(503);
    empty = false;
    saved = fields;
    return EquipmentRecord.fromJson(_record);
  }

  @override
  Future<ResultPage<EquipmentEvent>> fetchEquipmentHistory(
    String stationId,
    int offset, {
    String? equipmentId,
  }) async {
    selected = equipmentId;
    return ResultPage([EquipmentEvent.fromJson(_event)], 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _screen(_Session session, {bool manager = false}) => MaterialApp(
  home: EquipmentScreen(
    session: session,
    station: const StationSummary('station', '007', 'АЗС', null),
    profile: BackendProfile(
      id: 'profile',
      role: manager ? 'manager' : 'specialist',
      permissions: {'equipment.read', if (!manager) 'equipment.write'},
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'Equipment API sends the version and scopes event links and history',
    () async {
      const path = '/api/v1/stations/station/equipment';
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer token');
          expect(request.followRedirects, isFalse);
          final Object data;
          if (request.method == 'PATCH') {
            expect(request.url.path, '$path/pump');
            expect(jsonDecode(request.body), {
              'expected_version': 4,
              'category_id': 'cat',
              'model': 'Модель 2',
              'quantity': 1,
              'serial_number': null,
              'condition': null,
            });
            data = _record;
          } else if (request.method == 'POST') {
            expect(request.url.path, '$path/pump/events');
            expect(jsonDecode(request.body), {
              'id': 'incident',
              'event_type': 'fault',
              'note': 'Шум',
              'request_id': 'ticket',
              'maintenance_id': 'cycle',
            });
            data = _event;
          } else {
            expect(request.url.path, '$path/history');
            expect(request.url.queryParameters, {
              'offset': '50',
              'limit': '50',
              'equipment_id': 'pump',
            });
            data = {
              'items': [_event],
              'total': 51,
            };
          }
          return http.Response.bytes(
            utf8.encode(jsonEncode(data)),
            request.method == 'POST' ? 201 : 200,
          );
        }),
      );
      final card = await api.saveEquipment(
        'token',
        'station',
        'pump',
        EquipmentFields.fromJson(_record),
        expectedVersion: 4,
      );
      expect(card.fields.serialNumber, isNull);
      final event = await api.addEquipmentEvent(
        'token',
        'station',
        'pump',
        const EquipmentEventInput(
          id: 'incident',
          type: EquipmentEventType.fault,
          note: 'Шум',
          requestId: 'ticket',
          maintenanceId: 'cycle',
        ),
      );
      expect(event.note, 'Шум');
      final page = await api.fetchEquipmentHistory(
        'token',
        'station',
        50,
        equipmentId: 'pump',
      );
      expect(page.items.single.actorName, 'Техник');
      expect(page.total, 51);
    },
  );

  testWidgets('Specialist can retry the same draft without a serial number', (
    tester,
  ) async {
    final session = _Session();
    await tester.pumpWidget(_screen(session));
    await tester.pumpAndSettle();
    await _tap(tester, 'Добавить оборудование');
    await _tap(tester, 'Выбрать · Категория');
    await _tap(tester, 'Насосы');
    await tester.enterText(find.byType(TextFormField).first, 'Модель 2');
    await _tap(tester, 'Сохранить');
    expect(find.textContaining('Сервер не подтвердил'), findsOneWidget);
    expect(find.text('Сохранено на сервере'), findsNothing);
    await _tap(tester, 'Сохранить');
    expect(session.commands, hasLength(2));
    expect(session.commands.toSet(), hasLength(1));
    expect(session.saved!.categoryId, 'cat');
    expect(session.saved!.serialNumber, isNull);
    expect(find.text('Насосы · 1 шт.'), findsOneWidget);
  });

  testWidgets('Manager can switch history scope but cannot change equipment', (
    tester,
  ) async {
    final session = _Session()..empty = false;
    await tester.pumpWidget(_screen(session, manager: true));
    await tester.pumpAndSettle();
    for (final action in [
      'Добавить оборудование',
      'Изменить',
      'Добавить событие',
    ]) {
      expect(find.text(action), findsNothing);
    }
    await _tap(tester, 'История');
    expect(session.selected, 'pump');
    expect(find.text('Шум'), findsOneWidget);
    expect(find.textContaining('Техник'), findsOneWidget);
    await _tap(tester, 'К оборудованию');
    await _tap(tester, 'История по АЗС');
    expect(session.selected, isNull);
    session.revoked = true;
    await _tap(tester, 'К оборудованию');
    expect(find.textContaining('Нет доступа'), findsOneWidget);
    expect(find.text('Шум'), findsNothing);
    expect(find.text('Модель 2'), findsNothing);
  });
}
