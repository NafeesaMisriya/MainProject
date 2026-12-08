import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/features/map/presentation/widgets/attribution_badge.dart';
import 'package:routewise/features/map/presentation/widgets/backend_status_banner.dart';
import 'package:routewise/features/map/providers/map_foundation_provider.dart';

typedef MapCanvasBuilder = Widget Function(
  BuildContext context,
  String styleUrl,
  VoidCallback onStyleLoaded,
);

/// Phase 1 foundation screen: MapLibre + OpenFreeMap canvas + backend health status.
class HomeMapScreen extends ConsumerWidget {
  const HomeMapScreen({super.key, this.mapBuilder});

  /// Optional builder override so widget tests can substitute a lightweight stub
  /// for the native Android MapLibre PlatformView.
  final MapCanvasBuilder? mapBuilder;

  static const CameraPosition _defaultOverviewCamera = CameraPosition(
    target: LatLng(20.5937, 78.9629),
    zoom: 4.5,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final state = ref.watch(mapFoundationProvider);
    final notifier = ref.read(mapFoundationProvider.notifier);

    final Widget mapCanvas = mapBuilder != null
        ? mapBuilder!(context, config.mapStyleUrl, notifier.onMapStyleLoaded)
        : MapLibreMap(
            key: const Key('routewise_maplibre_map'),
            styleString: config.mapStyleUrl,
            initialCameraPosition: _defaultOverviewCamera,
            myLocationEnabled: false,
            compassEnabled: true,
            rotateGesturesEnabled: true,
            tiltGesturesEnabled: true,
            attributionButtonMargins: const Point(-1000, -1000),
            onStyleLoadedCallback: notifier.onMapStyleLoaded,
          );

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: mapCanvas),
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: BackendStatusBanner(
                  healthAsync: state.backendHealth,
                  mapLoadState: state.mapLoadState,
                  onRetry: notifier.checkBackendHealth,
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
