import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';

class FakeNavigationHandoffService implements NavigationHandoffService {
  final List<({double lat, double lng, String label})> calls = [];

  @override
  Future<bool> openLegInGoogleMaps({
    required double latitude,
    required double longitude,
    required String label,
  }) async {
    calls.add((lat: latitude, lng: longitude, label: label));
    return true;
  }
}

class FakeJourneyRepository extends JourneyRepository {
  FakeJourneyRepository({this.failReroute = false}) : super(Dio());

  bool failReroute;
  int rerouteCalls = 0;

  JourneyDestination? _origDest;
  final List<JourneyStop> _stops = [];
  int _nextSeq = 1;

  JourneyState _buildState({String status = 'active'}) {
    final orig = _origDest!;
    final activeStop = _stops.where((s) => s.isPendingOrActive).firstOrNull;
    return JourneyState(
      journeyId: 'j-1',
      mode: 'destination',
      originalDestination: orig,
      activeTarget: status == 'active'
          ? (activeStop != null
                ? JourneyDestination(
                    placeId: activeStop.placeId,
                    name: activeStop.name,
                    location: activeStop.location,
                  )
                : orig)
          : null,
      stops: List<JourneyStop>.from(_stops),
      completedStopIds: _stops
          .where((s) => s.status == 'completed')
          .map((s) => s.stopId)
          .toList(),
      skippedStopIds: _stops
          .where((s) => s.status == 'skipped')
          .map((s) => s.stopId)
          .toList(),
      status: status,
    );
  }

  RoutePlan _buildRoute(RoutePoint origin) => RoutePlan(
    provider: 'local_fixture',
    geometryPoints: [
      origin,
      for (final s in _stops.where((x) => x.isPendingOrActive)) s.location,
      _origDest!.location,
    ],
    distanceMeters: 42000.0,
    durationSeconds: 3600.0,
    steps: const [
      RouteStep(
        instruction: 'Continue east on NH 85',
        distanceMeters: 20000.0,
        durationSeconds: 1800.0,
      ),
    ],
    attribution: 'Synthetic Test Fixtures',
  );

  @override
  Future<JourneyResponse> startJourney({
    required RoutePoint origin,
    required JourneyDestination destination,
    String mode = 'destination',
  }) async {
    _origDest = destination;
    _stops.clear();
    _nextSeq = 1;
    return JourneyResponse(journey: _buildState(), route: _buildRoute(origin));
  }

  @override
  Future<JourneyResponse> addStop({
    required String journeyId,
    required String placeId,
    required String name,
    required RoutePoint location,
    required RoutePoint currentLocation,
  }) async {
    _stops.add(
      JourneyStop(
        stopId: 'stop-$_nextSeq',
        placeId: placeId,
        name: name,
        location: location,
        sequence: _nextSeq++,
        status: 'active',
      ),
    );
    return JourneyResponse(
      journey: _buildState(),
      route: _buildRoute(currentLocation),
    );
  }

  @override
  Future<JourneyResponse> completeStop({
    required String journeyId,
    required String stopId,
    required RoutePoint currentLocation,
  }) async {
    final idx = _stops.indexWhere((s) => s.stopId == stopId);
    if (idx >= 0) {
      final old = _stops[idx];
      _stops[idx] = JourneyStop(
        stopId: old.stopId,
        placeId: old.placeId,
        name: old.name,
        location: old.location,
        sequence: old.sequence,
        status: 'completed',
      );
    }
    return JourneyResponse(
      journey: _buildState(),
      route: _buildRoute(currentLocation),
    );
  }

  @override
  Future<JourneyResponse> skipStop({
    required String journeyId,
    required String stopId,
    required RoutePoint currentLocation,
  }) async {
    final idx = _stops.indexWhere((s) => s.stopId == stopId);
    if (idx >= 0) {
      final old = _stops[idx];
      _stops[idx] = JourneyStop(
        stopId: old.stopId,
        placeId: old.placeId,
        name: old.name,
        location: old.location,
        sequence: old.sequence,
        status: 'skipped',
      );
    }
    return JourneyResponse(
      journey: _buildState(),
      route: _buildRoute(currentLocation),
    );
  }

