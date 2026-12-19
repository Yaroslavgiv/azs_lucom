import 'package:flutter_appauth/flutter_appauth.dart';

import '../../core/services/backend_api.dart';
import '../../core/models/backend_organization.dart';
import '../../core/models/backend_assignment.dart';
import '../../core/models/backend_administration.dart';
import '../../core/models/backend_station.dart';
import '../../core/models/backend_request.dart';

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
  BackendSession(this._identity, this._api, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final IdentitySession _identity;
  final BackendApi _api;
  final DateTime Function() _clock;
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

  Future<ResultPage<StationSummary>> fetchStations({
    String? crewId,
    String? managementId,
    String? departmentId,
    String? regionId,
    int limit = 50,
    int offset = 0,
  }) => _authorized(
    (token) => _api.fetchStations(
      token,
      crewId: crewId,
      managementId: managementId,
      departmentId: departmentId,
      regionId: regionId,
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

  Future<T> _authorized<T>(Future<T> Function(String) request) async {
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
      if (error.statusCode != 409 && error.statusCode != 422) clear();
      rethrow;
    } catch (_) {
      clear();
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
    _tokens = null;
    _startedAt = null;
    _lastActivity = null;
  }
}
