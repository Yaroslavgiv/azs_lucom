import 'package:http/http.dart' as http;
import 'dart:async';
import '../../core/services/backend_outbox.dart';
import 'package:flutter_appauth/flutter_appauth.dart';

import '../../core/services/backend_api.dart';
import '../../core/models/backend_organization.dart';
import '../../core/models/backend_assignment.dart';
import '../../core/models/backend_administration.dart';
import '../../core/models/backend_station.dart';
import '../../core/models/backend_request.dart';
import '../../core/models/backend_maintenance.dart';
import '../../core/models/backend_equipment.dart';
import '../../core/models/backend_report.dart';

abstract interface class IdentitySession {
  Future<TokenResponse> signIn({required bool mfa});
  Future<TokenResponse> refresh(String refreshToken);
  Future<void> signOut(String idToken);
}

abstract interface class BrowserIdentitySession implements IdentitySession {
  Future<TokenResponse?> resume();
  void clearLocal();
}

class AppAuthIdentitySession implements IdentitySession {
  AppAuthIdentitySession(this.issuer) {
    final uri = Uri.parse(issuer);
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw ArgumentError('HTTPS issuer required');
    }
  }

  final String issuer;
  static const _clientId = 'azs-mobile';
  static const _redirect = 'com.azs.azsapp:/oauth2redirect';
  final _appAuth = const FlutterAppAuth();

  @override
  Future<TokenResponse> signIn({required bool mfa}) =>
      _appAuth.authorizeAndExchangeCode(
        AuthorizationTokenRequest(
          _clientId,
          _redirect,
          issuer: issuer,
          scopes: ['openid'],
          promptValues: mfa ? null : ['login'],
          additionalParameters: {'acr_values': mfa ? '2' : '1'},
        ),
      );

  @override
  Future<TokenResponse> refresh(String refreshToken) => _appAuth.token(
    TokenRequest(
      _clientId,
      _redirect,
      issuer: issuer,
      refreshToken: refreshToken,
      scopes: ['openid'],
    ),
  );

  @override
  Future<void> signOut(String idToken) async {
    await _appAuth.endSession(
      EndSessionRequest(
        issuer: issuer,
        idTokenHint: idToken,
        postLogoutRedirectUrl: _redirect,
      ),
    );
  }
}

/// Tokens live only in process memory, never in SQLite, preferences or logs.
/// No background refresh: the provider enforces the idle/session limits.
class BackendSession {
  BackendSession(
    this._identity,
    this._api, {
    DateTime Function()? clock,
    this.completions,
  }) : _clock = clock ?? DateTime.now;

  final IdentitySession _identity;
  final BackendApi _api;
  final DateTime Function() _clock;
  final CompletionStore? completions;
  MaintenanceOutbox? _queue;
  MaintenanceOutbox? get outbox => _queue;
  TokenResponse? _tokens;
  DateTime? _startedAt;
  DateTime? _lastActivity;

  bool get expired {
    final now = _clock();
    final startedAt = _startedAt;
    final lastActivity = _lastActivity;
    return startedAt == null ||
        lastActivity == null ||
        now.isBefore(lastActivity) ||
        now.difference(startedAt) >= const Duration(hours: 12) ||
        now.difference(lastActivity) >= const Duration(minutes: 30);
  }

  Future<BackendProfile?> restoreBrowser() async {
    final identity = _identity;
    if (identity is! BrowserIdentitySession) return null;
    try {
      final tokens = await identity.resume();
      return tokens == null ? null : await _accept(tokens);
    } catch (_) {
      clear();
      rethrow;
    }
  }

  Future<BackendProfile> signIn() async {
    clear();
    try {
      final tokens = await _identity.signIn(mfa: false);
      try {
        return await _accept(tokens);
      } on BackendApiException catch (error) {
        if (!error.mfaRequired || error.statusCode != 403) rethrow;
        return await _accept(await _identity.signIn(mfa: true));
      }
    } catch (_) {
      clear();
      rethrow;
    }
  }

  Future<BackendProfile> _accept(TokenResponse tokens) async {
    final profile = await _api.fetchProfile(_accessToken(tokens));
    _tokens = tokens;
    _startedAt = _clock();
    _lastActivity = _startedAt;
    final store = completions;
    if (store != null &&
        profile.role == 'specialist' &&
        profile.permissions.contains('maintenance.complete')) {
      _queue = MaintenanceOutbox(store, profile.id, clock: _clock);
      unawaited(retryCompletions());
    }
    return profile;
  }

  String _accessToken(TokenResponse tokens) {
    final value = tokens.accessToken;
    if (value == null ||
        value.isEmpty ||
        tokens.tokenType?.toLowerCase() != 'bearer') {
      throw const BackendApiException(401);
    }
    return value;
  }

  Future<BackendProfile> refreshProfile() => _authorized(_api.fetchProfile);

