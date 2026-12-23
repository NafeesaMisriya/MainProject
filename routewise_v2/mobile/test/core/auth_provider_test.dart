import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:routewise_v2/core/auth/auth_provider.dart';
import 'package:routewise_v2/core/auth/auth_state.dart';
import 'package:routewise_v2/core/network/client_id_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('AuthController & ClientIdStore', () {
    test('persists a stable guest client ID across restarts', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final container1 = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container1.dispose);

      final id1 = await container1
          .read(authProvider.notifier)
          .ensureInitialized();
      expect(isValidGuestClientId(id1), isTrue);
      expect(container1.read(authProvider).mode, AuthMode.guest);

      // Simulate cold app restart using the same SharedPreferences store.
      final container2 = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container2.dispose);

      final id2 = await container2
          .read(authProvider.notifier)
          .ensureInitialized();
      expect(id2, equals(id1));
    });

    test(
      'regenerates guest client ID if persisted value is malformed',
      () async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesClientIdStore.storageKey: 'bad id!!/../etc',
        });
        final prefs = await SharedPreferences.getInstance();
        final store = SharedPreferencesClientIdStore(prefs);

        final id = await store.getOrCreateClientId();
        expect(isValidGuestClientId(id), isTrue);
        expect(id, startsWith('guest-'));
      },
    );

    test(
      'transitions between guest and authenticated without exposing tokens',
      () async {
        final container = ProviderContainer(
          overrides: [
            clientIdStoreProvider.overrideWithValue(
              InMemoryClientIdStore(initialId: 'guest-stable-42'),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(authProvider.notifier).ensureInitialized();
        container
            .read(authProvider.notifier)
            .setAuthenticated(
              userId: 'uid-traveler-7',
              idToken: 'super-secret-jwt-token',
              displayName: 'Amina',
            );

        final authed = container.read(authProvider);
        expect(authed.isAuthenticated, isTrue);
        expect(authed.identityLabel, 'Amina');
        expect(authed.toString(), isNot(contains('super-secret-jwt-token')));

        await container.read(authProvider.notifier).signOut();
        final guestAgain = container.read(authProvider);
        expect(guestAgain.isAuthenticated, isFalse);
        expect(guestAgain.mode, AuthMode.guest);
        expect(guestAgain.guestClientId, 'guest-stable-42');
        expect(guestAgain.idToken, isNull);
      },
    );

    test('rejects empty credentials on setAuthenticated', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        () => container
            .read(authProvider.notifier)
            .setAuthenticated(userId: ' ', idToken: 'tok'),
        throwsArgumentError,
      );
    });
  });
}
