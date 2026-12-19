import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers/auth_providers.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'features/admin/manager_admin_page.dart';
import 'features/auth/login_page.dart';
import 'features/auth/pending_approval_page.dart';
import 'shared/widgets/app_background.dart';

class AzsApp extends ConsumerWidget {
  const AzsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authStateProvider);
    final userId = auth.asData?.value?.id;
    final canAdminister =
        userId != null && ref.watch(trustedAdminProvider).asData?.value == true;

    // Identity or privilege changes discard all routes, including admin dialogs.
    return MaterialApp(
      key: ValueKey((userId, canAdminister)),
      title: 'АЗС — заявки и ТО',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: auth.when(
        skipLoadingOnRefresh: false,
        skipLoadingOnReload: false,
        data: (user) {
          if (user == null) return const LoginPage();
          return _AuthenticatedHome(userId: user.id);
        },
        loading: () => const _LoadingScreen(),
        error: (_, _) =>
            const _AccessPaused(message: 'Не удалось подтвердить авторизацию.'),
      ),
    );
  }
}

class _AuthenticatedHome extends ConsumerWidget {
  const _AuthenticatedHome({required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(currentUserProfileProvider);

    return profileAsync.when(
      skipLoadingOnRefresh: false,
      loading: () => const _LoadingScreen(),
      error: (_, _) => const _AccessPaused(
        message: 'Не удалось подтвердить профиль на сервере.',
      ),
      data: (profile) {
        if (profile == null || profile.id != userId) {
          return const _AccessPaused(
            message: 'Для подтверждения профиля требуется подключение.',
          );
        }
        if (!profile.canAccessApp) {
          return PendingApprovalPage(profile: profile);
        }

        // Fail closed until organizational scopes and scoped synchronization
        // are implemented. Never open the shared legacy SQLite cache.
        if (ref.watch(trustedAdminProvider).asData?.value == true) {
          return const AppBackground(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: ManagerAdminPage(),
            ),
          );
        }
        return const _AccessPaused(
          message:
              'Рабочие данные временно недоступны до внедрения '
              'разграничения доступа. Обратитесь к администратору.',
        );
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const AppBackground(
      child: Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}

class _AccessPaused extends ConsumerWidget {
  const _AccessPaused({required this.message});

  final String message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppBackground(
      child: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () async {
                    await ref.read(authRepositoryProvider).signOut();
                  },
                  child: const Text('Выйти'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
