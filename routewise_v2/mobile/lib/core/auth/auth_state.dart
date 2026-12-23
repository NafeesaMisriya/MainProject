/// Authentication mode for the active RouteWise v2 session.
enum AuthMode { guest, authenticated }

/// Immutable authentication state for the mobile client.
///
/// Bearer tokens live strictly in memory and are redacted from `toString()`.
class AuthState {
  const AuthState({
    required this.mode,
    this.guestClientId,
    this.userId,
    this.displayName,
    this.idToken,
    this.isInitializing = false,
  });

  const AuthState.initial()
    : mode = AuthMode.guest,
      guestClientId = null,
      userId = null,
      displayName = null,
      idToken = null,
      isInitializing = true;

  final AuthMode mode;
  final String? guestClientId;
  final String? userId;
  final String? displayName;
  final String? idToken;
  final bool isInitializing;

  bool get isAuthenticated =>
      mode == AuthMode.authenticated &&
      userId != null &&
      userId!.isNotEmpty &&
      idToken != null &&
      idToken!.isNotEmpty;

  String get identityLabel {
    if (isAuthenticated) {
      final name = displayName?.trim();
      return (name != null && name.isNotEmpty) ? name : 'Signed-in traveler';
    }
    return 'Guest session';
  }

  AuthState copyWith({
    AuthMode? mode,
    String? guestClientId,
    String? userId,
    String? displayName,
    String? idToken,
    bool? isInitializing,
    bool clearAuthenticatedFields = false,
  }) {
    return AuthState(
      mode: mode ?? this.mode,
      guestClientId: guestClientId ?? this.guestClientId,
      userId: clearAuthenticatedFields ? null : (userId ?? this.userId),
      displayName: clearAuthenticatedFields
          ? null
          : (displayName ?? this.displayName),
      idToken: clearAuthenticatedFields ? null : (idToken ?? this.idToken),
      isInitializing: isInitializing ?? this.isInitializing,
    );
  }

  @override
  String toString() =>
      'AuthState(mode: ${mode.name}, hasGuestId: ${guestClientId != null}, '
      'userId: $userId, hasToken: ${idToken != null}, '
      'isInitializing: $isInitializing)';
}
