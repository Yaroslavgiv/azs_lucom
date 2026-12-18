import 'dart:async';

import 'package:azs_app/app.dart';
import 'package:azs_app/core/models/app_role.dart';
import 'package:azs_app/core/models/auth_user.dart';
import 'package:azs_app/core/models/user_profile.dart';
import 'package:azs_app/core/providers/app_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('legacy operational cache provider denies access', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await expectLater(
      container.read(databaseProvider.future),
      throwsStateError,
    );
  });

  testWidgets('changing identity never opens the legacy cache', (tester) async {
    final identities = StreamController<AuthUser?>();
    addTearDown(identities.close);
    var databaseReads = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => identities.stream),
          currentUserProfileProvider.overrideWith((ref) {
            final identity = ref.watch(authStateProvider).asData?.value;
            return Stream.value(
              identity == null
                  ? null
                  : UserProfile(
                      id: identity.id,
                      email: identity.email,
                      displayName: identity.id,
                      role: AppRole.specialist,
                      status: identity.id == 'first'
                          ? AccountStatus.approved
                          : AccountStatus.pending,
                    ),
            );
          }),
          trustedAdminProvider.overrideWith((ref) async => false),
          databaseProvider.overrideWith((ref) async {
            databaseReads++;
            throw StateError('Must not open operational cache');
          }),
        ],
        child: const AzsApp(),
      ),
    );

    identities.add(const AuthUser(id: 'first', email: 'first@example.test'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Рабочие данные временно'), findsOneWidget);
    expect(databaseReads, 0);

    identities.add(const AuthUser(id: 'second', email: 'second@example.test'));
    await tester.pumpAndSettle();
    expect(find.text('Заявка на рассмотрении'), findsOneWidget);
    expect(find.textContaining('first@example.test'), findsNothing);
    expect(find.textContaining('Рабочие данные временно'), findsNothing);
    expect(databaseReads, 0);
  });
}