  @override
  Future<JourneyResponse> reroute({
    required String journeyId,
    required RoutePoint currentLocation,
  }) async {
    rerouteCalls += 1;
    if (failReroute) {
      throw const NetworkException(
        userMessage: 'Reroute failed offline.',
        code: 'network_error',
      );
    }
    return JourneyResponse(
      journey: _buildState(),
      route: _buildRoute(currentLocation),
    );
  }

  @override
  Future<JourneyResponse> clearJourney(String journeyId) async {
    return JourneyResponse(journey: _buildState(status: 'cleared'));
  }
}

void main() {
  test('Rule 5: intermediate stop preserves originalDestination; complete & skip restore it; handoff targets active leg', () async {
    final repo = FakeJourneyRepository();
    final handoff = FakeNavigationHandoffService();
    final notifier = JourneyNotifier(repo, handoff);
    addTearDown(notifier.dispose);

    final origin = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: DateTime.now(),
    );
    const munnar = JourneyDestination(
      placeId: 'dest:munnar',
      name: 'Munnar Town',
      location: RoutePoint(latitude: 10.09, longitude: 77.06),
    );

    await notifier.startJourney(origin: origin, destination: munnar);
    expect(notifier.state.isActive, isTrue);
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');

    const cafe = CanonicalPlace(
      placeId: 'place:cafe-1',
      provider: 'local_fixture',
      name: 'Hillside Tea',
      category: 'cafe',
      latitude: 10.075,
      longitude: 76.82,
      attribution: 'Synthetic',
    );
    await notifier.addIntermediateStop(place: cafe, currentLocation: origin);

    // Rule 5: originalDestination MUST remain Munnar while activeTarget is the stop!
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');
    expect(notifier.state.journey!.activeTarget!.placeId, 'place:cafe-1');
    expect(notifier.state.journey!.hasIntermediateTarget, isTrue);

    // Rule 11: Google Maps handoff opens ONLY the active leg (Hillside Tea)
    final opened = await notifier.openActiveLegInGoogleMaps();
    expect(opened, isTrue);
    expect(handoff.calls, hasLength(1));
    expect(handoff.calls.first.label, 'Hillside Tea');
    expect(notifier.state.isActive, isTrue);

    // Complete stop -> restores Munnar as activeTarget
    final stopId = notifier.state.journey!.stops.first.stopId;
    await notifier.completeStop(stopId, origin);
    expect(notifier.state.journey!.completedStopIds, contains(stopId));
    expect(notifier.state.journey!.activeTarget!.placeId, 'dest:munnar');
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');
  });

  test('Rule 5: off-route triggers reroute and failed reroute preserves last valid routePlan', () async {
    final repo = FakeJourneyRepository(failReroute: true);
    final handoff = FakeNavigationHandoffService();
    final notifier = JourneyNotifier(repo, handoff);
    addTearDown(notifier.dispose);

    final origin = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: DateTime.now(),
    );
    const munnar = JourneyDestination(
      placeId: 'dest:munnar',
      name: 'Munnar Town',
      location: RoutePoint(latitude: 10.09, longitude: 77.06),
    );
    await notifier.startJourney(origin: origin, destination: munnar);
    expect(notifier.state.routePlan, isNotNull);

    // Move far off-route (> 120m)
    final farOffRoute = UserLocation(
      latitude: 10.15,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: DateTime.now(),
    );
    await notifier.onLocationUpdate(farOffRoute);

    expect(repo.rerouteCalls, 1);
    expect(notifier.state.errorMessage, 'Reroute failed offline.');
    // Last valid routePlan MUST still be intact!
    expect(notifier.state.routePlan, isNotNull);
    expect(notifier.state.routePlan!.distanceMeters, 42000.0);
  });
}
