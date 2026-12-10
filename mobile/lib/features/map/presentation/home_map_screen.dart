import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart' hide UserLocation;
import 'package:material_ui/material_ui.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/features/debug_panel/debug_panel_sheet.dart';
import 'package:routewise/features/destination/presentation/destination_search_bar.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/journey/presentation/journey_guidance_banner.dart';
import 'package:routewise/features/journey/presentation/navigation_bottom_bar.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/location/presentation/location_recovery_card.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/map/presentation/widgets/attribution_badge.dart';
import 'package:routewise/features/map/presentation/widgets/backend_status_banner.dart';
import 'package:routewise/features/map/providers/map_foundation_provider.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';
import 'package:routewise/features/recommendations/presentation/driving_recommendation_strip.dart';
import 'package:routewise/features/recommendations/presentation/explore_bottom_panel.dart';
import 'package:routewise/features/recommendations/presentation/place_details_sheet.dart';
import 'package:routewise/features/settings/presentation/settings_screen.dart';
import 'package:routewise/features/voice/presentation/voice_assistant_sheet.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

typedef MapCanvasBuilder = Widget Function(
  BuildContext context,
  String styleUrl,
  VoidCallback onStyleLoaded,
);

/// Main map screen: MapLibre + OpenFreeMap, live foreground location,
/// proactive Explore mode markers & recommendation cards, and settings access.
class HomeMapScreen extends ConsumerStatefulWidget {
  const HomeMapScreen({super.key, this.mapBuilder});

  /// Optional builder override so widget tests can substitute a stub
  /// for the native Android MapLibre PlatformView.
  final MapCanvasBuilder? mapBuilder;

  @override
  ConsumerState<HomeMapScreen> createState() => _HomeMapScreenState();
}

class _HomeMapScreenState extends ConsumerState<HomeMapScreen> {
  static const CameraPosition _defaultOverviewCamera = CameraPosition(
    target: LatLng(20.5937, 78.9629),
    zoom: 4.5,
  );

  MapLibreMapController? _mapController;
  final Map<String, RoutePlan> _lineIdToRoute = <String, RoutePlan>{};
  bool _hasCenteredOnUser = false;
  bool _followUserCamera = true;
  bool _styleLoaded = false;
  int _overlaySyncVersion = 0;

  @override
  void dispose() {
    _mapController?.onLineTapped.remove(_onRouteLineTapped);
    super.dispose();
  }

  void _onRouteLineTapped(Line line) {
    final tappedRoute = _lineIdToRoute[line.id];
    if (tappedRoute == null || !tappedRoute.hasUsableGeometry) return;
    final destState = ref.read(destinationProvider);
    final journeyState = ref.read(journeyProvider);
    final currentId =
        journeyState.routePlan?.routeId ?? destState.routePlan?.routeId;
    if (currentId == tappedRoute.routeId) return;

    ref.read(destinationProvider.notifier).selectAlternative(tappedRoute);
    if (journeyState.isActive) {
      ref.read(journeyProvider.notifier).selectAlternativeRoute(tappedRoute);
      ref.read(voiceProvider.notifier).resetTurnAnnouncements();
    } else {
      ref
          .read(voiceProvider.notifier)
          .announceJourneyEvent(
            eventId:
                'preview-alt-${tappedRoute.routeId}-${DateTime.now().millisecondsSinceEpoch}',
            message:
                'Selected ${tappedRoute.label} route, ${tappedRoute.formattedDistance}, ${tappedRoute.formattedDuration}.',
          );
    }
  }

