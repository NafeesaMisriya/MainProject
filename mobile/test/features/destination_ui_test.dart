import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';

import 'destination_provider_test.dart';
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
    'Phase 4 / AC-12/AC-13: search destination, display route & detour preview, confirm clear returns to Explore mode',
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
          recommendations: const [
            RecommendationItem(
              place: CanonicalPlace(
                placeId: 'explore-cafe-1',
                provider: 'geoapify',
                name: 'Town Square Tea',
                category: 'cafe',
                latitude: 10.061,
                longitude: 76.621,
                distanceMeters: 250.0,
                rating: null,
                openingHoursText: null,
                attribution: 'Powered by Geoapify',
              ),
              score: 0.85,
              reasons: ['Matches your cafe preference'],
            ),
          ],
          limitedMode: false,
          providerUsed: 'geoapify',
          attribution: 'Powered by Geoapify',
        );
      });

      final fakeDestRepo = FakeDestinationRepository(
        onSearch: (query) async => const [
          GeocodeCandidate(
            placeId: 'dest-munnar',
            provider: 'geoapify',
            name: 'Munnar Town',
            location: RoutePoint(latitude: 10.0889, longitude: 77.0595),
            formattedAddress: 'Munnar, Idukki, Kerala, India',
            attribution: 'Powered by Geoapify',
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
                      provider: 'geoapify',
                      name: 'Highway Spice Stop',
                      category: 'restaurant',
                      latitude: 10.072,
                      longitude: 76.81,
                      distanceMeters: 15000.0,
                      rating: null,
                      openingHoursText: null,
                      attribution: 'Powered by Geoapify',
                    ),
                    score: 0.91,
                    reasons: ['Along your route on NH 85'],
                    detourMinutes: 4.0,
                    detourDistanceMeters: 1200.0,
                  ),
                ],
                limitedMode: false,
                providerUsed: 'openrouteservice',
                attribution: '© openrouteservice by HeiGIT',
                route: const RoutePlan(
                  provider: 'openrouteservice',
                  distanceMeters: 74500.0,
                  durationSeconds: 7200.0,
                  geometryPoints: [
                    RoutePoint(latitude: 10.06, longitude: 76.62),
                    RoutePoint(latitude: 10.0889, longitude: 77.0595),
                  ],
                  steps: [],
                  attribution: '© openrouteservice by HeiGIT',
                ),
              );
            },
      );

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

      // Starts in Explore Mode proactively
      expect(find.text('Explore nearby'), findsOneWidget);
      expect(find.byKey(const Key('destination_search_input')), findsOneWidget);

      // Search for a destination
      await tester.enterText(
        find.byKey(const Key('destination_search_input')),
        'Munnar',
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('destination_result_dest-munnar')),
        findsOneWidget,
      );

      // Select candidate -> enters Destination Mode
      await tester.tap(find.byKey(const Key('destination_result_dest-munnar')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('active_destination_bar')), findsOneWidget);
      expect(find.text('Route preview'), findsOneWidget);
      expect(find.text('To: Munnar Town'), findsOneWidget);
      expect(find.textContaining('74.5 km'), findsOneWidget);
      expect(find.textContaining('ETA '), findsOneWidget);
      expect(find.byKey(const Key('start_navigation_button')), findsOneWidget);
      expect(find.text('Along your route'), findsOneWidget);
      expect(find.text('Highway Spice Stop'), findsOneWidget);
      expect(find.text('+4 min · +1.2 km detour'), findsOneWidget);
      expect(find.textContaining('15.0 km'), findsOneWidget);

      // Tap Clear -> confirmation dialog (Rule 5)
      await tester.tap(find.byKey(const Key('clear_destination_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clear_destination_dialog')), findsOneWidget);

      // Cancel keeps destination active
      await tester.tap(
        find.byKey(const Key('cancel_clear_destination_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active_destination_bar')), findsOneWidget);

      // Confirm clears destination and returns to Explore Mode (AC-13)
      await tester.tap(find.byKey(const Key('clear_destination_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('confirm_clear_destination_button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('active_destination_bar')), findsNothing);
      expect(find.text('Explore nearby'), findsOneWidget);
      expect(find.text('Town Square Tea'), findsOneWidget);

      // Tapping an Explore recommendation card invokes the same standalone Route Preview flow
      await tester.tap(
        find.byKey(const Key('recommendation_card_explore-cafe-1')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active_destination_bar')), findsOneWidget);
      expect(find.text('To: Town Square Tea'), findsOneWidget);
      expect(find.text('Route preview'), findsOneWidget);
      expect(find.textContaining('ETA '), findsOneWidget);
      expect(find.byKey(const Key('start_navigation_button')), findsOneWidget);
    },
  );
}