  Future<Map<StationFilter, int>> overview({
    String? managementId,
    String? departmentId,
    String? crewId,
  }) => _authorized(
    (token) => _api.overview(
      token,
      managementId: managementId,
      departmentId: departmentId,
      crewId: crewId,
    ),
  );

  Future<ResultPage<StationSummary>> fetchStations({
    String? crewId,
    String? managementId,
    String? departmentId,
    String? regionId,
    StationFilter? attention,
    int limit = 50,
    int offset = 0,
  }) => _authorized(
    (token) => _api.fetchStations(
      token,
      crewId: crewId,
      managementId: managementId,
      departmentId: departmentId,
      regionId: regionId,
      attention: attention,
      limit: limit,
      offset: offset,
    ),
  );

  Future<ResultPage<CrewSummary>> fetchCrews({
    String? managementId,
    String? departmentId,
    int offset = 0,
  }) => _authorized(
    (token) => _api.fetchCrews(
      token,
      managementId: managementId,
      departmentId: departmentId,
      offset: offset,
    ),
  );

  Future<AssignmentRecord> fetchAssignment(String stationId) =>
      _authorized((token) => _api.fetchAssignment(token, stationId));

  Future<List<AssignmentRecord>> fetchAssignmentHistory(String stationId) =>
      _authorized((token) => _api.fetchAssignmentHistory(token, stationId));

  Future<List<AssignmentTarget>> fetchSpecialists(String crewId) =>
      _authorized((token) => _api.fetchSpecialists(token, crewId));

  Future<AssignmentRecord> transferAssignment(
    String stationId,
    String expectedAssignmentId,
    String crewId,
    String specialistId,
  ) => _authorized(
    (token) => _api.transferAssignment(
      token,
      stationId,
      expectedAssignmentId,
      crewId,
      specialistId,
    ),
  );

  Future<ResultPage<AdminUser>> fetchUsers({int offset = 0}) =>
      _authorized((token) => _api.fetchUsers(token, offset: offset));

  Future<AdminUser> updateUser(AdminUser user, String role, String status) =>
      _authorized((token) => _api.updateUser(token, user, role, status));

  Future<ResultPage<ReferenceEntry>> fetchReferences({int offset = 0}) =>
      _authorized((token) => _api.fetchReferences(token, offset: offset));

  Future<ResultPage<ContractTerms>> contracts(String id, int offset) =>
      _authorized((token) => _api.contracts(token, id, offset));

  Future<ContractTerms> publishTerms(String id, ContractTerms terms) =>
      _authorized((token) => _api.publishTerms(token, id, terms));

  Future<ReferenceEntry> createReference(
    String kind,
    String code,
    String name,
  ) => _authorized((token) => _api.createReference(token, kind, code, name));

  Future<ReferenceEntry> reviseReference(ReferenceEntry entry, String name) =>
      _authorized((token) => _api.reviseReference(token, entry, name));

  Future<ReferenceEntry> archiveReference(ReferenceEntry entry) =>
      _authorized((token) => _api.archiveReference(token, entry));

  Future<StationCardData> fetchStationCard(String id) =>
      _authorized((token) => _api.fetchStationCard(token, id));

  Future<List<RegionOption>> fetchRegions() => _authorized(_api.fetchRegions);

  Future<StationCardData> createStation(
    StationFormData fields,
    String crewId,
    String specialistId,
  ) => _authorized(
    (token) => _api.createStation(token, fields, crewId, specialistId),
  );

  Future<StationCardData> updateStation(
    StationCardData card,
    StationFormData fields,
  ) => _authorized((token) => _api.updateStation(token, card, fields));

  Future<void> archiveStation(StationCardData card) =>
      _authorized((token) => _api.archiveStation(token, card));

  Future<ResultPage<EquipmentRecord>> fetchEquipment(
    String stationId,
    int offset,
  ) => _authorized(
    (token) => _api.fetchEquipment(token, stationId, offset),
    allowRetry: true,
  );

  Future<ResultPage<ReferenceEntry>> fetchEquipmentCategories(int offset) =>
      _authorized(
        (token) => _api.fetchEquipmentCategories(token, offset),
        allowRetry: true,
      );

  Future<EquipmentRecord> saveEquipment(
    String stationId,
    String id,
    EquipmentFields fields, {
    int? expectedVersion,
  }) => _authorized(
    (token) => _api.saveEquipment(
      token,
      stationId,
      id,
      fields,
      expectedVersion: expectedVersion,
    ),
    allowRetry: true,
  );

  Future<ResultPage<EquipmentEvent>> fetchEquipmentHistory(
    String stationId,
    int offset, {
    String? equipmentId,
  }) => _authorized(
    (token) => _api.fetchEquipmentHistory(
      token,
      stationId,
      offset,
      equipmentId: equipmentId,
    ),
    allowRetry: true,
  );