  void _fitRouteBounds(List<RoutePoint> points) {
    final controller = _mapController;
    if (controller == null || points.isEmpty) return;
    if (points.length == 1) {
      _centerOnLatLng(
        points.first.latitude,
        points.first.longitude,
        zoom: 14.0,
      );
      return;
    }
    var minLat = points.first.latitude;
    var maxLat = points.first.latitude;
    var minLng = points.first.longitude;
    var maxLng = points.first.longitude;
    for (final pt in points) {
      if (pt.latitude < minLat) minLat = pt.latitude;
      if (pt.latitude > maxLat) maxLat = pt.latitude;
      if (pt.longitude < minLng) minLng = pt.longitude;
      if (pt.longitude > maxLng) maxLng = pt.longitude;
    }
    if ((maxLat - minLat).abs() < 1e-4 && (maxLng - minLng).abs() < 1e-4) {
      _centerOnLatLng(minLat, minLng, zoom: 14.5);
      return;
    }
    controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        left: 48,
        right: 48,
        top: 180,
        bottom: 260,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // Sequence Location permission before Microphone permission so Android never
      // cancels the second OS dialog when both are requested on the same frame.
      await ref.read(locationProvider.notifier).initialize(promptIfDenied: true);
      if (!mounted) return;
      await ref.read(voiceProvider.notifier).startDefaultHandsFreeSession();
    });
  }

  void _centerOnLatLng(double lat, double lng, {double zoom = 14.5}) {
    final controller = _mapController;
    if (controller == null) return;
    controller.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(target: LatLng(lat, lng), zoom: zoom),
      ),
    );
  }

  Future<void> _syncMapOverlays(
    ExploreState exploreState,
    DestinationState destState,
    JourneyControllerState journeyState,
  ) async {
    final controller = _mapController;
    if (controller == null || !_styleLoaded) return;
    final syncVersion = ++_overlaySyncVersion;
    try {
      await controller.clearLines();
      await controller.clearCircles();
      _lineIdToRoute.clear();
      if (syncVersion != _overlaySyncVersion) return;

      final activeRoute = journeyState.routePlan ?? destState.routePlan;
      if (journeyState.isActive || destState.isActive) {
        // Draw unselected alternative routes only during Route Preview (hidden in Driving Mode).
        if (!journeyState.isActive) {
          for (final alt in destState.alternatives) {
            if (activeRoute != null && alt.routeId == activeRoute.routeId) {
              continue;
            }
            if (!alt.hasUsableGeometry) continue;
            final altPts = alt.validGeometryPoints
                .map((pt) => LatLng(pt.latitude, pt.longitude))
                .toList();
            final line = await controller.addLine(
              LineOptions(
                geometry: altPts,
                lineColor: '#64748B',
                lineWidth: 5.5,
                lineOpacity: 0.75,
              ),
            );
            _lineIdToRoute[line.id] = alt;
          }
        }
        // Draw selected active route on top in high-contrast teal.
        if (activeRoute != null && activeRoute.hasUsableGeometry) {
          final routePoints = activeRoute.validGeometryPoints
              .map((pt) => LatLng(pt.latitude, pt.longitude))
              .toList();
          final line = await controller.addLine(
            LineOptions(
              geometry: routePoints,
              lineColor: '#0F766E',
              lineWidth: 6.5,
              lineOpacity: 0.98,
            ),
          );
          _lineIdToRoute[line.id] = activeRoute;
        }
      }

      // Draw pending/active intermediate stop pins (purple) for either active journey or route preview.
      if (journeyState.isActive) {
        final stops = journeyState.journey?.remainingStops ?? const [];
        for (final stop in stops) {
          await controller.addCircle(
            CircleOptions(
              geometry: LatLng(stop.location.latitude, stop.location.longitude),
              circleRadius: 10.0,
              circleColor: '#7C3AED',
              circleStrokeWidth: 2.5,
              circleStrokeColor: '#FFFFFF',
            ),
          );
        }
      } else if (destState.isActive) {
        for (final stop in destState.plannedStops) {
          await controller.addCircle(
            CircleOptions(
              geometry: LatLng(stop.latitude, stop.longitude),
              circleRadius: 10.0,
              circleColor: '#7C3AED',
              circleStrokeWidth: 2.5,
              circleStrokeColor: '#FFFFFF',
            ),
          );
        }
      }

      final destLoc =
          journeyState.journey?.originalDestination.location ??
          destState.activeDestination?.location;
      if (destLoc != null) {
        await controller.addCircle(
          CircleOptions(
            geometry: LatLng(destLoc.latitude, destLoc.longitude),
            circleRadius: 11.0,
            circleColor: '#DC2626',
            circleStrokeWidth: 2.5,
            circleStrokeColor: '#FFFFFF',
          ),
        );
      }

      final visibleItems = destState.isActive
          ? destState.items
                .where(
                  (item) => !exploreState.dismissedPlaceIds.contains(
                    item.place.placeId,
                  ),
                )
                .toList()
          : exploreState.visibleItems;
      final selectedPlaceId = destState.isActive
          ? destState.selectedPlaceId
          : exploreState.selectedPlaceId;

      // During active Driving Mode, keep the map uncluttered by showing at most
      // the top 3 upcoming recommendations (plus the currently selected place, if any).
      final mapPinItems = journeyState.isActive && visibleItems.length > 3
          ? <RecommendationItem>[
              ...visibleItems.take(3),
              ...visibleItems
                  .skip(3)
                  .where((item) => item.place.placeId == selectedPlaceId),
            ]
          : visibleItems;

      for (final item in mapPinItems) {
        final isSelected = selectedPlaceId == item.place.placeId;
        await controller.addCircle(
          CircleOptions(
            geometry: LatLng(item.place.latitude, item.place.longitude),
            circleRadius: isSelected ? 10.0 : 7.5,
            circleColor: isSelected ? '#D97706' : '#0F766E',
            circleStrokeWidth: 2.0,
            circleStrokeColor: '#FFFFFF',
          ),
        );
      }
    } catch (_) {
      // Map controller may be disposing during screen transitions.
    }
  }

  Future<void> _confirmClearDestination() async {
    final destName =
        ref.read(journeyProvider).journey?.originalDestination.name ??
        ref.read(destinationProvider).activeDestination?.name;
    if (destName == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('clear_destination_dialog'),
        title: const Text('Clear destination?'),
        content: Text('Stop routing to $destName and return to Explore mode?'),
        actions: [
          TextButton(
            key: const Key('cancel_clear_destination_button'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep destination'),
          ),
          FilledButton(
            key: const Key('confirm_clear_destination_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear destination'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      ref.read(destinationProvider.notifier).clearDestination();
      ref.read(voiceProvider.notifier).resetTurnAnnouncements();
      await ref.read(journeyProvider.notifier).clearJourney();
    }
  }

  /// Shared route-preview trigger for both destination search selection and
  /// Explore recommendation selection (independent of active navigation).
  Future<void> _previewRouteToDestination(GeocodeCandidate candidate) async {
    var loc = ref.read(locationProvider).location;
    if (loc == null) {
      await ref.read(locationProvider.notifier).refreshLocation();
      if (!mounted) return;
      loc = ref.read(locationProvider).location;
    }
    if (loc == null) return;
    final prefs = ref.read(preferencesProvider).preferences;
    await ref
        .read(destinationProvider.notifier)
        .setDestination(candidate, loc, prefs);
  }

  Future<void> _startNavigationForPreviewedDestination() async {
    final destState = ref.read(destinationProvider);
    final activeDest = destState.activeDestination;
    final plannedStops = List<CanonicalPlace>.from(destState.plannedStops);
    final loc = ref.read(locationProvider).location;
    if (activeDest == null || loc == null) return;
    final journeyNotifier = ref.read(journeyProvider.notifier);
    await journeyNotifier.startJourney(
      origin: loc,
      destination: JourneyDestination(
        placeId: activeDest.placeId,
        name: activeDest.name,
        location: activeDest.location,
      ),
      initialRoute: destState.routePlan,
    );
    if (!mounted) return;
    for (final stop in plannedStops) {
      await journeyNotifier.addIntermediateStop(
        place: stop,
        currentLocation: loc,
      );
      if (!mounted) return;
    }
  }

  /// Adds an intermediate stop to Route Preview ONLY without starting active navigation.
  Future<void> _addIntermediateStopFromPreview(CanonicalPlace place) async {
    await ref.read(destinationProvider.notifier).addPlannedStop(place);
  }

  String _formatPreferenceSummary(UserPreferences prefs) {
    final radiusMeters = prefs.preferredRadiusMeters;
    final radiusLabel = radiusMeters >= 1000
        ? '${(radiusMeters / 1000.0).toStringAsFixed(radiusMeters % 1000 == 0 ? 0 : 1)} km'
        : '$radiusMeters m';
    final count = prefs.categories.length;
    return '· $count interests · $radiusLabel';
  }

  void _openMapLayersSheet() {
    final mapNotifier = ref.read(mapFoundationProvider.notifier);
    final currentStyle = ref.read(mapFoundationProvider).layerStyle;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          key: const Key('map_layers_sheet'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Map style', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final style in MapLayerStyle.values)
                    ChoiceChip(
                      key: Key('map_layer_${style.name}'),
                      label: Text(style.label),
                      selected: currentStyle == style,
                      onSelected: (_) {
                        mapNotifier.selectLayerStyle(style);
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openPlaceDetails(RecommendationItem item) {
    final exploreNotifier = ref.read(exploreProvider.notifier);
    final journeyNotifier = ref.read(journeyProvider.notifier);
    final isSaved = ref
        .read(exploreProvider)
        .savedPlaceIds
        .contains(item.place.placeId);
    final hasActiveJourney = ref.read(journeyProvider).isActive;
    final isRoutePreview =
        !hasActiveJourney && ref.read(destinationProvider).isActive;
    final currentLoc = ref.read(locationProvider).location;
    final asCandidate = GeocodeCandidate(
      placeId: item.place.placeId,
      provider: item.place.provider,
      name: item.place.name,
      location: RoutePoint(
        latitude: item.place.latitude,
        longitude: item.place.longitude,
      ),
      formattedAddress: item.place.address,
      attribution: item.place.attribution,
    );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PlaceDetailsSheet(
        item: item,
        isSaved: isSaved,
        hasActiveJourney: hasActiveJourney,
        isRoutePreview: isRoutePreview,
        onAddStopOrNavigate: currentLoc != null
            ? () {
                if (hasActiveJourney) {
                  journeyNotifier.addIntermediateStop(
                    place: item.place,
                    currentLocation: currentLoc,
                  );
                } else if (isRoutePreview) {
                  _addIntermediateStopFromPreview(item.place);
                } else {
                  _previewRouteToDestination(asCandidate);
                }
              }
            : null,
        onUseAsNewDestination: currentLoc != null && isRoutePreview
            ? () => _previewRouteToDestination(asCandidate)
            : null,
        onSave: (collection) =>
            exploreNotifier.savePlace(item.place, collection: collection),
        onDismiss: () => exploreNotifier.dismissPlace(item.place),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(appConfigProvider);
    final mapState = ref.watch(mapFoundationProvider);
    final mapNotifier = ref.read(mapFoundationProvider.notifier);
    final locState = ref.watch(locationProvider);
    final locNotifier = ref.read(locationProvider.notifier);
    final exploreState = ref.watch(exploreProvider);
    final exploreNotifier = ref.read(exploreProvider.notifier);
    final destState = ref.watch(destinationProvider);
    final destNotifier = ref.read(destinationProvider.notifier);
    final journeyState = ref.watch(journeyProvider);
    final journeyNotifier = ref.read(journeyProvider.notifier);
    final voiceState = ref.watch(voiceProvider);
    final voiceNotifier = ref.read(voiceProvider.notifier);

    // Proactive Explore trigger: discover automatically once a usable location exists.
    ref.listen<LocationState>(locationProvider, (previous, next) {
      final loc = next.location;
      if (next.status == LocationStatus.ready && loc != null) {
        if (!_hasCenteredOnUser) {
          _hasCenteredOnUser = true;
          _centerOnLatLng(loc.latitude, loc.longitude);
        } else if (_followUserCamera && ref.read(journeyProvider).isActive) {
          _centerOnLatLng(loc.latitude, loc.longitude, zoom: 16.0);
        }
        final prefs = ref.read(preferencesProvider).preferences;
        final isDestActive = ref.read(destinationProvider).isActive;
        if (!isDestActive) {
          exploreNotifier.onLocationUpdate(loc, prefs);
        } else {
          final activeJourney = ref.read(journeyProvider);
          destNotifier.onLocationUpdate(
            loc,
            prefs,
            activeRoute: activeJourney.isActive
                ? activeJourney.routePlan
                : null,
          );
        }
        if (ref.read(journeyProvider).isActive) {
          journeyNotifier.onLocationUpdate(loc);
        }
      }
    });

    // Re-rank Explore or Destination feed whenever user preferences change (AC-21).
    ref.listen<PreferencesState>(preferencesProvider, (previous, next) {
      if (previous?.preferences != next.preferences) {
        exploreNotifier.onPreferencesChanged(next.preferences);
        if (ref.read(destinationProvider).isActive) {
          destNotifier.onPreferencesChanged(next.preferences);
        }
      }
    });

    // Keep MapLibre recommendation markers synced with visible Explore feed
    // and trigger automatic voice announcements for newly eligible places.
    ref.listen<ExploreState>(exploreProvider, (previous, next) {
      if (previous?.visibleItems != next.visibleItems ||
          previous?.selectedPlaceId != next.selectedPlaceId ||
          previous?.dismissedPlaceIds != next.dismissedPlaceIds) {
        _syncMapOverlays(
          next,
          ref.read(destinationProvider),
          ref.read(journeyProvider),
        );
        if (!ref.read(destinationProvider).isActive &&
            previous?.visibleItems != next.visibleItems &&
            next.visibleItems.isNotEmpty) {
          voiceNotifier.announceEligibleRecommendation(
            next.visibleItems,
            isDestinationMode: false,
            speedKmh: ref.read(locationProvider).location?.reliableSpeedKmh,
          );
        }
      }
    });

    // Keep MapLibre route polyline, destination pin, and route markers synced.
    ref.listen<DestinationState>(destinationProvider, (previous, next) {
      if (previous?.activeDestination?.placeId !=
              next.activeDestination?.placeId &&
          next.activeDestination != null) {
        voiceNotifier.resetRecommendationCooldown();
      }
      if (previous?.routePlan != next.routePlan ||
          previous?.alternatives != next.alternatives ||
          previous?.activeDestination != next.activeDestination ||
          previous?.plannedStops != next.plannedStops ||
          previous?.items != next.items ||
          previous?.selectedPlaceId != next.selectedPlaceId) {
        if (next.routePlan != null && next.routePlan!.hasUsableGeometry) {
          journeyNotifier.syncRouteFromDestination(next.routePlan!);
        }
        _syncMapOverlays(
          ref.read(exploreProvider),
          next,
          ref.read(journeyProvider),
        );
        if (previous?.routePlan != next.routePlan &&
            next.routePlan != null &&
            next.routePlan!.hasUsableGeometry) {
          _fitRouteBounds(next.routePlan!.validGeometryPoints);
        }
        if (previous?.items != next.items && next.items.isNotEmpty) {
          voiceNotifier.announceEligibleRecommendation(
            next.items,
            isDestinationMode: true,
            speedKmh: ref.read(locationProvider).location?.reliableSpeedKmh,
          );
        }
      }
    });

    // Keep MapLibre journey polyline, intermediate stop pins & spoken turns synced.
    ref.listen<JourneyControllerState>(journeyProvider, (previous, next) {
      if (previous?.isActive != true && next.isActive) {
        // Entering Driving Mode: lock camera follow on live GPS at navigation zoom.
        _followUserCamera = true;
        final liveLoc = ref.read(locationProvider).location;
        if (liveLoc != null) {
          _centerOnLatLng(liveLoc.latitude, liveLoc.longitude, zoom: 16.0);
        }
      }
      if (previous?.routePlan != next.routePlan ||
          previous?.journey != next.journey ||
          previous?.isActive != next.isActive) {
        _syncMapOverlays(
          ref.read(exploreProvider),
          ref.read(destinationProvider),
          next,
        );
        if (previous?.routePlan != next.routePlan &&
            next.routePlan != null &&
            next.routePlan!.hasUsableGeometry) {
          _fitRouteBounds(next.routePlan!.validGeometryPoints);
        }
      }
      final evt = next.lastEvent;
      if (evt != null && evt.id != previous?.lastEvent?.id) {
        voiceNotifier.announceJourneyEvent(
          eventId: evt.id,
          message: evt.announcement,
        );
        if (evt.refreshesCorridor && ref.read(destinationProvider).isActive) {
          destNotifier.refreshManual(activeRouteOverride: next.routePlan);
        }
      }
      if (next.isActive) {
        if (next.destinationReached &&
            !(previous?.destinationReached ?? false)) {
          voiceNotifier.announceTurnInstruction(
            stepKey: 'arrival',
            instruction: 'You have reached your destination.',
            distanceMeters: 0,
            isDestinationReached: true,
          );
        } else if (next.currentStep != null &&
            (previous?.currentStepIndex != next.currentStepIndex ||
                previous?.distanceToNextManeuverMeters !=
                    next.distanceToNextManeuverMeters)) {
          final step = next.currentStep!;
          voiceNotifier.announceTurnInstruction(
            stepKey:
                '${next.routePlan?.routeId ?? 'r'}:${next.currentStepIndex}',
            instruction: step.instruction,
            distanceMeters: next.distanceToNextManeuverMeters,
          );
        }
      }
    });

    final activeMapStyleUrl = mapState.layerStyle == MapLayerStyle.liberty
        ? config.mapStyleUrl
        : mapState.layerStyle.styleUrl;
    final Widget mapCanvas = widget.mapBuilder != null
        ? widget.mapBuilder!(
            context,
            activeMapStyleUrl,
            mapNotifier.onMapStyleLoaded,
          )
        : MapLibreMap(
            key: ValueKey('routewise_maplibre_${mapState.layerStyle.name}'),
            styleString: activeMapStyleUrl,
            initialCameraPosition: _defaultOverviewCamera,
            myLocationEnabled: locState.status == LocationStatus.ready,
            myLocationTrackingMode: MyLocationTrackingMode.none,
            compassEnabled: true,
            rotateGesturesEnabled: true,
            tiltGesturesEnabled: true,
            attributionButtonMargins: const Point(-1000, -1000),
            onMapCreated: (controller) {
              _mapController = controller;
              controller.onLineTapped.add(_onRouteLineTapped);
            },
            onStyleLoadedCallback: () {
              _styleLoaded = true;
              mapNotifier.onMapStyleLoaded();
              final loc = ref.read(locationProvider).location;
              if (loc != null && !_hasCenteredOnUser) {
                _hasCenteredOnUser = true;
                _centerOnLatLng(loc.latitude, loc.longitude);
              }
              _syncMapOverlays(
                ref.read(exploreProvider),
                ref.read(destinationProvider),
                ref.read(journeyProvider),
              );
            },
          );

    return Scaffold(
      // Prevent resizing the full-screen MapLibre VirtualDisplay when the
      // soft keyboard opens for DestinationSearchBar (avoids SurfaceSync ANR).
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(child: mapCanvas),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!journeyState.isActive ||
                      mapState.backendHealth.hasError) ...[
                    Row(
                      children: [
                        Expanded(
                          child: BackendStatusBanner(
                            healthAsync: mapState.backendHealth,
                            mapLoadState: mapState.mapLoadState,
                            onRetry: mapNotifier.checkBackendHealth,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          elevation: 3,
                          shape: const CircleBorder(),
                          color: Theme.of(context).colorScheme.surface
                              .withValues(alpha: 0.95),
                          child: IconButton(
                            key: const Key('open_settings_button'),
                            tooltip: 'Settings',
                            icon: const Icon(Icons.settings_outlined),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const SettingsScreen(),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (locState.status == LocationStatus.ready) ...[
                    if (journeyState.isActive)
                      JourneyGuidanceBanner(
                        journeyState: journeyState,
                        drivingMode: true,
                        fallbackRoute: destState.routePlan,
                        alternatives: destState.alternatives,
                        routeOptions: destState.routeOptions,
                        isLoadingAlternatives: destState.isLoadingAlternatives,
                        onSelectAlternative: (alt) {
                          destNotifier.selectAlternative(alt);
                          journeyNotifier.selectAlternativeRoute(alt);
                          voiceNotifier.resetTurnAnnouncements();
                        },
                        onChangeRouteOptions: (opts) async {
                          await destNotifier.fetchAlternatives(options: opts);
                          final updated = ref
                              .read(destinationProvider)
                              .routePlan;
                          if (updated != null && updated.hasUsableGeometry) {
                            journeyNotifier.selectAlternativeRoute(updated);
                            voiceNotifier.resetTurnAnnouncements();
                          }
                        },
                        onRetryRoute: locState.location != null
                            ? () =>
                                  journeyNotifier.retryRoute(locState.location!)
                            : null,
                        onCompleteStop: (stopId) {
                          final loc = locState.location;
                          if (loc != null) {
                            journeyNotifier.completeStop(stopId, loc);
                          }
                        },
                        onSkipStop: (stopId) {
                          final loc = locState.location;
                          if (loc != null) {
                            journeyNotifier.skipStop(stopId, loc);
                          }
                        },
                        onRemoveStop: (stopId) {
                          final loc = locState.location;
                          if (loc != null) {
                            journeyNotifier.removeStop(stopId, loc);
                          }
                        },
                        onMoveStopUp: (stopId) {
                          final loc = locState.location;
                          final stops =
                              journeyState.journey?.remainingStops ?? const [];
                          final idx = stops.indexWhere(
                            (s) => s.stopId == stopId,
                          );
                          if (loc != null && idx > 0) {
                            final reordered = stops
                                .map((s) => s.stopId)
                                .toList();
                            final moved = reordered.removeAt(idx);
                            reordered.insert(idx - 1, moved);
                            journeyNotifier.reorderStops(reordered, loc);
                          }
                        },
                        onOpenInGoogleMaps: () {
                          journeyNotifier.openActiveLegInGoogleMaps();
                        },
                        onRequestClearDestination: _confirmClearDestination,
                      )
                    else
                      DestinationSearchBar(
                        destinationState: destState,
                        onQueryChanged: (query) =>
                            destNotifier.onSearchQueryChanged(
                              query,
                              biasLocation: locState.location,
                            ),
                        onSelectCandidate: _previewRouteToDestination,
                        onStartNavigation:
                            _startNavigationForPreviewedDestination,
                        onSelectAlternative: (alt) {
                          destNotifier.selectAlternative(alt);
                        },
                        onChangeRouteOptions: (opts) {
                          destNotifier.fetchAlternatives(options: opts);
                        },
                        onRemovePlannedStop: (placeId) {
                          destNotifier.removePlannedStop(placeId);
                        },
                        onMovePlannedStopUp: (placeId) {
                          destNotifier.movePlannedStopUp(placeId);
                        },
                        onRetryRoute: destNotifier.refreshManual,
                        onRequestClearDestination: _confirmClearDestination,
                      ),
                    const SizedBox(height: 8),
                  ],
                  LocationRecoveryCard(
                    locationState: locState,
                    onGrantPermission: locNotifier.requestPermissionAndFetch,
                    onOpenAppSettings: locNotifier.openAppSettings,
                    onOpenLocationSettings: locNotifier.openLocationSettings,
                    onRetry: locNotifier.refreshLocation,
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (voiceState.isSpeaking) ...[
                              FilledButton.tonalIcon(
                                key: const Key('voice_stop_speaking_button'),
                                onPressed: voiceNotifier.stopSpeaking,
                                icon: const Icon(Icons.volume_off, size: 16),
                                label: const Text('Stop speaking'),
                              ),
                              const SizedBox(width: 6),
                            ],
                            ActionChip(
                              key: const Key('voice_hands_free_status_pill'),
                              visualDensity: VisualDensity.compact,
                              avatar: Icon(
                                voiceState.isSpeaking
                                    ? Icons.volume_up
                                    : (voiceState.isMicActive
                                          ? Icons.graphic_eq
                                          : Icons.mic_off_outlined),
                                size: 16,
                              ),
                              label: Text(
                                voiceState.isSpeaking
                                    ? 'Speaking'
                                    : (voiceState.isMicActive
                                          ? 'Listening'
                                          : 'Paused'),
                              ),
                              onPressed: voiceState.isSpeaking
                                  ? voiceNotifier.stopSpeaking
                                  : (voiceState.isMicActive
                                        ? voiceNotifier.stopHandsFreeSession
                                        : voiceNotifier.resumeHandsFreeSession),
                            ),
                            const SizedBox(width: 8),
                            FloatingActionButton.small(
                              key: const Key('voice_mute_toggle_fab'),
                              heroTag: 'voice_mute',
                              tooltip: voiceState.isMuted
                                  ? 'Unmute voice alerts'
                                  : 'Mute voice alerts',
                              onPressed: voiceNotifier.toggleMute,
                              child: Icon(
                                voiceState.isMuted
                                    ? Icons.volume_off
                                    : Icons.volume_up,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FloatingActionButton.small(
                              key: const Key('voice_mic_fab'),
                              heroTag: 'voice_mic',
                              tooltip: 'Voice assistant',
                              onPressed: () {
                                showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  barrierColor: Colors.black26,
                                  builder: (_) => const VoiceAssistantSheet(),
                                );
                              },
                              child: Icon(
                                voiceState.isListening
                                    ? Icons.mic
                                    : Icons.mic_none,
                              ),
                            ),
                            if (!journeyState.isActive) ...[
                              const SizedBox(width: 8),
                              FloatingActionButton.small(
                                key: const Key('map_layers_fab'),
                                heroTag: 'map_layers',
                                tooltip: 'Map layers',
                                onPressed: _openMapLayersSheet,
                                child: const Icon(Icons.layers_outlined),
                              ),
                            ],
                            const SizedBox(width: 8),
                            FloatingActionButton.small(
                              key: const Key('recenter_location_fab'),
                              heroTag: 'recenter_location',
                              tooltip: 'Center on my location',
                              onPressed: () {
                                _followUserCamera = true;
                                final loc = locState.location;
                                if (loc != null) {
                                  _centerOnLatLng(
                                    loc.latitude,
                                    loc.longitude,
                                    zoom: ref.read(journeyProvider).isActive
                                        ? 16.0
                                        : 14.5,
                                  );
                                } else {
                                  locNotifier.requestPermissionAndFetch();
                                }
                              },
                              child: Icon(
                                locState.status == LocationStatus.ready
                                    ? Icons.my_location
                                    : Icons.location_searching,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (locState.status == LocationStatus.ready &&
                        !journeyState.isActive) ...[
                      ExploreBottomPanel(
                        exploreState: destState.isActive
                            ? ExploreState(
                                items: destState.items,
                                isLoading: destState.isLoading,
                                isRefreshing: destState.isRefreshing,
                                limitedMode: destState.limitedMode,
                                limitedReason: destState.limitedReason,
                                errorMessage: destState.errorMessage,
                                providerUsed: destState.providerUsed,
                                attribution: destState.attribution,
                                focusCategory: destState.focusCategory,
                                tripPurpose: destState.tripPurpose,
                                selectedPlaceId: destState.selectedPlaceId,
                                savedPlaceIds: exploreState.savedPlaceIds,
                                dismissedPlaceIds:
                                    exploreState.dismissedPlaceIds,
                              )
                            : exploreState,
                        isDestinationMode: destState.isActive,
                        preferenceSummary: _formatPreferenceSummary(
                          ref.watch(preferencesProvider).preferences,
                        ),
                        onRefresh: destState.isActive
                            ? destNotifier.refreshManual
                            : exploreNotifier.refreshManual,
                        onSelectPlace: (item) {
                          if (journeyState.isActive || destState.isActive) {
                            // Route Preview: offer explicit Add as intermediate stop / Use as new destination.
                            // Active Navigation: offer Add as stop without replacing originalDestination.
                            if (destState.isActive) {
                              destNotifier.selectPlace(item.place.placeId);
                            } else {
                              exploreNotifier.selectPlace(item.place.placeId);
                            }
                            _centerOnLatLng(
                              item.place.latitude,
                              item.place.longitude,
                              zoom: 15.5,
                            );
                            _openPlaceDetails(item);
                          } else {
                            // Explore mode: tapping a recommendation opens a Route Preview directly.
                            exploreNotifier.selectPlace(item.place.placeId);
                            final candidate = GeocodeCandidate(
                              placeId: item.place.placeId,
                              provider: item.place.provider,
                              name: item.place.name,
                              location: RoutePoint(
                                latitude: item.place.latitude,
                                longitude: item.place.longitude,
                              ),
                              formattedAddress: item.place.address,
                              attribution: item.place.attribution,
                            );
                            _previewRouteToDestination(candidate);
                          }
                          voiceNotifier.announceSelectedPlace(item);
                        },
                        onOpenDetails: _openPlaceDetails,
                        onSave: (place) => exploreNotifier.savePlace(place),
                        onDismiss: (place) =>
                            exploreNotifier.dismissPlace(place),
                        onLoadMore: destState.isActive
                            ? destNotifier.refreshManual
                            : exploreNotifier.loadMore,
                        onFocusCategory: destState.isActive
                            ? destNotifier.applyFocusCategory
                            : exploreNotifier.applyFocusCategory,
                        onTripPurpose: destState.isActive
                            ? destNotifier.applyTripPurpose
                            : exploreNotifier.applyTripPurpose,
                        onClearFocus: destState.isActive
                            ? destNotifier.clearFocus
                            : exploreNotifier.clearFocus,
                        onOpenDebugPanel: kDebugMode
                            ? () {
                                showModalBottomSheet<void>(
                                  context: context,
                                  builder: (_) => const DebugPanelSheet(),
                                );
                              }
                            : null,
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (journeyState.isActive) ...[
                      if (locState.status == LocationStatus.ready) ...[
                        DrivingRecommendationStrip(
                          items: destState.items
                              .where(
                                (item) => !exploreState.dismissedPlaceIds
                                    .contains(item.place.placeId),
                              )
                              .toList(growable: false),
                          onSelectPlace: (item) {
                            destNotifier.selectPlace(item.place.placeId);
                            _centerOnLatLng(
                              item.place.latitude,
                              item.place.longitude,
                              zoom: 15.5,
                            );
                            _openPlaceDetails(item);
                            voiceNotifier.announceSelectedPlace(item);
                          },
                        ),
                        const SizedBox(height: 6),
                      ],
                      NavigationBottomBar(
                        journeyState: journeyState,
                        fallbackRoute: destState.routePlan,
                        onEndNavigation: _confirmClearDestination,
                      ),
                      const SizedBox(height: 6),
                    ],
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: AttributionBadge(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
