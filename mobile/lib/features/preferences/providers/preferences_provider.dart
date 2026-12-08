import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/preferences_repository.dart';

@immutable
class PreferencesState {
  const PreferencesState({
    this.isLoaded = false,
    this.onboardingCompleted = false,
    required this.preferences,
    this.syncedWithBackend,
  });

  factory PreferencesState.initial() {
    return PreferencesState(
      isLoaded: false,
      onboardingCompleted: false,
      preferences: UserPreferences.defaults(),
    );
  }

  final bool isLoaded;
  final bool onboardingCompleted;
  final UserPreferences preferences;
  final bool? syncedWithBackend;

  PreferencesState copyWith({
    bool? isLoaded,
    bool? onboardingCompleted,
    UserPreferences? preferences,
    bool? syncedWithBackend,
  }) {
    return PreferencesState(
      isLoaded: isLoaded ?? this.isLoaded,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      preferences: preferences ?? this.preferences,
      syncedWithBackend: syncedWithBackend ?? this.syncedWithBackend,
    );
  }
}

class PreferencesNotifier extends StateNotifier<PreferencesState> {
  PreferencesNotifier(this._repository) : super(PreferencesState.initial()) {
    load();
  }

  final PreferencesRepository _repository;

  Future<void> load() async {
    final onboarded = await _repository.isOnboardingCompleted();
    final prefs = await _repository.loadPreferences();
    if (!mounted) return;
    state = state.copyWith(
      isLoaded: true,
      onboardingCompleted: onboarded,
      preferences: prefs,
    );
  }

  Future<bool> completeOnboarding(UserPreferences preferences) async {
    final normalized = preferences.categories.isEmpty
        ? preferences.copyWith(categories: defaultCategoryIds)
        : preferences;
    final synced = await _repository.savePreferences(
      normalized,
      markOnboardingComplete: true,
    );
    if (!mounted) return synced;
    state = state.copyWith(
      isLoaded: true,
      onboardingCompleted: true,
      preferences: normalized,
      syncedWithBackend: synced,
    );
    return synced;
  }

  Future<bool> updatePreferences(UserPreferences preferences) async {
    final normalized = preferences.categories.isEmpty
        ? preferences.copyWith(categories: defaultCategoryIds)
        : preferences;
    final synced = await _repository.savePreferences(normalized);
    if (!mounted) return synced;
    state = state.copyWith(preferences: normalized, syncedWithBackend: synced);
    return synced;
  }

  Future<void> resetToDefaults() async {
    final defaults = UserPreferences.defaults();
    await updatePreferences(defaults);
  }

  Future<void> clearLocalData() async {
    await _repository.clearLocalData();
    if (!mounted) return;
    state = PreferencesState(
      isLoaded: true,
      onboardingCompleted: false,
      preferences: UserPreferences.defaults(),
      syncedWithBackend: null,
    );
  }
}

final preferencesProvider =
    StateNotifierProvider<PreferencesNotifier, PreferencesState>((ref) {
      return PreferencesNotifier(ref.watch(preferencesRepositoryProvider));
    });
