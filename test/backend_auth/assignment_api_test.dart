import 'dart:convert';

import 'package:azs_app/core/services/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'Transfer submits only expected assignment and selected targets',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/api/v1/stations/test-station/assignment');
        expect(request.method, 'POST');
        expect(request.followRedirects, false);
        expect(request.headers['Authorization'], 'Bearer short-lived-token');
        expect(jsonDecode(request.body), {
          'expected_assignment_id': 'old',
          'crew_id': 'crew',
          'specialist_id': 'specialist',
        });
        return http.Response(
          jsonEncode({
            'id': 'new',
            'crew_id': 'crew',
            'specialist_id': 'specialist',
            'crew_name': 'Бригада',
            'specialist_name': 'Тестовый специалист',
            'actor_id': 'manager',
            'starts_at': '2027-01-01T10:00:00Z',
            'ends_at': null,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: client,
      );
      final assignment = await api.transferAssignment(
        'short-lived-token',
        'test-station',
        'old',
        'crew',
        'specialist',
      );
      expect(assignment.id, 'new');
      expect(assignment.crewName, 'Бригада');
      expect(assignment.actorId, 'manager');
    },
  );

  test(
    'Conflict is returned as an error instead of silently resending the transfer',
    () async {
      var calls = 0;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((_) async {
          calls++;
          return http.Response('', 409);
        }),
      );
      await expectLater(
        api.transferAssignment('token', 'station', 'old', 'crew', 'user'),
        throwsA(
          isA<BackendApiException>().having((e) => e.statusCode, 'status', 409),
        ),
      );
      expect(calls, 1);
    },
  );
}
