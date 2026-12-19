import 'package:azs_app/core/services/backend_api.dart';
import 'package:azs_app/features/backend_auth/session.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeIdentity implements IdentitySession {
  FakeIdentity(this.clock);
  final DateTime Function() clock;
  final List<bool> logins = [];
  int refreshes = 0;
  bool signedOut = false;

  TokenResponse token(String value) => TokenResponse(
    value,
    'refresh',
    clock().add(const Duration(minutes: 5)),
    'id',
    'Bearer',
    ['openid'],
    null,
  );

  @override
  Future<TokenResponse> signIn({required bool mfa}) async {
    logins.add(mfa);
    return token(mfa ? 'two' : 'one');
  }

  @override
  Future<TokenResponse> refresh(String refreshToken) async {
    refreshes++;
    return token('one');
  }

  @override
  Future<void> signOut(String idToken) async {
    signedOut = true;
  }
}

void main() {
  test('API forces MFA step-up and logout clears in-memory tokens', () async {
    final identity = FakeIdentity(DateTime.now);
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/me');
      expect(request.followRedirects, false);
      if (request.headers['Authorization'] == 'Bearer one') {
        return http.Response('', 403, headers: {'x-azs-mfa-required': 'true'});
      }
      return http.Response(
        '{"id":"test","role":"manager","permissions":["profile.read"]}',
        200,
      );
    });
    final session = BackendSession(
      identity,
      BackendApi(baseUri: Uri.parse('https://api.test'), client: client),
    );
    expect((await session.signIn()).role, 'manager');
    expect(identity.logins, [false, true]);
    await session.signOut();
    expect(identity.signedOut, true);
    expect(session.expired, true);
    await expectLater(
      session.refreshProfile(),
      throwsA(isA<BackendApiException>()),
    );
  });

  test('Refresh on action only; idle timeout fails closed', () async {
    var now = DateTime.utc(2027);
    final identity = FakeIdentity(() => now);
    final client = MockClient(
      (_) async => http.Response(
        '{"id":"test","role":"specialist","permissions":["profile.read"]}',
        200,
      ),
    );
    final session = BackendSession(
      identity,
      BackendApi(baseUri: Uri.parse('https://api.test'), client: client),
      clock: () => now,
    );
    await session.signIn();
    now = now.add(const Duration(minutes: 6));
    expect(identity.refreshes, 0);
    await session.refreshProfile();
    expect(identity.refreshes, 1);
    now = now.add(const Duration(minutes: 30));
    await expectLater(
      session.refreshProfile(),
      throwsA(isA<BackendApiException>()),
    );
    expect(identity.refreshes, 1);
  });

  test(
    'Browser callback is checked by API; logout clears both copies',
    () async {
      final identity = FakeBrowserIdentity(DateTime.now);
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer browser');
        return http.Response(
          '{"id":"test","role":"manager","permissions":["profile.read"]}',
          200,
        );
      });
      final session = BackendSession(
        identity,
        BackendApi(baseUri: Uri.parse('https://api.test'), client: client),
      );
      expect((await session.restoreBrowser())?.role, 'manager');
      await session.signOut();
      expect(identity.signedOut, true);
      expect(identity.cleared, true);
      expect(session.expired, true);
    },
  );

  test('API refuses plaintext and failed authentication', () async {
    final client = MockClient((_) async => http.Response('', 401));
    expect(
      () => BackendApi(baseUri: Uri.parse('http://api.test'), client: client),
      throwsArgumentError,
    );
    final session = BackendSession(
      FakeIdentity(DateTime.now),
      BackendApi(baseUri: Uri.parse('https://api.test'), client: client),
    );
    await expectLater(session.signIn(), throwsA(isA<BackendApiException>()));
    expect(session.expired, true);
  });
}

class FakeBrowserIdentity extends FakeIdentity
    implements BrowserIdentitySession {
  FakeBrowserIdentity(super.clock);
  bool cleared = false;

  @override
  Future<TokenResponse?> resume() async => token('browser');

  @override
  void clearLocal() => cleared = true;

  @override
  Future<void> signOut(String idToken) async {
    expect(cleared, false);
    await super.signOut(idToken);
  }
}
