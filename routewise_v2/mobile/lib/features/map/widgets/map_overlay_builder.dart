import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../models/map_models.dart';

/// Pure builders translating `MapViewState` into Google Maps `Marker` and
/// `Polyline` overlays.
abstract final class MapOverlayBuilder {
  static const String userLocationMarkerId = 'user_location';
  static const Color alternativeRouteColor = Color(0xFF64748B);

  static Set<Marker> buildMarkers(
    MapViewState state, {
    required ValueChanged<String> onPlaceTap,
  }) {
    final markers = <Marker>{};

    final userPos = state.userLocation;
    if (userPos != null) {
      markers.add(
        Marker(
          markerId: const MarkerId(userLocationMarkerId),
          position: userPos.toLatLng(),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueAzure,
          ),
          zIndexInt: 3,
          infoWindow: const InfoWindow(title: 'Your location'),
        ),
      );
    }

    for (final place in state.placeMarkers) {
      final isSelected = place.id == state.selectedPlaceId;
      final snippetParts = <String>[
        place.category,
        if (place.distanceMeters != null) formatDistance(place.distanceMeters!),
      ];

      markers.add(
        Marker(
          markerId: MarkerId('place_${place.id}'),
          position: place.position.toLatLng(),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            isSelected ? BitmapDescriptor.hueOrange : BitmapDescriptor.hueCyan,
          ),
          zIndexInt: isSelected ? 2 : 1,
          infoWindow: InfoWindow(
            title: place.name,
            snippet: snippetParts.join(' · '),
          ),
          onTap: () => onPlaceTap(place.id),
        ),
      );
    }

    return markers;
  }

  static Set<Polyline> buildPolylines(
    MapViewState state, {
    ValueChanged<String>? onRouteTap,
  }) {
    final polylines = <Polyline>{};

    for (final route in state.routePolylines) {
      if (!route.isRenderable) {
        continue;
      }
      polylines.add(
        Polyline(
          polylineId: PolylineId('route_${route.id}'),
          points: route.points
              .map((point) => point.toLatLng())
              .toList(growable: false),
          color: route.isSelected ? AppColors.primary : alternativeRouteColor,
          width: route.isSelected ? 6 : 4,
          zIndex: route.isSelected ? 2 : 1,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          consumeTapEvents: onRouteTap != null,
          onTap: onRouteTap == null ? null : () => onRouteTap(route.id),
        ),
      );
    }

    return polylines;
  }

  static String formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.round()} m';
    }
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }
}

