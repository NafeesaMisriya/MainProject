import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';

class FakeDestinationRepository extends DestinationRepository {
  FakeDestinationRepository({
    this.onSearch,
    this.onFetchRoute,
    this.onFetchAlternatives,
  }) : super(Dio());

  final Future<List<GeocodeCandidate>> Function(String query)? onSearch;
  final Future<RecommendationFeed> Function({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    String? focusCategory,
    String? tripPurpose,
  })?
  onFetchRoute;
  final Future<RouteAlternativesResult> Function({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    required RouteOptionsModel options,
  })?
  onFetchAlternatives;

  int searchCalls = 0;
  int routeCalls = 0;

  @override
  Future<List<GeocodeCandidate>> searchDestinations(
    String query, {
    double? biasLat,
    double? biasLng,
    int limit = 5,
  }) async {
    searchCalls += 1;
    if (onSearch != null) return onSearch!(query);
    return const [];
  }

  @override
  Future<RecommendationFeed> fetchRouteRecommendations({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    required UserPreferences preferences,
    String? focusCategory,
    String? tripPurpose,
    int maxDetourMinutes = 15,
    int limit = 10,
    List<String> previouslyShownIds = const [],
    List<RoutePoint>? routeGeometry,
    String? routeId,
    bool excludePassed = true,
  }) async {
    routeCalls += 1;
    if (onFetchRoute != null) {
      return onFetchRoute!(
        originLat: originLat,
        originLng: originLng,
        destination: destination,
        focusCategory: focusCategory,
        tripPurpose: tripPurpose,
      );
    }
    return RecommendationFeed(
      mode: 'destination',
      generatedAt: DateTime.now().toUtc(),
      recommendations: const [],
      limitedMode: false,
      providerUsed: 'openrouteservice',
      attribution: '© openrouteservice by HeiGIT',
    );
  }

  @override
  Future<RouteAlternativesResult> fetchRouteAlternatives({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    List<RoutePoint> intermediates = const [],
    RouteOptionsModel options = const RouteOptionsModel(),
  }) async {
    if (onFetchAlternatives != null) {
      return onFetchAlternatives!(
        originLat: originLat,
        originLng: originLng,
        destination: destination,
        options: options,
      );
    }
    return const RouteAlternativesResult(
      limitedMode: false,
      providerUsed: 'openrouteservice',
      attribution: '© openrouteservice by HeiGIT',
    );
  }
}

GeocodeCandidate _sampleDestination() => const GeocodeCandidate(
  placeId: 'dest-munnar',
  provider: 'geoapify',
  name: 'Munnar Town',
  location: RoutePoint(latitude: 10.0889, longitude: 77.0595),
  formattedAddress: 'Munnar, Idukki, Kerala, India',
  attribution: 'Powered by Geoapify | © OpenStreetMap contributors',
);

RoutePlan _sampleRoutePlan() => const RoutePlan(
  provider: 'openrouteservice',
  distanceMeters: 74500.0,
  durationSeconds: 7200.0,
  geometryPoints: [
    RoutePoint(latitude: 10.06, longitude: 76.62),
    RoutePoint(latitude: 10.075, longitude: 76.84),
    RoutePoint(latitude: 10.0889, longitude: 77.0595),
  ],
  steps: [
    RouteStep(
      instruction: 'Continue east on NH 85',
      distanceMeters: 35000.0,
      durationSeconds: 3600.0,
    ),
  ],
  attribution: '© openrouteservice by HeiGIT',
);

RecommendationItem _sampleRouteItem({
  String id = 'stop-1',
  String name = 'Neriamangalam Viewpoint Cafe',
  String category = 'cafe',
}) => RecommendationItem(
  place: CanonicalPlace(
    placeId: id,
    provider: 'geoapify',
    name: name,
    category: category,
    latitude: 10.072,
    longitude: 76.81,
    distanceMeters: 18500.0,
    rating: null,
    openingHoursText: null,
    attribution: 'Powered by Geoapify | © OpenStreetMap contributors',
  ),
  score: 0.89,
  reasons: const ['Matches your cafe preference', 'Along your route'],
  detourMinutes: 4.0,
  detourDistanceMeters: 1200.0,
);

