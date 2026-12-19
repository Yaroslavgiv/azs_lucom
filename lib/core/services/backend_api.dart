import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/backend_organization.dart';

class BackendApiException implements Exception {
  const BackendApiException(this.statusCode, {this.mfaRequired = false});

  final int statusCode;
  final bool mfaRequired;
}

class BackendProfile {
  const BackendProfile({
    required this.id,
    required this.role,
    required this.permissions,
  });

  factory BackendProfile.fromJson(Map<String, dynamic> json) {
    return BackendProfile(
      id: json['id'] as String,
      role: json['role'] as String,
      permissions: Set<String>.unmodifiable(
        (json['permissions'] as List<dynamic>).cast<String>(),
      ),
    );
  }

  final String id;
  final String role;
  final Set<String> permissions;
}

class BackendApi {
  BackendApi({required Uri baseUri, required http.Client client})
    : _baseUri = baseUri,
      _client = client {
    if (baseUri.scheme != 'https' ||
        baseUri.host.isEmpty ||
        baseUri.userInfo.isNotEmpty) {
      throw ArgumentError('HTTPS API URL required');
    }
  }

  final Uri _baseUri;
  final http.Client _client;

  Future<BackendProfile> fetchProfile(String accessToken) async =>
      BackendProfile.fromJson(await _get('/api/v1/me', accessToken));

  Future<ResultPage<StationSummary>> fetchStations(
    String token, {
    String? crewId,
    String? managementId,
    String? departmentId,
    int offset = 0,
  }) async => ResultPage.fromJson(
    await _get(
      '/api/v1/stations',
      token,
      query: {
        'limit': '50',
        'offset': '$offset',
        'crew_id': ?crewId,
        'management_id': ?managementId,
        'department_id': ?departmentId,
      },
    ),
    StationSummary.fromJson,
  );

  Future<ResultPage<CrewSummary>> fetchCrews(
    String token, {
    String? managementId,
    String? departmentId,
    int offset = 0,
  }) async => ResultPage.fromJson(
    await _get(
      '/api/v1/organization/crews',
      token,
      query: {
        'limit': '50',
        'offset': '$offset',
        'management_id': ?managementId,
        'department_id': ?departmentId,
      },
    ),
    CrewSummary.fromJson,
  );

  Future<Map<String, dynamic>> _get(
    String path,
    String accessToken, {
    Map<String, String>? query,
  }) async {
    final request =
        http.Request(
            'GET',
            _baseUri.resolve(path).replace(queryParameters: query),
          )
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $accessToken'
          ..headers['Accept'] = 'application/json';
    final response = await (() async {
      final streamed = await _client.send(request);
      return http.Response.fromStream(streamed);
    })().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw BackendApiException(
        response.statusCode,
        mfaRequired: response.headers['x-azs-mfa-required'] == 'true',
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }
}
