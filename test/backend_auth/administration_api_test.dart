import 'dart:convert';

import 'package:azs_app/core/models/backend_administration.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'Admin role/status update sends version and preserves Russian display name',
    () async {
      final client = MockClient((request) async {
        expect(request.method, 'PATCH');
        expect(request.url.path, '/api/v1/admin/users/user');
        expect(request.headers['Authorization'], 'Bearer short-lived-token');
        expect(jsonDecode(request.body), {
          'role': 'specialist',
          'status': 'disabled',
          'expected_version': 3,
        });
        return http.Response(
          jsonEncode({
            'id': 'user',
            'display_name': 'Тестовый пользователь',
            'role': 'specialist',
            'status': 'disabled',
            'version': 4,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: client,
      );
      final updated = await api.updateUser(
        'short-lived-token',
        const AdminUser(
          'user',
          'Тестовый пользователь',
          'specialist',
          'approved',
          3,
        ),
        'specialist',
        'disabled',
      );
      expect(updated.name, 'Тестовый пользователь');
      expect(updated.version, 4);
      expect(updated.status, 'disabled');
    },
  );

  test(
    'Reference revision is a separate command, never overwrite existing id',
    () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/admin/references/old/revision');
        expect(jsonDecode(request.body), {
          'name': 'Second',
          'expected_version': 1,
        });
        return http.Response(
          jsonEncode({
            'id': 'new',
            'kind': 'synthetic',
            'code': 'code',
            'name': 'Second',
            'revision': 2,
            'active': true,
            'version': 1,
          }),
          200,
        );
      });
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: client,
      );
      final updated = await api.reviseReference(
        'token',
        const ReferenceEntry('old', 'synthetic', 'code', 'First', 1, 1, true),
        'Second',
      );
      expect(updated.id, 'new');
      expect(updated.revision, 2);
    },
  );
}