  Future<EquipmentEvent> addEquipmentEvent(
    String stationId,
    String equipmentId,
    EquipmentEventInput input,
  ) => _authorized(
    (token) => _api.addEquipmentEvent(token, stationId, equipmentId, input),
    allowRetry: true,
  );

  Future<MaintenancePage> fetchMaintenance(MaintenanceQuery query) async {
    final page = await _authorized(
      (token) => _api.fetchMaintenance(token, query),
    );
    final queue = _queue;
    if (queue == null) return page;
    final local = await queue.store.conflictsById(queue.owner, [
      for (final row in page.items) row.id,
    ]);
    return MaintenancePage(
      page.items,
      page.total,
      page.currentMonth,
      localConflicts: local,
    );
  }

  Future<MaintenanceCycle> completeMaintenance(MaintenanceCycle cycle) {
    final queue = _queue;
    if (queue == null) {
      return _authorized((token) => _api.completeMaintenance(token, cycle));
    }
    if (expired || queue.owner != cycle.assigneeId) {
      throw const BackendApiException(403);
    }
    return queue.submit(cycle, (id, version) {
      if (_queue != queue) throw const BackendApiException(401);
      return _authorized(
        (token) => _api.sendCompletion(token, id, version),
        allowRetry: true,
      );
    });
  }

  /// Replay only with a still-valid access token. No extension of idle time.
  Future<void> retryCompletions() async {
    final tokens = _tokens;
    final queue = _queue;
    if (queue == null || tokens == null || expired) return;
    try {
      await queue.flush((id, version) {
        if (_queue != queue ||
            tokens != _tokens ||
            expired ||
            tokens.accessTokenExpirationDateTime?.isAfter(_clock()) != true) {
          throw const CompletionPending();
        }
        return _api.sendCompletion(_accessToken(tokens), id, version);
      });
    } on BackendApiException catch (error) {
      if (_queue == queue && {401, 403}.contains(error.statusCode)) clear();
    } on CompletionPending {
      // Wait for the next explicit authenticated action to renew the token.
    } catch (_) {
      // Local storage failures must never imply server confirmation.
      if (_queue == queue) queue.storageError.value = true;
    }
  }

  Future<ReportPage> fetchReport(ReportQuery query) =>
      _authorized((token) => _api.fetchReport(token, query));

  Future<ResultPage<RequestData>> fetchRequests(String stationId, int offset) =>
      _authorized((token) => _api.fetchRequests(token, stationId, offset));

  Future<RequestDetailData> fetchRequest(String id) =>
      _authorized((token) => _api.fetchRequest(token, id));

  Future<ResultPage<ReferenceEntry>> fetchRequestCategories(int offset) =>
      _authorized((token) => _api.fetchRequestCategories(token, offset));

  Future<RequestData> createRequest(
    String stationId,
    String commandId,
    String categoryId,
    String description,
  ) => _authorized(
    (token) => _api.createRequest(
      token,
      stationId,
      commandId,
      categoryId,
      description,
    ),
  );

  Future<RequestData> actOnRequest(
    RequestData row,
    String commandId,
    String action,
    String? text,
  ) => _authorized(
    (token) => _api.actOnRequest(token, row, commandId, action, text),
  );

  Future<T> _authorized<T>(
    Future<T> Function(String) request, {
    bool allowRetry = false,
  }) async {
    final tokens = _tokens;
    if (tokens == null || expired) {
      clear();
      throw const BackendApiException(401);
    }
    try {
      final expiration = tokens.accessTokenExpirationDateTime;
      if (expiration == null || !expiration.isAfter(_clock())) {
        final refreshToken = tokens.refreshToken;
        if (refreshToken == null || refreshToken.isEmpty) {
          throw const BackendApiException(401);
        }
        // Replace the entire token response; never reuse an old refresh token.
        _tokens = await _identity.refresh(refreshToken);
      }
      final result = await request(_accessToken(_tokens!));
      _lastActivity = _clock();
      return result;
    } on BackendApiException catch (error) {
      if (error.statusCode != 409 &&
          error.statusCode != 422 &&
          (!allowRetry || {401, 403}.contains(error.statusCode))) {
        clear();
      }
      rethrow;
    } catch (error) {
      if (!allowRetry ||
          (error is! TimeoutException && error is! http.ClientException)) {
        clear();
      }
      rethrow;
    }
  }

  Future<void> signOut() async {
    final idToken = _tokens?.idToken;
    _clearSession();
    try {
      if (idToken != null) await _identity.signOut(idToken);
    } finally {
      clear();
    }
  }

  void clear() {
    _clearSession();
    final identity = _identity;
    if (identity is BrowserIdentitySession) identity.clearLocal();
  }

  void _clearSession() {
    _queue?.close();
    _queue = null;
    _tokens = null;
    _startedAt = null;
    _lastActivity = null;
  }
}
