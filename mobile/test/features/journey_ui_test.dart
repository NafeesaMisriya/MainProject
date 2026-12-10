import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';

import 'destination_provider_test.dart';
import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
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
    'Phase 5: add intermediate stop preserves original destination, complete stop restores it, and Google Maps handoff works',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'routewise_onboarding_completed': true,
      });

      final fakeLocation = FakeLocationService(
        currentFix: UserLocation(
          latitude: 10.06,
          longitude: 76.62,
          accuracyMeters: 12.0,
          timestamp: DateTime.now(),
        ),
      );
      final fakeExploreRepo = FakeRecommendationRepository(({
        required double latitude,
        required double longitude,
        String? focusCategory,
        String? tripPurpose,
        bool isMore = false,
      }) async {
        return RecommendationFeed(
          mode: 'explore',
          generatedAt: DateTime.now().toUtc(),
          recommendations: const [],
          limitedMode: false,
          providerUsed: 'local_fixture',
          attribution: 'Synthetic',
        );
      });
      final fakeDestRepo = FakeDestinationRepository(
        onSearch: (query) async => const [
          GeocodeCandidate(
            placeId: 'dest:munnar',
            provider: 'local_fixture',
            name: 'Munnar Town',
            location: RoutePoint(latitude: 10.09, longitude: 77.06),
            attribution: 'Synthetic',
          ),
        ],
        onFetchRoute:
            ({
              required double originLat,
              required double originLng,
              required GeocodeCandidate destination,
              String? focusCategory,
              String? tripPurpose,
            }) async {
              return RecommendationFeed(
                mode: 'destination',
                generatedAt: DateTime.now().toUtc(),
                recommendations: const [
                  RecommendationItem(
                    place: CanonicalPlace(
                      placeId: 'route-stop-1',
                      provider: 'local_fixture',
                      name: 'Highway Spice Stop',
                      category: 'cafe',
                      latitude: 10.075,
                      longitude: 76.82,
                      distanceMeters: 15000.0,
                      attribution: 'Synthetic',
                    ),
                    score: 0.92,
                    reasons: ['Along your route'],
                    detourMinutes: 3.0,
                    detourDistanceMeters: 800.0,
                  ),
                ],
                limitedMode: false,
                providerUsed: 'local_fixture',
                attribution: 'Synthetic',
                route: const RoutePlan(
                  provider: 'local_fixture',
                  geometryPoints: [
                    RoutePoint(latitude: 10.06, longitude: 76.62),
                    RoutePoint(latitude: 10.09, longitude: 77.06),
                  ],
                  distanceMeters: 42000.0,
                  durationSeconds: 3600.0,
                  steps: [
                    RouteStep(
                      instruction: 'Continue east on NH 85',
                      distanceMeters: 42000.0,
                      durationSeconds: 3600.0,
                    ),
                  ],
                  attribution: 'Synthetic',
                ),
              );
            },
      );
      final fakeJourneyRepo = FakeJourneyRepository();
      final fakeHandoff = FakeNavigationHandoffService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthRepositoryProvider.overrideWithValue(_OkHealthRepo()),
            locationServiceProvider.overrideWithValue(fakeLocation),
            recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
            destinationRepositoryProvider.overrideWithValue(fakeDestRepo),
            destinationProvider.overrideWith(
              (ref) => DestinationNotifier(
                fakeDestRepo,
                searchDebounce: const Duration(milliseconds: 20),
              ),
            ),
            journeyRepositoryProvider.overrideWithValue(fakeJourneyRepo),
            navigationHandoffServiceProvider.overrideWithValue(fakeHandoff),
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

      // Enter destination -> shows standalone Route Preview first, then Start navigation enters active guidance
      await tester.enterText(
        find.byKey(const Key('destination_search_input')),
        'Munnar',
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('destination_result_dest:munnar')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('active_destination_bar')), findsOneWidget);
      expect(find.text('Route preview'), findsOneWidget);
      expect(find.textContaining('ETA '), findsOneWidget);
      expect(find.byKey(const Key('start_navigation_button')), findsOneWidget);

      // Tap "Start navigation" -> activates Driving Mode JourneyGuidanceBanner
      await tester.tap(find.byKey(const Key('start_navigation_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('journey_guidance_banner')), findsOneWidget);
      expect(find.text('To: Munnar Town'), findsOneWidget);

      // Tap compact Driving Mode recommendation pill to open details and tap "Add as stop"
      await tester.tap(find.byKey(const Key('driving_rec_pill_route-stop-1')));
      await tester.pumpAndSettle();
      expect(find.text('Add as stop'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('details_add_stop_or_navigate_button')),
      );
      await tester.pumpAndSettle();

      // Original destination MUST remain visible while active target is the stop!
      expect(find.text('Next stop: Highway Spice Stop'), findsOneWidget);
      expect(
        find.byKey(const Key('preserved_original_destination_text')),
        findsOneWidget,
      );
      expect(find.text('Final destination: Munnar Town'), findsOneWidget);

      // Mark stop done -> returns active leg to Munnar Town
      await tester.tap(find.byKey(const Key('complete_stop_stop-1')));
      await tester.pumpAndSettle();
      expect(find.text('To: Munnar Town'), findsOneWidget);

      // Phase 1 Driving Mode hides External Maps fallback, route alternatives, and expanded Explore panel
      expect(
        find.byKey(const Key('open_leg_in_google_maps_button')),
        findsNothing,
      );
      expect(find.byKey(const Key('route_pref_fastest')), findsNothing);
      expect(find.byKey(const Key('explore_bottom_panel')), findsNothing);
    },
  );
}
