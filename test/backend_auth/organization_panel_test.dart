import 'package:azs_app/core/models/backend_organization.dart';
import 'package:azs_app/features/backend_auth/organization_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Displays server counts and selects crew without client-side expansion',
    (tester) async {
      String? selected;
      int? page;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OrganizationPanel(
                crews: const ResultPage([
                  CrewSummary(
                    'crew',
                    'Бригада 1',
                    'Отдел 1',
                    'Управление 1',
                    1,
                    'management',
                    'department',
                  ),
                ], 1),
                stations: const ResultPage([
                  StationSummary('station', '123', 'Тестовая', null),
                ], 51),
                crewId: null,
                crewOffset: 0,
                stationOffset: 0,
                onCrew: (value) => selected = value,
                onCrewPage: (_) {},
                onManagement: (_) {},
                onDepartment: (_) {},
                onReset: () {},
                onStationPage: (value) => page = value,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Управление 1 / Отдел 1'), findsOneWidget);
      expect(find.text('АЗС: 51'), findsOneWidget);
      await tester.tap(find.text('Бригада 1'));
      expect(selected, 'crew');
      await tester.ensureVisible(find.text('Далее').last);
      await tester.tap(find.text('Далее').last);
      expect(page, 50);
    },
  );
}
