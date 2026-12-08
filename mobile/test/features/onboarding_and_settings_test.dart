import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/preferences_repository.dart';

import 'location_provider_test.dart';

class _OkHealthRepo extends HealthRepository {
  _OkHealthRepo() : super(Dio());

  @override
  Future<HealthStatus> fetchHealth() async => const HealthStatus(
    status: 'ok',
    app: 'RouteWise',
    version: '0.1.0',
    environment: 'development',
    database: 'ok',
    providers: <String, ProviderHealthInfo>{},
    flags: <String, bool>{},
  );
}

void main() {
  testWidgets(
    'first launch shows onboarding, saves preferences, transitions to map, and shows location recovery when denied',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final offlineDio = Dio(
        BaseOptions(
          baseUrl: 'http://127.0.0.1:1',
          connectTimeout: const Duration(milliseconds: 50),
        ),
      );
      final fakeLocation = FakeLocationService(
        permission: LocationPermissionState.denied,
        requestResult: LocationPermissionState.denied,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthRepositoryProvider.overrideWithValue(_OkHealthRepo()),
            preferencesRepositoryProvider.overrideWithValue(
              PreferencesRepository(offlineDio),
            ),
            locationServiceProvider.overrideWithValue(fakeLocation),
          ],
          child: RouteWiseApp(
            mapBuilder: (context, styleUrl, onStyleLoaded) => const ColoredBox(
              key: Key('stub_map_canvas'),
              color: Colors.teal,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Onboarding screen shown on first launch
      expect(find.text('Welcome to RouteWise'), findsOneWidget);
      expect(find.text('Why location is needed'), findsOneWidget);

      // Scroll to Continue button and complete onboarding
      final continueBtn = find.byKey(const Key('onboarding_continue_button'));
      await tester.scrollUntilVisible(continueBtn, 300);
      await tester.tap(continueBtn);
      await tester.pumpAndSettle();

      // Now on HomeMapScreen with denied-location recovery card (AC-14)
      expect(find.byKey(const Key('stub_map_canvas')), findsOneWidget);
      expect(find.byKey(const Key('location_recovery_card')), findsOneWidget);
      expect(find.text('Allow Location'), findsOneWidget);

      // Open Settings and verify saved controls render
      await tester.tap(find.byKey(const Key('open_settings_button')));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.byKey(const Key('settings_save_button')), findsOneWidget);
    },
  );
}
