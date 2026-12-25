import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';
import '../models/map_models.dart';
import 'map_overlay_builder.dart';

/// Camera driver abstraction wrapping `GoogleMapController` so camera actions
/// can be verified cleanly in unit and widget tests without Play Services.
abstract interface class MapCameraDriver {
  Future<void> animateToPosition(MapPoint target, {double? zoom});
  Future<void> animateToBounds(LatLngBounds bounds, {double padding = 64});
  Future<void> zoomIn();
  Future<void> zoomOut();
  void dispose();
}

/// Production `MapCameraDriver` backed by `GoogleMapController`.
class GoogleMapCameraDriver implements MapCameraDriver {
  GoogleMapCameraDriver(this._controller);

  final GoogleMapController _controller;

  @override
  Future<void> animateToPosition(MapPoint target, {double? zoom}) {
    final update = zoom != null
        ? CameraUpdate.newLatLngZoom(target.toLatLng(), zoom)
        : CameraUpdate.newLatLng(target.toLatLng());
    return _controller.animateCamera(update);
  }

  @override
  Future<void> animateToBounds(LatLngBounds bounds, {double padding = 64}) {
    return _controller.animateCamera(
      CameraUpdate.newLatLngBounds(bounds, padding),
    );
  }

  @override
  Future<void> zoomIn() => _controller.animateCamera(CameraUpdate.zoomIn());

  @override
  Future<void> zoomOut() => _controller.animateCamera(CameraUpdate.zoomOut());

  @override
  void dispose() => _controller.dispose();
}

/// Parameters forwarded to the underlying map surface (real `GoogleMap` or a
/// test double injected via `mapSurfaceBuilderProvider`).
class GoogleMapSurfaceConfig {
  const GoogleMapSurfaceConfig({
    required this.initialCameraPosition,
    required this.markers,
    required this.polylines,
    required this.myLocationEnabled,
    required this.onCameraDriverReady,
    required this.onMapTap,
    required this.onMapError,
  });

  final CameraPosition initialCameraPosition;
  final Set<Marker> markers;
  final Set<Polyline> polylines;
  final bool myLocationEnabled;
  final ValueChanged<MapCameraDriver> onCameraDriverReady;
  final VoidCallback onMapTap;
  final ValueChanged<String> onMapError;
}

typedef GoogleMapSurfaceBuilder = Widget Function(
  BuildContext context,
  GoogleMapSurfaceConfig config,
);

/// Optional test hook allowing widget tests to substitute the native Android
/// `GoogleMap` platform view with a deterministic test surface.
final mapSurfaceBuilderProvider = Provider<GoogleMapSurfaceBuilder?>(
  (ref) => null,
);

/// Interactive RouteWise v2 Google Maps view with camera controls, markers,
/// route polylines, selected-place overlay, and loading/error states.
class RouteWiseGoogleMap extends ConsumerStatefulWidget {
  const RouteWiseGoogleMap({
    super.key,
    required this.state,
    this.onPlaceSelected,
    this.onRouteSelected,
    this.onRetry,
    this.onReadyChanged,
    this.surfaceBuilder,
  });

  final MapViewState state;
  final ValueChanged<String?>? onPlaceSelected;
  final ValueChanged<String>? onRouteSelected;
  final VoidCallback? onRetry;
  final ValueChanged<bool>? onReadyChanged;
  final GoogleMapSurfaceBuilder? surfaceBuilder;

  @override
  ConsumerState<RouteWiseGoogleMap> createState() => _RouteWiseGoogleMapState();
}

class _RouteWiseGoogleMapState extends ConsumerState<RouteWiseGoogleMap> {
  MapCameraDriver? _cameraDriver;
  bool _internalReady = false;
  String? _internalError;
  int _surfaceGeneration = 0;

  bool get _isReady => widget.state.isMapReady || _internalReady;
  String? get _activeError => widget.state.errorMessage ?? _internalError;

  @override
  void dispose() {
    _cameraDriver?.dispose();
    super.dispose();
  }

  void _handleDriverReady(MapCameraDriver driver) {
    _cameraDriver?.dispose();
    _cameraDriver = driver;
    if (!_internalReady || _internalError != null) {
      setState(() {
        _internalReady = true;
        _internalError = null;
      });
    }
    widget.onReadyChanged?.call(true);
  }

  void _handleSurfaceError(String message) {
    setState(() {
      _internalError = message;
      _internalReady = false;
    });
    widget.onReadyChanged?.call(false);
  }

  void _handleRetry() {
    setState(() {
      _internalError = null;
      _internalReady = false;
      _surfaceGeneration++;
    });
    widget.onRetry?.call();
  }

