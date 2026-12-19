import 'package:azs_app/features/backend_auth/web_overview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Overview uses scoped counts and opens the related list', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WebOverview(
            stationCount: 17,
            crewCount: 3,
            onStations: () => opened = true,
          ),
        ),
      ),
    );
    expect(find.text('17'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.text('Доступные АЗС'));
    expect(opened, true);
  });
}
