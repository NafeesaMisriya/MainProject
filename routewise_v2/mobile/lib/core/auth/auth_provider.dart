import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/client_id_store.dart';
import 'auth_state.dart';

/// Manages guest session bootstrap and authenticated Firebase session state.
class AuthController extends Notifier<AuthState> {
  Future<String>? _initFuture;

  @override
  AuthState build() {
    _initFuture = null;
    return const AuthState.initial();
  }

  /// Ensures a stable guest `X-RouteWise-Client-Id` is loaded and ready.
  Future<String> ensureInitialized() {
    final existing = state.guestClientId;
    if (existing != null && existing.isNotEmpty && !state.isInitializing) {
      return Future<String>.value(existing);
    }
    return _initFuture ??= _loadGuestClientId();
  }

  Future<String> _loadGuestClientId() async {
    final store = ref.read(clientIdStoreProvider);
    final clientId = await store.getOrCreateClientId();
    state = state.copyWith(guestClientId: clientId, isInitializing: false);
    return clientId;
  }

  /// Transitions the session to an authenticated user (e.g. Firebase Auth).
  void setAuthenticated({
    required String userId,
    required String idToken,
    String? displayName,
  }) {
    final cleanUid = userId.trim();
    final cleanToken = idToken.trim();
    if (cleanUid.isEmpty || cleanToken.isEmpty) {
      throw ArgumentError(
        'Authenticated sessions require non-empty userId and idToken.',
      );
    }
    state = state.copyWith(
      mode: AuthMode.authenticated,
      userId: cleanUid,
      idToken: cleanToken,
      displayName: displayName?.trim(),
      isInitializing: false,
    );
  }

  /// Clears authenticated identity and returns safely to an isolated guest session.
  Future<void> signOut() async {
    final clientId = await ensureInitialized();
    state = state.copyWith(
      mode: AuthMode.guest,
      guestClientId: clientId,
      isInitializing: false,
      clearAuthenticatedFields: true,
    );
  }
}

/// Authoritative Riverpod provider for mobile authentication state.
final authProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);
