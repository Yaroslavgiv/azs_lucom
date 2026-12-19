import 'dart:convert';

import 'package:azs_app/core/models/backend_station.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'Station API handles creation, versioned updates and empty archive response',
    () async {
      const fields = StationFormData(
        number: 'S-01',
        name: 'Тест',
        address: 'Тестовый адрес',
        latitude: 12.345,
        longitude: 34.567,
        regionId: 'region',
        managerContact: null,
      );
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer synthetic');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/archive')) {
          expect(body['expected_version'], 2);
          return http.Response('', 204);
        }
        expect(body['input_method'], 'coordinates');
        expect(body['latitude'], 12.345);
        if (request.method == 'POST') {
          expect(body['crew_id'], 'crew');
          expect(body['specialist_id'], 'specialist');
        } else {
          expect(body['expected_version'], 1);
        }
        return http.Response(
          jsonEncode({
            ...fields.toJson(),
            'id': 'station',
            'region_name': 'Регион',
            'version': request.method == 'POST' ? 1 : 2,
            'crew_id': 'crew',
            'specialist_id': 'specialist',
          }),
          request.method == 'POST' ? 201 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: client,
      );
      final created = await api.createStation(
        'synthetic',
        fields,
        'crew',
        'specialist',
      );
      expect(created.name, 'Тест');
      final updated = await api.updateStation('synthetic', created, fields);
      expect(updated.version, 2);
      await api.archiveStation('synthetic', updated);
    },
  );
}
