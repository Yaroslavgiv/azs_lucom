import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/backend_organization.dart';
import '../models/backend_assignment.dart';
import '../models/backend_administration.dart';
import '../models/backend_station.dart';
import '../models/backend_request.dart';
import '../models/backend_maintenance.dart';
import '../models/backend_equipment.dart';
import '../models/backend_report.dart';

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

  Future<ReportPage> fetchReport(String token, ReportQuery query) async =>
      ReportPage.fromJson(
        query,
        await _get(
          '/api/v1/reports/${query.kind.name}',
          token,
          query: query.params(),
        ),
      );

  Future<BackendProfile> fetchProfile(String accessToken) async =>
      BackendProfile.fromJson(await _get('/api/v1/me', accessToken));

  Future<Map<StationFilter, int>> overview(
    String token, {
    String? managementId,
    String? departmentId,
    String? crewId,
  }) async {
    final counts = await _get(
      '/api/v1/overview',
      token,
      query: {
        'crew_id': ?crewId,
        'management_id': ?managementId,
        'department_id': ?departmentId,
      },
    );
    return {
      for (final item in StationFilter.values) item: counts[item.name] as int,
    };
  }

  Future<ResultPage<StationSummary>> fetchStations(
    String token, {
    String? crewId,
    String? managementId,
    String? departmentId,
    String? regionId,
    StationFilter? attention,
    int limit = 50,
    int offset = 0,
  }) async => ResultPage.fromJson(
    await _get(
      '/api/v1/stations',
      token,
      query: {
        'limit': '$limit',
        'offset': '$offset',
        'crew_id': ?crewId,
        'region_id': ?regionId,
        'attention': ?attention?.name,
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

  String _assignmentPath(String stationId) =>
      '/api/v1/stations/${Uri.encodeComponent(stationId)}/assignment';

  Future<AssignmentRecord> fetchAssignment(
    String token,
    String stationId,
  ) async =>
      AssignmentRecord.fromJson(await _get(_assignmentPath(stationId), token));

  Future<List<AssignmentRecord>> fetchAssignmentHistory(
    String token,
    String stationId,
  ) async {
    final result = await _request(
      'GET',
      '${_assignmentPath(stationId)}/history',
      token,
    );
    return (result as List<dynamic>)
        .map((item) => AssignmentRecord.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<List<AssignmentTarget>> fetchSpecialists(
    String token,
    String crewId,
  ) async {
    final result = await _request(
      'GET',
      '/api/v1/organization/crews/${Uri.encodeComponent(crewId)}/specialists',
      token,
    );
    return (result as List<dynamic>)
        .map((item) => AssignmentTarget.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<AssignmentRecord> transferAssignment(
    String token,
    String stationId,
    String expectedAssignmentId,
    String crewId,
    String specialistId,
  ) async => AssignmentRecord.fromJson(
    await _request(
          'POST',
          _assignmentPath(stationId),
          token,
          body: {
            'expected_assignment_id': expectedAssignmentId,
            'crew_id': crewId,
            'specialist_id': specialistId,
          },
        )
        as Map<String, dynamic>,
  );

  Future<ResultPage<AdminUser>> fetchUsers(
    String token, {
    int offset = 0,
  }) async => ResultPage.fromJson(
    await _get(
      '/api/v1/admin/users',
      token,
      query: {'limit': '50', 'offset': '$offset'},
    ),
    AdminUser.fromJson,
  );

  Future<AdminUser> updateUser(
    String token,
    AdminUser user,
    String role,
    String status,
  ) async => AdminUser.fromJson(
    await _request(
          'PATCH',
          '/api/v1/admin/users/${Uri.encodeComponent(user.id)}',
          token,
          body: {
            'role': role,
            'status': status,
            'expected_version': user.version,
          },
        )
        as Map<String, dynamic>,
  );

  Future<ResultPage<ReferenceEntry>> fetchReferences(
    String token, {
    int offset = 0,
  }) async => ResultPage.fromJson(
    await _get(
      '/api/v1/references',
      token,
      query: {'limit': '50', 'offset': '$offset'},
    ),
    ReferenceEntry.fromJson,
  );

  String _contracts(String id) =>
      '/api/v1/admin/references/${Uri.encodeComponent(id)}/contracts';

  Future<ResultPage<ContractTerms>> contracts(
    String token,
    String id,
    int offset,
  ) async => ResultPage.fromJson(
    await _get(_contracts(id), token, query: {'offset': '$offset'}),
    ContractTerms.fromJson,
  );

  Future<ContractTerms> publishTerms(
    String token,
    String id,
    ContractTerms terms,
  ) async => ContractTerms.fromJson(
    await _request('POST', _contracts(id), token, body: terms.toJson())
        as Map<String, dynamic>,
  );

  Future<ReferenceEntry> createReference(
    String token,
    String kind,
    String code,
    String name,
  ) async => ReferenceEntry.fromJson(
    await _request(
          'POST',
          '/api/v1/admin/references',
          token,
          body: {'kind': kind, 'code': code, 'name': name},
        )
        as Map<String, dynamic>,
  );

  Future<ReferenceEntry> reviseReference(
    String token,
    ReferenceEntry entry,
    String name,
  ) async => ReferenceEntry.fromJson(
    await _request(
          'POST',
          '/api/v1/admin/references/${Uri.encodeComponent(entry.id)}/revision',
          token,
          body: {'name': name, 'expected_version': entry.version},
        )
        as Map<String, dynamic>,
  );

  Future<ReferenceEntry> archiveReference(
    String token,
    ReferenceEntry entry,
  ) async => ReferenceEntry.fromJson(
    await _request(
          'POST',
          '/api/v1/admin/references/${Uri.encodeComponent(entry.id)}/archive',
          token,
          body: {'expected_version': entry.version},
        )
        as Map<String, dynamic>,
  );

  String _stationPath(String id) =>
      '/api/v1/stations/${Uri.encodeComponent(id)}';

  Future<StationCardData> fetchStationCard(String token, String id) async =>
      StationCardData.fromJson(await _get('${_stationPath(id)}/card', token));

  Future<List<RegionOption>> fetchRegions(String token) async {
    final rows = await _request('GET', '/api/v1/station-regions', token);
    return (rows as List<dynamic>)
        .map((row) => RegionOption.fromJson(row as Map<String, dynamic>))
        .toList();
  }

  Future<StationCardData> createStation(
    String token,
    StationFormData fields,
    String crewId,
    String specialistId,
  ) async => StationCardData.fromJson(
    await _request(
          'POST',
          '/api/v1/stations',
          token,
          body: {
            ...fields.toJson(),
            'crew_id': crewId,
            'specialist_id': specialistId,
          },
        )
        as Map<String, dynamic>,
  );

  Future<StationCardData> updateStation(
    String token,
    StationCardData card,
    StationFormData fields,
  ) async => StationCardData.fromJson(
    await _request(
          'PATCH',
          _stationPath(card.id),
          token,
          body: {...fields.toJson(), 'expected_version': card.version},
        )
        as Map<String, dynamic>,
  );

  Future<void> archiveStation(String token, StationCardData card) async {
    await _request(
      'POST',
      '${_stationPath(card.id)}/archive',
      token,
      body: {'expected_version': card.version},
    );
  }

  String _equipmentPath(String stationId) =>
      '${_stationPath(stationId)}/equipment';

  Future<ResultPage<EquipmentRecord>> fetchEquipment(
    String token,
    String stationId,
    int offset,
  ) async => ResultPage.fromJson(
    await _get(
      _equipmentPath(stationId),
      token,
      query: {'offset': '$offset', 'limit': '50'},
    ),
    EquipmentRecord.fromJson,
  );

  Future<ResultPage<ReferenceEntry>> fetchEquipmentCategories(
    String token,
    int offset,
  ) async => ResultPage.fromJson(
    await _get(
      '/api/v1/references',
      token,
      query: {'kind': 'equipment', 'offset': '$offset', 'limit': '50'},
    ),
    ReferenceEntry.fromJson,
  );

  Future<EquipmentRecord> saveEquipment(
    String token,
    String stationId,
    String id,
    EquipmentFields fields, {
    int? expectedVersion,
  }) async {
    final path = _equipmentPath(stationId);
    final create = expectedVersion == null;
    final result = await _request(
      create ? 'POST' : 'PATCH',
      create ? path : '$path/${Uri.encodeComponent(id)}',
      token,
      body: {
        ...fields.toJson(),
        if (create) 'id': id else 'expected_version': expectedVersion,
      },
    );
    return EquipmentRecord.fromJson(result as Map<String, dynamic>);
  }

  Future<ResultPage<EquipmentEvent>> fetchEquipmentHistory(
    String token,
    String stationId,
    int offset, {
    String? equipmentId,
  }) async => ResultPage.fromJson(
    await _get(
      '${_equipmentPath(stationId)}/history',
      token,
      query: {'offset': '$offset', 'limit': '50', 'equipment_id': ?equipmentId},
    ),
    EquipmentEvent.fromJson,
  );

  Future<EquipmentEvent> addEquipmentEvent(
    String token,
    String stationId,
    String equipmentId,
    EquipmentEventInput input,
  ) async => EquipmentEvent.fromJson(
    await _request(
          'POST',
          '${_equipmentPath(stationId)}/${Uri.encodeComponent(equipmentId)}/events',
          token,
          body: input.toJson(),
        )
        as Map<String, dynamic>,
  );

  Future<MaintenancePage> fetchMaintenance(
    String token,
    MaintenanceQuery query,
  ) async => MaintenancePage.fromJson(
    await _get('/api/v1/maintenance', token, query: query.toParams()),
  );

  Future<MaintenanceCycle> completeMaintenance(
    String token,
    MaintenanceCycle cycle,
  ) => sendCompletion(token, cycle.id, cycle.version);

  Future<MaintenanceCycle> sendCompletion(
    String token,
    String id,
    int version,
  ) async => MaintenanceCycle.fromJson(
    await _request(
          'POST',
          '/api/v1/maintenance/${Uri.encodeComponent(id)}/complete',
          token,
          body: {'version': version},
        )
        as Map<String, dynamic>,
  );

  Future<ResultPage<RequestData>> fetchRequests(
    String token,
    String stationId,
    int offset,
  ) async => ResultPage.fromJson(
    await _get(
      '${_stationPath(stationId)}/requests',
      token,
      query: {'offset': '$offset', 'limit': '50'},
    ),
    RequestData.fromJson,
  );

  Future<RequestDetailData> fetchRequest(String token, String id) async =>
      RequestDetailData.fromJson(
        await _get('/api/v1/requests/${Uri.encodeComponent(id)}', token),
      );

  Future<ResultPage<ReferenceEntry>> fetchRequestCategories(
    String token,
    int offset,
  ) async => ResultPage.fromJson(
    await _get(
      '/api/v1/references',
      token,
      query: {'kind': 'request_category', 'offset': '$offset', 'limit': '50'},
    ),
    ReferenceEntry.fromJson,
  );

  Future<RequestData> createRequest(
    String token,
    String stationId,
    String commandId,
    String categoryId,
    String description,
  ) async => RequestData.fromJson(
    await _request(
          'POST',
          '${_stationPath(stationId)}/requests',
          token,
          body: {
            'command_id': commandId,
            'category_id': categoryId,
            'description': description,
          },
        )
        as Map<String, dynamic>,
  );

  Future<RequestData> actOnRequest(
    String token,
    RequestData row,
    String commandId,
    String action,
    String? text,
  ) async => RequestData.fromJson(
    await _request(
          'POST',
          '/api/v1/requests/${Uri.encodeComponent(row.id)}/commands',
          token,
          body: {
            'command_id': commandId,
            'expected_version': row.version,
            'action': action,
            'text': text,
          },
        )
        as Map<String, dynamic>,
  );

  Future<Map<String, dynamic>> _get(
    String path,
    String accessToken, {
    Map<String, String>? query,
  }) async =>
      await _request('GET', path, accessToken, query: query)
          as Map<String, dynamic>;

  Future<dynamic> _request(
    String method,
    String path,
    String accessToken, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    final request =
        http.Request(
            method,
            _baseUri.resolve(path).replace(queryParameters: query),
          )
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $accessToken'
          ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await (() async {
      final streamed = await _client.send(request);
      return http.Response.fromStream(streamed);
    })().timeout(const Duration(seconds: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendApiException(
        response.statusCode,
        mfaRequired: response.headers['x-azs-mfa-required'] == 'true',
      );
    }
    if (response.statusCode == 204) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }
}
