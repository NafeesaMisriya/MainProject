import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart' hide UserLocation;
import 'package:material_ui/material_ui.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/features/location/presentation/location_recovery_card.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/map/presentation/widgets/attribution_badge.dart';
import 'package:routewise/features/map/presentation/widgets/backend_status_banner.dart';
import 'package:routewise/features/map/providers/map_foundation_provider.dart';
import 'package:routewise/features/settings/presentation/settings_screen.dart';

typedef MapCanvasBuilder = Widget Function(
  BuildContext context,
  String styleUrl,
  VoidCallback onStyleLoaded,
);

/// Phase 1 + Phase 2 map screen: MapLibre + OpenFreeMap, live foreground location,
/// recovery states, backend health status, and settings access.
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
  bool _hasCenteredOnUser = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(locationProvider.notifier).initialize(promptIfDenied: true);
      }
    });
  }

  void _centerOnLocation(UserLocation location) {
    final controller = _mapController;
    if (controller == null) return;
    controller.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: LatLng(location.latitude, location.longitude),
          zoom: 14.5,
        ),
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

    ref.listen<LocationState>(locationProvider, (previous, next) {
      final loc = next.location;
      if (next.status == LocationStatus.ready &&
          loc != null &&
          !_hasCenteredOnUser) {
        _hasCenteredOnUser = true;
        _centerOnLocation(loc);
      }
    });

    final Widget mapCanvas = widget.mapBuilder != null
        ? widget.mapBuilder!(
            context,
            config.mapStyleUrl,
            mapNotifier.onMapStyleLoaded,
          )
        : MapLibreMap(
            key: const Key('routewise_maplibre_map'),
            styleString: config.mapStyleUrl,
            initialCameraPosition: _defaultOverviewCamera,
            myLocationEnabled: locState.status == LocationStatus.ready,
            myLocationTrackingMode: MyLocationTrackingMode.none,
            compassEnabled: true,
            rotateGesturesEnabled: true,
            tiltGesturesEnabled: true,
            attributionButtonMargins: const Point(-1000, -1000),
            onMapCreated: (controller) {
              _mapController = controller;
            },
            onStyleLoadedCallback: () {
              mapNotifier.onMapStyleLoaded();
              final loc = ref.read(locationProvider).location;
              if (loc != null && !_hasCenteredOnUser) {
                _hasCenteredOnUser = true;
                _centerOnLocation(loc);
              }
            },
          );

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: mapCanvas),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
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
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12, bottom: 52),
                child: FloatingActionButton.small(
                  key: const Key('recenter_location_fab'),
                  heroTag: 'recenter_location',
                  tooltip: 'Center on my location',
                  onPressed: () {
                    final loc = locState.location;
                    if (loc != null) {
                      _centerOnLocation(loc);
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
              ),
            ),
          ),
          const SafeArea(
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: AttributionBadge(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
