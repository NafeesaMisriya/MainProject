import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

@immutable
class AuthSession {
  const AuthSession({
    required this.isAuthenticated,
    this.uid,
    this.displayName,
    this.idToken,
  });

  const AuthSession.guest()
    : isAuthenticated = false,
      uid = null,
      displayName = 'Guest',
      idToken = null;

  final bool isAuthenticated;
  final String? uid;
  final String? displayName;
  final String? idToken;
}

typedef SignInResult = ({AuthSession? session, String? error});
typedef DeleteAuthResult = ({
  bool deleted,
  bool requiresRecentLogin,
  String? error,
});

/// Provider-agnostic authentication interface (Rule 9: Firebase Spark Google Sign-In + Guest Mode).
abstract class AuthService {
  Future<AuthSession> currentSession();
  Future<SignInResult> signInWithGoogle();
  Future<void> signOut();
  Future<DeleteAuthResult> deleteAuthAccount();
}

/// Real Android Firebase Authentication (Spark plan, Google Sign-In via Credential Manager)
/// over MethodChannel `routewise/auth`. Keeps Guest Mode functional when `google-services.json`
/// is not yet configured.
class AndroidFirebaseAuthService implements AuthService {
  static const MethodChannel _channel = MethodChannel('routewise/auth');

  @override
  Future<AuthSession> currentSession() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'currentSession',
      );
      final isAuth = (res?['isAuthenticated'] as bool?) ?? false;
      if (!isAuth) return const AuthSession.guest();
      return AuthSession(
        isAuthenticated: true,
        uid: res?['uid'] as String?,
        displayName: res?['displayName'] as String?,
        idToken: res?['idToken'] as String?,
      );
    } catch (_) {
      return const AuthSession.guest();
    }
  }

  @override
  Future<SignInResult> signInWithGoogle() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'signInWithGoogle',
      );
      final ok = (res?['success'] as bool?) ?? false;
      if (!ok) {
        return (
          session: null,
          error:
              (res?['error'] as String?) ??
              'Google Sign-In could not be completed.',
        );
      }
      return (
        session: AuthSession(
          isAuthenticated: true,
          uid: res?['uid'] as String?,
          displayName: res?['displayName'] as String?,
          idToken: res?['idToken'] as String?,
        ),
        error: null,
      );
    } on MissingPluginException {
      return (
        session: null,
        error: 'Google Sign-In is available on Android devices with Firebase configured.',
      );
    } on PlatformException catch (e) {
      return (session: null, error: e.message ?? 'Google Sign-In failed.');
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _channel.invokeMethod<void>('signOut');
    } catch (_) {
      // Fall back cleanly to guest mode.
    }
  }

  @override
  Future<DeleteAuthResult> deleteAuthAccount() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'deleteAuthAccount',
      );
      return (
        deleted: (res?['deleted'] as bool?) ?? false,
        requiresRecentLogin: (res?['requiresRecentLogin'] as bool?) ?? false,
        error: res?['error'] as String?,
      );
    } on MissingPluginException {
      return (deleted: true, requiresRecentLogin: false, error: null);
    } on PlatformException catch (e) {
      return (
        deleted: false,
        requiresRecentLogin: false,
        error: e.message ?? 'Failed to delete Firebase account.',
      );
    }
  }
}

final authServiceProvider = Provider<AuthService>((ref) {
  return AndroidFirebaseAuthService();
});
