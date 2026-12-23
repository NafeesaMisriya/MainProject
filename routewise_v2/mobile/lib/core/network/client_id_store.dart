import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Persists a stable, anonymous guest identifier for `X-RouteWise-Client-Id`.
///
/// The identifier is strictly an opaque device/session UUID and never stores
/// credentials, API keys, or OAuth tokens.
abstract interface class ClientIdStore {
  Future<String> getOrCreateClientId();
}

/// Validates guest client IDs against the same character and length rules
/// enforced by the v2 backend (`^[A-Za-z0-9._-]{3,80}$`).
final RegExp _validClientIdPattern = RegExp(r'^[A-Za-z0-9._-]{3,80}$');

bool isValidGuestClientId(String? candidate) {
  if (candidate == null) {
    return false;
  }
  return _validClientIdPattern.hasMatch(candidate.trim());
}

/// SharedPreferences-backed guest client ID store.
class SharedPreferencesClientIdStore implements ClientIdStore {
  SharedPreferencesClientIdStore(this._preferences, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  static const String storageKey = 'routewise_v2_guest_client_id';

  final SharedPreferences _preferences;
  final Uuid _uuid;

  @override
  Future<String> getOrCreateClientId() async {
    final existing = _preferences.getString(storageKey)?.trim();
    if (isValidGuestClientId(existing)) {
      return existing!;
    }
    final generated = 'guest-${_uuid.v4()}';
    await _preferences.setString(storageKey, generated);
    return generated;
  }
}

/// Lightweight in-memory fallback used in unit/widget tests or when
/// SharedPreferences is unavailable.
class InMemoryClientIdStore implements ClientIdStore {
  InMemoryClientIdStore({String? initialId, Uuid? uuid})
    : _clientId = initialId,
      _uuid = uuid ?? const Uuid();

  String? _clientId;
  final Uuid _uuid;

  @override
  Future<String> getOrCreateClientId() async {
    if (isValidGuestClientId(_clientId)) {
      return _clientId!;
    }
    _clientId = 'guest-${_uuid.v4()}';
    return _clientId!;
  }
}

/// Overridden in `main.dart` with the initialized `SharedPreferences` instance.
final sharedPreferencesProvider = Provider<SharedPreferences?>((ref) => null);

/// Authoritative Riverpod provider for the guest client ID store.
final clientIdStoreProvider = Provider<ClientIdStore>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  if (prefs != null) {
    return SharedPreferencesClientIdStore(prefs);
  }
  return InMemoryClientIdStore();
});
