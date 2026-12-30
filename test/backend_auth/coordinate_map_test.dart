import 'package:azs_app/core/models/backend_organization.dart';
import 'package:azs_app/core/services/backend_route.dart';
import 'package:azs_app/features/backend_auth/coordinate_map.dart';
import 'package:azs_app/features/backend_auth/organization_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Only valid server-provided points are clickable', (
    tester,
  ) async {
    const valid = StationSummary(
      'a',
      '1',
      'Synthetic',
      null,
      latitude: 12,
      longitude: 34,
      markerColor: StationMarkerColor.yellow,
    );
    const missing = StationSummary('b', '2', 'Missing position', null);
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CoordinateMap(
            stations: const ResultPage([valid, missing], 2),
            onStation: (station) => selected = station.id,
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('marker-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('marker-b')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('marker-a')));
    expect(selected, 'a');
  });

  testWidgets(
    'Map uses server colors, org names and neutral handling of missing data',
    (tester) async {
      StationSummary point(String id, String? color) =>
          StationSummary.fromJson({
            'id': id,
            'name': 'Тестовая',
            'number': id,
            'latitude': 30,
            'longitude': 20,
            'management_name': 'Центр',
            'department_name': 'Отдел А',
            'crew_name': 'Бригада Б',
            'marker_color': color,
          });

      var refreshes = 0;
      for (final (name, expected) in const [
        ('red', Color(0xffc72532)),
        ('yellow', Color(0xffffc107)),
        ('green', Color(0xff008450)),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CoordinateMap(
                  stations: ResultPage([
                    point('1', name),
                    point('2', null),
                    point('3', 'unknown'),
                  ], 3),
                  onStation: (_) {},
                  onRefresh: () => refreshes++,
                ),
              ),
            ),
          ),
        );
        final marker = find.byKey(const ValueKey('marker-1'));
        final tooltip = tester.widget<IconButton>(marker).tooltip;
        expect(
          tooltip,
          '1 — Тестовая\nЦентр / Отдел А / Бригада Б\n30.0, 20.0',
        );
        final dot = find.descendant(
          of: marker,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color == expected,
          ),
        );
        expect(dot, findsOneWidget);
        expect(find.byKey(const ValueKey('marker-2')), findsNothing);
        expect(find.byKey(const ValueKey('marker-3')), findsNothing);
        expect(find.textContaining('Сервер не передал цвет'), findsOneWidget);
        expect(find.textContaining('критическая заявка'), findsOneWidget);
        expect(find.text('ТО за этот месяц выполнено'), findsOneWidget);
        expect(find.text('ТО за этот месяц ещё не выполнено'), findsOneWidget);
        await tester.tap(find.byTooltip('Обновить карту'));
        await tester.pumpAndSettle();
      }
      expect(refreshes, 3);
    },
  );

  testWidgets('Urgent points stay on top and zoom separates nearby targets', (
    tester,
  ) async {
    StationSummary point(String id, double lon, StationMarkerColor color) =>
        StationSummary(
          id,
          id,
          id,
          null,
          latitude: 60,
          longitude: lon,
          markerColor: color,
        );
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CoordinateMap(
            stations: ResultPage([
              point('red', 10, StationMarkerColor.red),
              point('green', 10, StationMarkerColor.green),
              point('yellow', 10.001, StationMarkerColor.yellow),
            ], 3),
            onStation: (point) => selected = point.id,
          ),
        ),
      ),
    );
    final red = find.byKey(const ValueKey('marker-red'));
    final yellow = find.byKey(const ValueKey('marker-yellow'));
    await tester.tap(red);
    expect(selected, 'red');
    final before = tester.getRect(red);
    double distance() =>
        (tester.getCenter(red) - tester.getCenter(yellow)).distance;
    final original = distance();
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(InteractiveViewer)),
        scrollDelta: const Offset(0, -100),
      ),
    );
    await tester.pumpAndSettle();
    expect(distance(), greaterThan(original));
    expect(tester.getRect(red).width, closeTo(before.width, 0.01));
  });

  testWidgets(
    'Manager map uses the same station page and scope controls as the list',
    (tester) async {
      final actions = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OrganizationPanel(
                crews: const ResultPage([
                  CrewSummary(
                    'c',
                    'Бригада',
                    'Отдел',
                    'Управление',
                    1,
                    'm',
                    'd',
                  ),
                ], 1),
                stations: const ResultPage([
                  StationSummary(
                    's',
                    '01',
                    'Тестовая',
                    null,
                    latitude: 60,
                    longitude: 10,
                    markerColor: StationMarkerColor.red,
                  ),
                ], 51),
                crewId: null,
                crewOffset: 0,
                stationOffset: 0,
                showMap: true,
                onStation: (station) => actions.add(station.id),
                onCrew: actions.add,
                onManagement: actions.add,
                onDepartment: actions.add,
                onCrewPage: (_) {},
                onStationPage: (offset) => actions.add('page-$offset'),
                onReset: () => actions.add('reset'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('marker-s')));
      await tester.ensureVisible(find.text('Далее'));
      await tester.tap(find.text('Далее'));
      await tester.ensureVisible(find.text('Фильтры по подразделениям'));
      await tester.tap(find.text('Фильтры по подразделениям'));
      await tester.pumpAndSettle();
      for (final name in [
        'Управление',
        'Отдел',
        'Бригада',
        'Все доступные АЗС',
      ]) {
        await tester.ensureVisible(find.text(name));
        await tester.tap(find.text(name));
      }
      expect(actions, ['s', 'page-50', 'm', 'd', 'c', 'reset']);
    },
  );

  test(
    'Routing requires deliberate provider configuration and valid coordinates',
    () {
      expect(const BackendRoute('').destination(12, 34), isNull);
      expect(const BackendRoute('yandex').destination(91, 34), isNull);
      expect(const BackendRoute('yandex').destination(12, null), isNull);
      expect(
        const BackendRoute(
          'yandex',
        ).destination(12, 34)?.queryParameters['rtext'],
        '~12.0,34.0',
      );
      expect(const BackendRoute('2gis').destination(12, 34)?.host, '2gis.ru');
    },
  );
}
