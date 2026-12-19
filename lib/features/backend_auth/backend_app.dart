import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/services/backend_api.dart';
import 'session.dart';

final backendSessionProvider = Provider<BackendSession>((ref) {
  const issuer = String.fromEnvironment('AZS_OIDC_ISSUER');
  const apiUrl = String.fromEnvironment('AZS_API_URL');
  final client = http.Client();
  ref.onDispose(client.close);
  final session = BackendSession(
    AppAuthIdentitySession(issuer),
    BackendApi(baseUri: Uri.parse(apiUrl), client: client),
  );
  ref.onDispose(session.clear);
  return session;
});

class BackendApp extends StatelessWidget {
  const BackendApp({super.key});

  @override
  Widget build(BuildContext context) {
    const issuer = String.fromEnvironment('AZS_OIDC_ISSUER');
    const apiUrl = String.fromEnvironment('AZS_API_URL');
    bool https(String value) {
      final uri = Uri.tryParse(value);
      return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty;
    }

    final supported =
        !kIsWeb &&
        {
          TargetPlatform.android,
          TargetPlatform.iOS,
        }.contains(defaultTargetPlatform);
    return MaterialApp(
      title: 'АЗС',
      theme: ThemeData(colorSchemeSeed: Colors.deepOrange, useMaterial3: true),
      home: !supported || !https(issuer) || !https(apiUrl)
          ? const Scaffold(
              body: Center(
                child: Text(
                  'Платформа или HTTPS-конфигурация не поддерживается.',
                ),
              ),
            )
          : const BackendProfileScreen(),
    );
  }
}

class BackendProfileScreen extends ConsumerStatefulWidget {
  const BackendProfileScreen({super.key});

  @override
  ConsumerState<BackendProfileScreen> createState() =>
      _BackendProfileScreenState();
}

class _BackendProfileScreenState extends ConsumerState<BackendProfileScreen>
    with WidgetsBindingObserver {
  BackendProfile? _profile;
  String? _error;
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _checkExpiry());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkExpiry();
  }

  void _checkExpiry() {
    if (!_busy &&
        _profile != null &&
        ref.read(backendSessionProvider).expired) {
      ref.read(backendSessionProvider).clear();
      setState(() {
        _profile = null;
        _error = 'Сессия истекла. Войдите снова.';
      });
    }
  }

  Future<void> _execute(Future<BackendProfile?> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _profile = null;
    });
    try {
      final profile = await operation();
      if (mounted) setState(() => _profile = profile);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось подтвердить сессию. Войдите снова.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final role = switch (profile?.role) {
      'specialist' => 'Специалист',
      'manager' => 'Руководитель',
      'admin' => 'Администратор',
      _ => 'Неизвестная роль',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('АЗС — тестовый сервер')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy) const CircularProgressIndicator(),
              if (_error != null) Text(_error!),
              if (!_busy && profile == null)
                FilledButton(
                  onPressed: () =>
                      _execute(ref.read(backendSessionProvider).signIn),
                  child: const Text('Войти через Keycloak'),
                ),
              if (profile != null) ...[
                Text(role, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                const Text('Сервер подтвердил доступ к профилю.'),
                OutlinedButton(
                  onPressed: () =>
                      _execute(ref.read(backendSessionProvider).refreshProfile),
                  child: const Text('Проверить сессию'),
                ),
                TextButton(
                  onPressed: () => _execute(() async {
                    await ref.read(backendSessionProvider).signOut();
                    return null;
                  }),
                  child: const Text('Выйти'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
