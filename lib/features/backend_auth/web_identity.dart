import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter_appauth/flutter_appauth.dart';

import 'session.dart';

@JS('azsIdentity.initialize')
external JSPromise<JSString?> _initialize(JSString issuer);

@JS('azsIdentity.login')
external JSPromise<JSString?> _login();

@JS('azsIdentity.refresh')
external JSPromise<JSString?> _refresh();

@JS('azsIdentity.logout')
external JSPromise<JSAny?> _logout();

@JS('azsIdentity.clear')
external void _clear();

IdentitySession createWebIdentity(String issuer) => _BrowserIdentity(issuer);

class _BrowserIdentity implements BrowserIdentitySession {
  _BrowserIdentity(this._issuer);
  final String _issuer;

  TokenResponse _decode(JSString? value) {
    if (value == null) throw StateError('Identity response unavailable');
    final json = jsonDecode(value.toDart) as Map<String, dynamic>;
    return TokenResponse(
      json['accessToken'] as String,
      json['refreshToken'] as String,
      DateTime.fromMillisecondsSinceEpoch(
        json['expiresAt'] as int,
        isUtc: true,
      ),
      json['idToken'] as String,
      'Bearer',
      ['openid'],
      null,
    );
  }

  @override
  Future<TokenResponse?> resume() async {
    final result = await _initialize(_issuer.toJS).toDart;
    return result == null ? null : _decode(result);
  }

  @override
  Future<TokenResponse> signIn({required bool mfa}) async {
    await _initialize(_issuer.toJS).toDart;
    return _decode(await _login().toDart);
  }

  @override
  Future<TokenResponse> refresh(String refreshToken) async =>
      _decode(await _refresh().toDart);

  @override
  Future<void> signOut(String idToken) async {
    await _logout().toDart;
  }

  @override
  void clearLocal() => _clear();
}
