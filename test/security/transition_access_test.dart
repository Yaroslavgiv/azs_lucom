import 'package:azs_app/features/backend_auth/backend_app.dart';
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

  testWidgets('no legacy fallback when API configuration is missing', (
    tester,
  ) async {
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWith((ref) async {
            reads++;
            throw StateError('Legacy cache must stay closed');
          }),
        ],
        child: const BackendApp(),
      ),
    );
    expect(find.textContaining('HTTPS'), findsOneWidget);
    expect(reads, 0);
  });
}
