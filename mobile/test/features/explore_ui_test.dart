import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:dio/dio.dart';

import 'explore_provider_test.dart';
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
    'AC-01/AC-Z2/AC-10: automatically shows Explore recommendations with no destination, honest unavailable labels, focus filter, and return to all',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'routewise_onboarding_completed': true,
      });

      final fakeLocation = FakeLocationService(
        currentFix: UserLocation(
          latitude: 10.06,
          longitude: 76.62,
          accuracyMeters: 15.0,
          timestamp: DateTime.now(),
        ),
      );
      final fakeRecRepo = FakeRecommendationRepository(({
        required double latitude,
        required double longitude,
        String? focusCategory,
        String? tripPurpose,
        bool isMore = false,
      }) async {
        final items = [
          const RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p-cafe-1',
              provider: 'geoapify',
              name: 'Town Corner Cafe',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 350.0,
              rating: null,
              openingHoursText: null,
              attribution: 'Powered by Geoapify | © OpenStreetMap contributors',
            ),
            score: 0.86,
            reasons: [
              'Matches your cafe preference',
              '~350 m away (straight-line)',
            ],
          ),
          if (focusCategory == null)
            const RecommendationItem(
              place: CanonicalPlace(
                placeId: 'p-fuel-1',
                provider: 'geoapify',
                name: 'NH 85 Fuel Point',
                category: 'fuel',
                latitude: 10.063,
                longitude: 76.623,
                distanceMeters: 800.0,
                rating: null,
                openingHoursText: null,
                attribution:
                    'Powered by Geoapify | © OpenStreetMap contributors',
              ),
              score: 0.78,
              reasons: ['Matches your fuel preference'],
            ),
        ];
        return RecommendationFeed(
          mode: 'explore',
          generatedAt: DateTime.now().toUtc(),
          recommendations: items,
          limitedMode: false,
          providerUsed: 'geoapify',
          attribution: 'Powered by Geoapify | © OpenStreetMap contributors',
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthRepositoryProvider.overrideWithValue(_OkHealthRepo()),
            locationServiceProvider.overrideWithValue(fakeLocation),
            recommendationRepositoryProvider.overrideWithValue(fakeRecRepo),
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

      // Proactive recommendations appeared automatically without user search or destination!
      expect(find.byKey(const Key('explore_bottom_panel')), findsOneWidget);
      expect(find.text('Town Corner Cafe'), findsOneWidget);
      expect(find.textContaining('straight-line'), findsWidgets);
      expect(find.textContaining('Rating unavailable'), findsWidgets);
      expect(find.text('Hours unavailable'), findsWidgets);

      // Tap "Cafes" focus filter -> shows "All nearby" return chip (AC-10)
      final cafesChip = find.byKey(const Key('explore_filter_cafe'));
      await tester.scrollUntilVisible(
        cafesChip,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(cafesChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clear_focus_chip')), findsOneWidget);

      // Return to general feed
      await tester.tap(find.byKey(const Key('clear_focus_chip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clear_focus_chip')), findsNothing);
    },
  );
}
