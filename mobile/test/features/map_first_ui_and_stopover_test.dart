import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/journey/presentation/navigation_bottom_bar.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/voice/domain/voice_intent_parser.dart';

import 'destination_provider_test.dart';
import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
import 'location_provider_test.dart';
import 'voice_provider_test.dart';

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
    'Map-first UI: collapsible recommendations, map layers sheet, route-preview stop/replace choices, and bottom nav bar',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'routewise_onboarding_completed': true,
      });

      final seenStyleUrls = <String>[];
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
          recommendations: const [
            RecommendationItem(
              place: CanonicalPlace(
                placeId: 'exp-1',
                provider: 'geoapify',
                name: 'River View Cafe',
                category: 'cafe',
                latitude: 10.061,
                longitude: 76.621,
                distanceMeters: 200.0,
                attribution: 'Geoapify',
              ),
              score: 0.9,
              reasons: ['Matches your cafe preference'],
            ),
          ],
          limitedMode: false,
          providerUsed: 'geoapify',
          attribution: 'Geoapify',
        );
      });

      final fakeDestRepo = FakeDestinationRepository(
        onSearch: (q) async => const [
          GeocodeCandidate(
            placeId: 'dest:munnar',
            provider: 'geoapify',
            name: 'Munnar Town',
            location: RoutePoint(latitude: 10.09, longitude: 77.06),
            attribution: 'Geoapify',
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
                      placeId: 'corridor-stop-1',
                      provider: 'geoapify',
                      name: 'Hillside Veg Diner',
                      category: 'restaurant',
                      latitude: 10.075,
                      longitude: 76.82,
                      distanceMeters: 14000.0,
                      attribution: 'Geoapify',
                    ),
                    score: 0.93,
                    reasons: ['Matches your restaurant preference'],
                    detourMinutes: 3.0,
                    detourDistanceMeters: 700.0,
                  ),
                ],
                limitedMode: false,
                providerUsed: 'ors+geoapify',
                attribution: 'ORS',
                route: const RoutePlan(
                  routeId: 'ors-0',
                  label: 'Fastest',
                  provider: 'ors',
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
                  attribution: 'ORS',
                ),
              );
            },
      );

      final fakeJourneyRepo = FakeJourneyRepository();
      final fakeEngine = FakeVoiceEngineService();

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
            navigationHandoffServiceProvider.overrideWithValue(
              FakeNavigationHandoffService(),
            ),
            voiceEngineServiceProvider.overrideWithValue(fakeEngine),
          ],
          child: RouteWiseApp(
            mapBuilder: (context, styleUrl, onStyleLoaded) {
              seenStyleUrls.add(styleUrl);
              return const ColoredBox(
                key: Key('stub_map_canvas'),
                color: Colors.teal,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Collapsible recommendation panel hides cards to maximize map area, then expands back
      expect(
        find.byKey(const Key('recommendation_card_exp-1')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('explore_collapse_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('recommendation_card_exp-1')), findsNothing);
      await tester.tap(find.byKey(const Key('explore_collapse_toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('recommendation_card_exp-1')),
        findsOneWidget,
      );

      // 2. Map Layers FAB opens layer selector and updates active style URL
      await tester.tap(find.byKey(const Key('map_layers_fab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map_layers_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('map_layer_bright')));
      await tester.pumpAndSettle();
      expect(seenStyleUrls.last, contains('/styles/bright'));

      // 3. Search Munnar -> enters Route Preview (not active navigation yet)
      await tester.enterText(
        find.byKey(const Key('destination_search_input')),
        'Munnar',
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('destination_result_dest:munnar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active_destination_bar')), findsOneWidget);
      expect(find.byKey(const Key('navigation_bottom_bar')), findsNothing);

      // 4. Tapping a corridor recommendation during Route Preview explicitly offers BOTH choices
      await tester.tap(
        find.byKey(const Key('recommendation_card_corridor-stop-1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add as intermediate stop'), findsOneWidget);
      expect(find.text('Use as new destination'), findsOneWidget);

      // 5. Choosing "Add as intermediate stop" stays in Route Preview (does NOT auto-start navigation!)
      await tester.tap(
        find.byKey(const Key('details_add_stop_or_navigate_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active_destination_bar')), findsOneWidget);
      expect(find.text('To: Munnar Town'), findsOneWidget);
      expect(
        find.byKey(const Key('preview_stop_chip_corridor-stop-1')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('journey_guidance_banner')), findsNothing);
      expect(find.byKey(const Key('navigation_bottom_bar')), findsNothing);

      // 6. Explicitly pressing Start Navigation starts the previewed journey WITH the planned stop!
      await tester.tap(find.byKey(const Key('start_navigation_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('journey_guidance_banner')), findsOneWidget);
      expect(find.text('Final destination: Munnar Town'), findsOneWidget);
      expect(find.text('Next stop: Hillside Veg Diner'), findsOneWidget);
      expect(find.byKey(const Key('navigation_bottom_bar')), findsOneWidget);
      expect(find.byKey(const Key('nav_bottom_eta_text')), findsOneWidget);
      // Speed and static traffic must NOT be fabricated!
      expect(find.byKey(const Key('nav_bottom_speed_text')), findsNothing);
      expect(find.byKey(const Key('nav_bottom_traffic_text')), findsNothing);
    },
  );

  test('Preview stops: add, reorder, remove, and failed recalculation preserve preview state without starting navigation', () async {
    var failAlternatives = false;
    const baseRoute = RoutePlan(
      routeId: 'ors-base',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 42000.0,
      durationSeconds: 3600.0,
      steps: [],
      attribution: 'ORS',
    );
    const withStopsRoute = RoutePlan(
      routeId: 'ors-via',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.075, longitude: 76.82),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 45500.0,
      durationSeconds: 3900.0,
      steps: [],
      attribution: 'ORS',
    );

    final repo = FakeDestinationRepository(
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
              recommendations: const [],
              limitedMode: false,
              providerUsed: 'ors',
              attribution: 'ORS',
              route: baseRoute,
            );
          },
      onFetchAlternatives:
          ({
            required double originLat,
            required double originLng,
            required GeocodeCandidate destination,
            required RouteOptionsModel options,
          }) async {
            if (failAlternatives) {
              throw Exception('network down');
            }
            return const RouteAlternativesResult(
              selectedRoute: withStopsRoute,
              alternatives: [withStopsRoute],
              limitedMode: false,
              providerUsed: 'ors',
              attribution: 'ORS',
            );
          },
    );

    final notifier = DestinationNotifier(repo);
    addTearDown(notifier.dispose);

    await notifier.setDestination(
      const GeocodeCandidate(
        placeId: 'dest:munnar',
        provider: 'geoapify',
        name: 'Munnar Town',
        location: RoutePoint(latitude: 10.09, longitude: 77.06),
        attribution: 'Geoapify',
      ),
      UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10.0,
        timestamp: DateTime.now(),
      ),
      UserPreferences.defaults(),
    );

    const stopA = CanonicalPlace(
      placeId: 'stop-a',
      provider: 'geoapify',
      name: 'Stop A',
      category: 'cafe',
      latitude: 10.07,
      longitude: 76.75,
      attribution: 'Geoapify',
    );
    const stopB = CanonicalPlace(
      placeId: 'stop-b',
      provider: 'geoapify',
      name: 'Stop B',
      category: 'fuel',
      latitude: 10.08,
      longitude: 76.90,
      attribution: 'Geoapify',
    );

    await notifier.addPlannedStop(stopA);
    await notifier.addPlannedStop(stopB);
    expect(notifier.state.activeDestination?.name, 'Munnar Town');
    expect(notifier.state.plannedStops.map((s) => s.placeId).toList(), [
      'stop-a',
      'stop-b',
    ]);
    expect(notifier.state.routePlan?.distanceMeters, 45500.0);

    // Reorder Stop B ahead of Stop A in preview
    await notifier.movePlannedStopUp('stop-b');
    expect(notifier.state.plannedStops.map((s) => s.placeId).toList(), [
      'stop-b',
      'stop-a',
    ]);

    // Failed recalculation preserves last valid preview route and destination!
    failAlternatives = true;
    await notifier.removePlannedStop('stop-a');
    expect(notifier.state.plannedStops.map((s) => s.placeId).toList(), [
      'stop-b',
    ]);
    expect(notifier.state.activeDestination?.name, 'Munnar Town');
    expect(notifier.state.routePlan?.distanceMeters, 45500.0);
    expect(notifier.state.errorMessage, isNotNull);
  });

  test('Preview stops: add, reorder, remove, and failed recalculation preserve preview state without starting navigation', () async {
    var failAlternatives = false;
    const baseRoute = RoutePlan(
      routeId: 'ors-base',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 42000.0,
      durationSeconds: 3600.0,
      steps: [],
      attribution: 'ORS',
    );
    const withStopsRoute = RoutePlan(
      routeId: 'ors-via',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.075, longitude: 76.82),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 45500.0,
      durationSeconds: 3900.0,
      steps: [],
      attribution: 'ORS',
    );

    final repo = FakeDestinationRepository(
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
              recommendations: const [],
              limitedMode: false,
              providerUsed: 'ors',
              attribution: 'ORS',
              route: baseRoute,
            );
          },
      onFetchAlternatives:
          ({
            required double originLat,
            required double originLng,
            required GeocodeCandidate destination,
            required RouteOptionsModel options,
          }) async {
            if (failAlternatives) {
              throw Exception('network down');
            }
            return const RouteAlternativesResult(
              selectedRoute: withStopsRoute,
              alternatives: [withStopsRoute],
              limitedMode: false,
              providerUsed: 'ors',
              attribution: 'ORS',
            );
          },
    );

    final notifier = DestinationNotifier(repo);
    addTearDown(notifier.dispose);

    await notifier.setDestination(
      const GeocodeCandidate(
        placeId: 'dest:munnar',
        provider: 'geoapify',
        name: 'Munnar Town',
        location: RoutePoint(latitude: 10.09, longitude: 77.06),
        attribution: 'Geoapify',
      ),
      UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10.0,
        timestamp: DateTime.now(),
      ),
      UserPreferences.defaults(),
    );

    const stopA = CanonicalPlace(
      placeId: 'stop-a',
      provider: 'geoapify',
      name: 'Stop A',
      category: 'cafe',
      latitude: 10.07,
      longitude: 76.75,
      attribution: 'Geoapify',
    );
    const stopB = CanonicalPlace(
      placeId: 'stop-b',
      provider: 'geoapify',
      name: 'Stop B',
      category: 'fuel',
      latitude: 10.08,
      longitude: 76.90,
      attribution: 'Geoapify',
    );

    await notifier.addPlannedStop(stopA);
    await notifier.addPlannedStop(stopB);
    expect(notifier.state.activeDestination?.name, 'Munnar Town');
    expect(notifier.state.plannedStops.map((s) => s.placeId).toList(), [
      'stop-a',
      'stop-b',
    ]);
    expect(notifier.state.routePlan?.distanceMeters, 45500.0);

    // Reorder Stop B ahead of Stop A in preview
    await notifier.movePlannedStopUp('stop-b');
    expect(notifier.state.plannedStops.map((s) => s.placeId).toList(), [
      'stop-b',
      'stop-a',
    ]);

    // Failed recalculation preserves last valid preview route and destination!
    failAlternatives = true;
    await notifier.removePlannedStop('stop-a');
    expect(notifier.state.plannedStops.map((s) => s.placeId).toList(), [
      'stop-b',
    ]);
    expect(notifier.state.activeDestination?.name, 'Munnar Town');
    expect(notifier.state.routePlan?.distanceMeters, 45500.0);
    expect(notifier.state.errorMessage, isNotNull);
  });

  test('VoiceIntentParser parses least-detour recommendation query', () {
    const parser = VoiceIntentParser();
    expect(
      parser.parse('Which recommendation has the least detour?').type,
      VoiceIntentType.leastDetour,
    );
  });

  testWidgets(
    'NavigationBottomBar displays traffic indicator ONLY for verified live traffic data',
    (tester) async {
      const activeJourney = JourneyState(
        journeyId: 'j-traffic',
        mode: 'destination',
        originalDestination: JourneyDestination(
          placeId: 'dest:munnar',
          name: 'Munnar Town',
          location: RoutePoint(latitude: 10.09, longitude: 77.06),
        ),
        activeTarget: JourneyDestination(
          placeId: 'dest:munnar',
          name: 'Munnar Town',
          location: RoutePoint(latitude: 10.09, longitude: 77.06),
        ),
        stops: [],
        completedStopIds: [],
        skippedStopIds: [],
        status: 'active',
      );

      Future<void> pumpWithSource(String source) async {
        final route = RoutePlan(
          provider: 'ors',
          geometryPoints: const [
            RoutePoint(latitude: 10.06, longitude: 76.62),
            RoutePoint(latitude: 10.09, longitude: 77.06),
          ],
          distanceMeters: 42000.0,
          durationSeconds: 3600.0,
          steps: const [],
          trafficDataSource: source,
          attribution: 'ORS',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NavigationBottomBar(
                journeyState: JourneyControllerState(
                  journey: activeJourney,
                  routePlan: route,
                  remainingDistanceMeters: 42000.0,
                  remainingDurationSeconds: 3600.0,
                ),
                onEndNavigation: () {},
              ),
            ),
          ),
        );
      }

      // 1. Live traffic -> shown
      await pumpWithSource('live');
      expect(find.byKey(const Key('nav_bottom_traffic_text')), findsOneWidget);
      expect(find.text('Live traffic'), findsOneWidget);

      // 2. Approximated traffic -> hidden
      await pumpWithSource('approximated');
      expect(find.byKey(const Key('nav_bottom_traffic_text')), findsNothing);

      // 3. Static estimate -> hidden
      await pumpWithSource('static_estimate');
      expect(find.byKey(const Key('nav_bottom_traffic_text')), findsNothing);

      // 4. Missing / unavailable -> hidden
      await pumpWithSource('unavailable');
      expect(find.byKey(const Key('nav_bottom_traffic_text')), findsNothing);
      await pumpWithSource('');
      expect(find.byKey(const Key('nav_bottom_traffic_text')), findsNothing);
    },
  );
}
