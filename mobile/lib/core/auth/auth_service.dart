import 'package:flutter/foundation.dart';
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

/// Provider-agnostic authentication interface (Rule 9: Firebase Spark Google Sign-In + Guest Mode).
abstract class AuthService {
  Future<AuthSession> currentSession();
  Future<SignInResult> signInWithGoogle();
  Future<void> signOut();
  Future<void> deleteAuthAccount();
}

/// Zero-card default implementation supporting Guest Mode out of the box.
/// When Firebase Spark (`google-services.json`) is configured, swap in the
/// Firebase Google Sign-In adapter without modifying UI or domain logic.
class LocalSparkAuthService implements AuthService {
  AuthSession _session = const AuthSession.guest();

  @override
  Future<AuthSession> currentSession() async => _session;

  @override
  Future<SignInResult> signInWithGoogle() async {
    return (
      session: null,
      error: 'Google Sign-In requires Firebase Spark project setup (google-services.json). Guest mode remains active with local preferences.',
    );
  }

  @override
  Future<void> signOut() async {
    _session = const AuthSession.guest();
  }

  @override
  Future<void> deleteAuthAccount() async {
    _session = const AuthSession.guest();
  }
}

final authServiceProvider = Provider<AuthService>((ref) {
  return LocalSparkAuthService();
});
