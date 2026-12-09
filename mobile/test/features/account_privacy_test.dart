import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/auth/auth_service.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/account_repository.dart';
import 'package:routewise/features/settings/presentation/settings_screen.dart';

class _FakeAuthService implements AuthService {
  AuthSession _session = const AuthSession.guest();
  int deleteCalls = 0;

  @override
  Future<AuthSession> currentSession() async => _session;

  @override
  Future<SignInResult> signInWithGoogle() async {
    _session = const AuthSession(
      isAuthenticated: true,
      uid: 'uid-z8',
      displayName: 'Ananya',
      idToken: 'fake-id-token',
    );
    return (session: _session, error: null);
  }

  @override
  Future<void> signOut() async {
    _session = const AuthSession.guest();
  }

  @override
  Future<DeleteAuthResult> deleteAuthAccount() async {
    deleteCalls += 1;
    _session = const AuthSession.guest();
    return (deleted: true, requiresRecentLogin: false, error: null);
  }
}

class _FakeAccountRepository extends AccountRepository {
  _FakeAccountRepository() : super(Dio());

  int consentCalls = 0;
  int exportCalls = 0;
  int deleteCalls = 0;
  int migrateCalls = 0;

  @override
  Future<bool> migrateGuestToAccount({
    required String guestClientId,
    UserPreferences? localPreferences,
    String? idToken,
  }) async {
    migrateCalls += 1;
    return true;
  }

  @override
  Future<bool> recordConsent({
    required String policyVersion,
    String? idToken,
  }) async {
    consentCalls += 1;
    return true;
  }

  @override
  Future<String> exportDataPrettyJson({String? idToken}) async {
    exportCalls += 1;
    return '{\n  "location_history_stored": false,\n  "tier": "user"\n}';
  }

  @override
  Future<bool> deleteAccountAndData({String? idToken}) async {
    deleteCalls += 1;
    return true;
  }
}

void main() {
  testWidgets(
    'Phase Z8: Google Sign-In, Privacy Policy Consent, Data Export, and Delete Account & Data',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'routewise_onboarding_completed': true,
      });

      final fakeAuth = _FakeAuthService();
      final fakeRepo = _FakeAccountRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(fakeAuth),
            accountRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to Account & Sync section -> starts in Guest Mode
      final signInBtn = find.byKey(const Key('settings_google_signin_button'));
      await tester.scrollUntilVisible(signInBtn, 250);
      expect(find.textContaining('Guest mode'), findsOneWidget);

      // Sign in with Google -> triggers idempotent guest migration & sets Bearer token
      await tester.tap(signInBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('Signed in as Ananya'), findsOneWidget);
      expect(fakeRepo.migrateCalls, 1);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(container.read(authTokenProvider), 'fake-id-token');

      // Open Privacy Policy & accept consent
      final policyBtn = find.byKey(const Key('settings_privacy_policy_button'));
      await tester.scrollUntilVisible(policyBtn, 200);
      await tester.tap(policyBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('accept_privacy_policy_button')));
      await tester.pumpAndSettle();
      expect(fakeRepo.consentCalls, 1);
      expect(find.text('Policy accepted'), findsOneWidget);

      // Navigate back to Settings
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Export my data
      final exportBtn = find.byKey(const Key('settings_export_data_button'));
      await tester.scrollUntilVisible(exportBtn, 200);
      await tester.tap(exportBtn);
      await tester.pumpAndSettle();
      expect(fakeRepo.exportCalls, 1);
      expect(find.byKey(const Key('data_export_dialog')), findsOneWidget);
      expect(
        find.textContaining('"location_history_stored": false'),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Delete my account and data with confirmation
      final deleteBtn = find.byKey(const Key('settings_delete_account_button'));
      await tester.scrollUntilVisible(deleteBtn, 200);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('delete_account_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_delete_account_button')));
      await tester.pumpAndSettle();
      expect(fakeRepo.deleteCalls, 1);
      expect(fakeAuth.deleteCalls, 1);
      expect(container.read(authTokenProvider), isNull);
    },
  );
}