  Future<void> _safeCameraAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _internalError = 'Unable to update map camera right now.';
        });
      }
    }
  }

  Future<void> _recenter() async {
    final driver = _cameraDriver;
    if (driver == null) return;
    final target = widget.state.userLocation ?? widget.state.initialCenter;
    final zoom = widget.state.userLocation != null
        ? 15.0
        : widget.state.initialZoom;
    await _safeCameraAction(() => driver.animateToPosition(target, zoom: zoom));
  }

  Future<void> _fitToRouteOrMarkers() async {
    final driver = _cameraDriver;
    if (driver == null) return;
    final bounds = MapViewportBounds.fromPoints(widget.state.fitTargetPoints);
    if (bounds == null) {
      await _recenter();
      return;
    }
    await _safeCameraAction(() => driver.animateToBounds(bounds));
  }

  @override
  Widget build(BuildContext context) {
    final markers = MapOverlayBuilder.buildMarkers(
      widget.state,
      onPlaceTap: (placeId) => widget.onPlaceSelected?.call(placeId),
    );
    final polylines = MapOverlayBuilder.buildPolylines(
      widget.state,
      onRouteTap: widget.onRouteSelected,
    );

    final initialCenter =
        widget.state.userLocation ?? widget.state.initialCenter;
    final surfaceConfig = GoogleMapSurfaceConfig(
      initialCameraPosition: CameraPosition(
        target: initialCenter.toLatLng(),
        zoom: widget.state.initialZoom,
      ),
      markers: markers,
      polylines: polylines,
      myLocationEnabled: widget.state.showMyLocationBlueDot,
      onCameraDriverReady: _handleDriverReady,
      onMapTap: () => widget.onPlaceSelected?.call(null),
      onMapError: _handleSurfaceError,
    );

    final effectiveBuilder =
        widget.surfaceBuilder ?? ref.watch(mapSurfaceBuilderProvider);

    final mapSurface = KeyedSubtree(
      key: ValueKey<int>(_surfaceGeneration),
      child: effectiveBuilder != null
          ? effectiveBuilder(context, surfaceConfig)
          : _DefaultGoogleMapSurface(config: surfaceConfig),
    );

    final selectedPlace = widget.state.selectedPlace;
    final errorMessage = _activeError;

    return Stack(
      children: [
        Positioned.fill(child: mapSurface),
        if (!_isReady && errorMessage == null)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface
                    .withValues(alpha: 0.78),
                child: const AppLoadingView(message: 'Loading Google Map…'),
              ),
            ),
          ),
        if (errorMessage != null)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: AppErrorView(
                title: 'Map unavailable',
                message: errorMessage,
                retryLabel: 'Retry map',
                onRetry: _handleRetry,
              ),
            ),
          ),
        if (_isReady && errorMessage == null)
          Positioned(
            right: AppSpacing.md,
            bottom: selectedPlace != null ? 156 : AppSpacing.lg,
            child: _MapCameraControls(
              hasFitTarget: widget.state.fitTargetPoints.isNotEmpty,
              hasUserLocation: widget.state.userLocation != null,
              onZoomIn: () {
                final driver = _cameraDriver;
                if (driver != null) {
                  _safeCameraAction(driver.zoomIn);
                }
              },
              onZoomOut: () {
                final driver = _cameraDriver;
                if (driver != null) {
                  _safeCameraAction(driver.zoomOut);
                }
              },
              onRecenter: _recenter,
              onFitBounds: _fitToRouteOrMarkers,
            ),
          ),
        if (selectedPlace != null && errorMessage == null)
          Positioned(
            left: AppSpacing.md,
            right: AppSpacing.md,
            bottom: AppSpacing.md,
            child: _SelectedPlaceCard(
              place: selectedPlace,
              onDismiss: () => widget.onPlaceSelected?.call(null),
            ),
          ),
      ],
    );
  }
}

class _DefaultGoogleMapSurface extends StatelessWidget {
  const _DefaultGoogleMapSurface({required this.config});

  final GoogleMapSurfaceConfig config;

  @override
  Widget build(BuildContext context) {
    return GoogleMap(
      initialCameraPosition: config.initialCameraPosition,
      markers: config.markers,
      polylines: config.polylines,
      myLocationEnabled: config.myLocationEnabled,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      compassEnabled: true,
      mapToolbarEnabled: false,
      onMapCreated: (controller) {
        config.onCameraDriverReady(GoogleMapCameraDriver(controller));
      },
      onTap: (_) => config.onMapTap(),
    );
  }
}

class _MapCameraControls extends StatelessWidget {
  const _MapCameraControls({
    required this.hasFitTarget,
    required this.hasUserLocation,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onRecenter,
    required this.onFitBounds,
  });

  final bool hasFitTarget;
  final bool hasUserLocation;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onRecenter;
  final VoidCallback onFitBounds;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final foreground = Theme.of(context).colorScheme.onSurface;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ControlButton(
          tooltip: 'Zoom in',
          icon: Icons.add_rounded,
          backgroundColor: surface,
          foregroundColor: foreground,
          onPressed: onZoomIn,
        ),
        const SizedBox(height: AppSpacing.xs),
        _ControlButton(
          tooltip: 'Zoom out',
          icon: Icons.remove_rounded,
          backgroundColor: surface,
          foregroundColor: foreground,
          onPressed: onZoomOut,
        ),
        if (hasFitTarget) ...[
          const SizedBox(height: AppSpacing.sm),
          _ControlButton(
            tooltip: 'Fit route',
            icon: Icons.fit_screen_rounded,
            backgroundColor: surface,
            foregroundColor: foreground,
            onPressed: onFitBounds,
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        _ControlButton(
          tooltip: hasUserLocation ? 'Center on my location' : 'Reset camera',
          icon: hasUserLocation
              ? Icons.my_location_rounded
              : Icons.center_focus_strong_rounded,
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          onPressed: onRecenter,
        ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.tooltip,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor,
      elevation: 2,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, color: foregroundColor),
      ),
    );
  }
}

class _SelectedPlaceCard extends StatelessWidget {
  const _SelectedPlaceCard({required this.place, required this.onDismiss});

  final MapPlaceMarker place;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metaParts = <String>[
      place.category,
      if (place.distanceMeters != null)
        MapOverlayBuilder.formatDistance(place.distanceMeters!),
    ];

    return Card(
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.place_rounded, color: theme.colorScheme.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    metaParts.join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (place.subtitle != null &&
                      place.subtitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      place.subtitle!,
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: 'Dismiss place details',
              onPressed: onDismiss,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
