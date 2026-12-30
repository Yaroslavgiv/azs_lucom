import 'dart:convert';

import 'package:azs_app/core/models/backend_administration.dart';
import 'package:azs_app/core/models/backend_request.dart';
import 'package:azs_app/core/services/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'contract history and immutable publication use explicit calendar and start',
    () async {
      const terms = ContractTerms('Договор 2', '2027-01-01', 90, true);
      final api = BackendApi(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          expect(request.url.path, '/api/v1/admin/references/123/contracts');
          expect(request.headers['authorization'], 'Bearer test');
          final create = request.method == 'POST';
          if (create) {
            final body = jsonDecode(request.body);
            expect(body['start'], 'created_at');
            expect(body['calendar'], 'continuous');
            expect(body['critical'], isTrue);
            expect(body['duration_minutes'], 90);
          } else {
            expect(request.url.queryParameters['offset'], '0');
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                create
                    ? terms.toJson()
                    : {
                        'total': 1,
                        'items': [terms.toJson()],
                      },
              ),
            ),
            create ? 201 : 200,
          );
        }),
      );
      expect(
        (await api.publishTerms('test', '123', terms)).version,
        'Договор 2',
      );
      expect((await api.contracts('test', '123', 0)).items.single.minutes, 90);
    },
  );

  test('server flags are visible and no deadline is inferred', () {
    final row = {
      'id': 'r',
      'description': 'Тест',
      'version': 1,
      'status': 'new',
    };
    expect(RequestData.fromJson(row).summary, contains('Срок не задан'));
    final summary = RequestData.fromJson({
      ...row,
      'critical': true,
      'overdue': true,
      'due_at': '2027-03-01T10:00:00Z',
    }).summary;
    expect(summary, contains('Просрочена'));
    expect(summary, contains('Критическая'));
    expect(summary, isNot(contains('Срок не задан')));
  });
}