void main() {
  test(
    'debounces geocoding search and ignores queries shorter than 3 chars',
    () async {
      final repo = FakeDestinationRepository(
        onSearch: (query) async => [_sampleDestination()],
      );
      final notifier = DestinationNotifier(
        repo,
        searchDebounce: const Duration(milliseconds: 20),
      );
      addTearDown(notifier.dispose);

      notifier.onSearchQueryChanged('Mu');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(repo.searchCalls, 0);
      expect(notifier.state.searchResults, isEmpty);

      notifier.onSearchQueryChanged('Munnar');
      expect(notifier.state.isSearching, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      for (var i = 0; i < 20 && notifier.state.isSearching; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(repo.searchCalls, 1);
      expect(notifier.state.isSearching, isFalse);
      expect(notifier.state.searchResults, hasLength(1));
      expect(notifier.state.searchResults.first.name, 'Munnar Town');
    },
  );

  test(
    'Rule 5 / AC-15: failed reroute preserves last valid routePlan and items',
    () async {
      var failNext = false;
      final repo = FakeDestinationRepository(
        onFetchRoute:
            ({
              required double originLat,
              required double originLng,
              required GeocodeCandidate destination,
              String? focusCategory,
              String? tripPurpose,
            }) async {
              if (failNext) {
                throw const NetworkException(
                  code: 'network_error',
                  userMessage: 'Routing server unreachable.',
                );
              }
              return RecommendationFeed(
                mode: 'destination',
                generatedAt: DateTime.now().toUtc(),
                recommendations: [_sampleRouteItem()],
                limitedMode: false,
                providerUsed: 'openrouteservice',
                attribution: '© openrouteservice by HeiGIT',
                route: _sampleRoutePlan(),
              );
            },
      );

      final notifier = DestinationNotifier(repo);
      addTearDown(notifier.dispose);

      final origin = UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10.0,
        timestamp: DateTime.now(),
      );

      await notifier.setDestination(
        _sampleDestination(),
        origin,
        UserPreferences.defaults(),
      );
      expect(notifier.state.isActive, isTrue);
      expect(notifier.state.routePlan, isNotNull);
      expect(notifier.state.items, hasLength(1));
      expect(
        notifier.state.items.first.detourPreviewLabel,
        '+4 min · +1.2 km detour',
      );

      // Trigger a failing reroute and assert last valid route & items survive.
      failNext = true;
      await notifier.refreshManual();

      expect(notifier.state.errorMessage, 'Routing server unreachable.');
      expect(notifier.state.routePlan, isNotNull);
      expect(notifier.state.routePlan!.distanceMeters, 74500.0);
      expect(notifier.state.items, hasLength(1));
    },
  );

  test('focus filter and explicit clearDestination reset cleanly', () async {
    String? lastFocus;
    final repo = FakeDestinationRepository(
      onFetchRoute:
          ({
            required double originLat,
            required double originLng,
            required GeocodeCandidate destination,
            String? focusCategory,
            String? tripPurpose,
          }) async {
            lastFocus = focusCategory;
            return RecommendationFeed(
              mode: 'destination',
              generatedAt: DateTime.now().toUtc(),
              recommendations: [_sampleRouteItem()],
              limitedMode: false,
              providerUsed: 'openrouteservice',
              attribution: '© openrouteservice by HeiGIT',
              route: _sampleRoutePlan(),
            );
          },
    );

    final notifier = DestinationNotifier(repo);
    addTearDown(notifier.dispose);

    final origin = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: DateTime.now(),
    );

    await notifier.setDestination(
      _sampleDestination(),
      origin,
      UserPreferences.defaults(),
    );
    await notifier.applyFocusCategory('fuel');
    expect(lastFocus, 'fuel');
    expect(notifier.state.hasFocus, isTrue);

    await notifier.clearFocus();
    expect(lastFocus, isNull);
    expect(notifier.state.hasFocus, isFalse);

    notifier.clearDestination();
    expect(notifier.state.isActive, isFalse);
    expect(notifier.state.routePlan, isNull);
    expect(notifier.state.items, isEmpty);
  });
}
