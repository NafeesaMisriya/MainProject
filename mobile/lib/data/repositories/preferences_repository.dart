import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/user_preferences.dart';

/// Persists onboarding state & user preferences locally, with best-effort backend sync.
class PreferencesRepository {
  PreferencesRepository(this._dio, {Future<SharedPreferences>? prefsFuture})
    : _prefsFuture = prefsFuture ?? SharedPreferences.getInstance();

  static const String _onboardingKey = 'routewise_onboarding_completed';
  static const String _preferencesKey = 'routewise_user_preferences_v1';
  static const _logger = AppLogger('PreferencesRepo');

  final Dio _dio;
  final Future<SharedPreferences> _prefsFuture;

  Future<bool> isOnboardingCompleted() async {
    final prefs = await _prefsFuture;
    return prefs.getBool(_onboardingKey) ?? false;
  }

  Future<UserPreferences> loadPreferences() async {
    final prefs = await _prefsFuture;
    final raw = prefs.getString(_preferencesKey);
    if (raw == null || raw.isEmpty) {
      return UserPreferences.defaults();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return UserPreferences.fromJson(decoded);
      }
    } catch (error) {
      _logger.warning('Corrupted local preferences; falling back to defaults.');
    }
    return UserPreferences.defaults();
  }

  /// Saves preferences locally first, then attempts best-effort sync to FastAPI.
  /// Returns `true` if remote sync also succeeded, `false` if saved locally only.
  Future<bool> savePreferences(
    UserPreferences preferences, {
    bool markOnboardingComplete = false,
  }) async {
    final normalized = preferences.categories.isEmpty
        ? preferences.copyWith(categories: defaultCategoryIds)
        : preferences;
    final prefs = await _prefsFuture;
    await prefs.setString(_preferencesKey, jsonEncode(normalized.toJson()));
    if (markOnboardingComplete) {
      await prefs.setBool(_onboardingKey, true);
    }

    try {
      await _dio.put<Map<String, dynamic>>(
        '/api/v1/preferences',
        data: normalized.toJson(),
      );
      return true;
    } on DioException catch (error) {
      _logger.warning(
        'Saved preferences locally; backend sync skipped (${error.type.name}).',
      );
      return false;
    } catch (error) {
      _logger.warning('Saved preferences locally; backend sync skipped.');
      return false;
    }
  }

  Future<void> clearLocalData() async {
    final prefs = await _prefsFuture;
    await prefs.remove(_preferencesKey);
    await prefs.remove(_onboardingKey);
  }
}

final preferencesRepositoryProvider = Provider<PreferencesRepository>((ref) {
  return PreferencesRepository(ref.watch(apiDioProvider));
});
