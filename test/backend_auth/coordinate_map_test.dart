import 'package:azs_app/core/models/backend_organization.dart';
import 'package:azs_app/core/services/backend_route.dart';
import 'package:azs_app/features/backend_auth/coordinate_map.dart';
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
