import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/preferences_repository.dart';

void main() {
  group('UserPreferences', () {
    test('defaults provide non-empty sensible categories', () {
      final defaults = UserPreferences.defaults();
      expect(defaults.categories, isNotEmpty);
      expect(defaults.preferredRadiusMeters, 3000);
      expect(defaults.voiceAlertsEnabled, isTrue);
    });

    test('fromJson falls back to default categories when empty or missing', () {
      final parsed = UserPreferences.fromJson(const <String, dynamic>{
        'categories': <String>[],
        'preferred_radius_meters': 4500,
      });
      expect(parsed.categories, defaultCategoryIds);
      expect(parsed.preferredRadiusMeters, 4500);
    });
  });

  group('PreferencesRepository', () {
    test('persists preferences and onboarding flag locally even when backend offline', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final offlineDio = Dio(
        BaseOptions(
          baseUrl: 'http://127.0.0.1:1',
          connectTimeout: const Duration(milliseconds: 50),
        ),
      );
      final repo = PreferencesRepository(offlineDio);

      expect(await repo.isOnboardingCompleted(), isFalse);
      final initial = await repo.loadPreferences();
      expect(initial.categories, defaultCategoryIds);

      final custom = UserPreferences(
        categories: const ['cafe', 'scenic'],
        preferredRadiusMeters: 6000,
        pricePreference: 'moderate',
        voiceAlertsEnabled: false,
        alertFrequency: 'low',
      );
      final synced = await repo.savePreferences(
        custom,
        markOnboardingComplete: true,
      );
      expect(synced, isFalse);
      expect(await repo.isOnboardingCompleted(), isTrue);

      final reloaded = await repo.loadPreferences();
      expect(reloaded.categories, ['cafe', 'scenic']);
      expect(reloaded.preferredRadiusMeters, 6000);
      expect(reloaded.pricePreference, 'moderate');
      expect(reloaded.voiceAlertsEnabled, isFalse);
      expect(reloaded.alertFrequency, 'low');

      await repo.clearLocalData();
      expect(await repo.isOnboardingCompleted(), isFalse);
      expect((await repo.loadPreferences()).categories, defaultCategoryIds);
    });
  });
}

