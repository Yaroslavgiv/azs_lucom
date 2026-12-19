import 'dart:convert';

import 'package:azs_app/core/services/backend_api.dart';
import 'package:azs_app/features/backend_auth/request_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'Create and transition transmit client command IDs and expected version',
    () async {
      final commandId = newRequestCommandId();
      expect(
        commandId,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      final actionId = newRequestCommandId();
      expect(actionId, isNot(commandId));
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final create = request.url.path.endsWith(
            '/stations/station/requests',
          );
          expect(body['command_id'], create ? commandId : actionId);
          if (!create) {
            expect(body['expected_version'], 1);
            expect(body['action'], 'start');
          }
          return http.Response(
            jsonEncode({
              'id': 'request',
              'description': 'Тест',
              'status': create ? 'new' : 'in_progress',
              'result': null,
              'version': create ? 1 : 2,
              'assignee_id': 'specialist',
            }),
            create ? 201 : 200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final row = await api.createRequest(
        'test',
        'station',
        commandId,
        'category',
        'Тест',
      );
      expect(row.statusLabel, 'Новая');
      final result = await api.actOnRequest(
        'test',
        row,
        actionId,
        'start',
        null,
      );
      expect(result.statusLabel, 'В работе');
      expect(result.version, 2);
    },
  );
}
