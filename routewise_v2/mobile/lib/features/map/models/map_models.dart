import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Immutable WGS84 geographic coordinate used across RouteWise map components.
class MapPoint {
  const MapPoint({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  LatLng toLatLng() => LatLng(latitude, longitude);

  factory MapPoint.fromLatLng(LatLng value) =>
      MapPoint(latitude: value.latitude, longitude: value.longitude);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MapPoint &&
          runtimeType == other.runtimeType &&
          latitude == other.latitude &&
          longitude == other.longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() => 'MapPoint($latitude, $longitude)';
}

/// Place marker model rendered on Google Maps.
///
/// Missing fields stay null; nothing is fabricated.
class MapPlaceMarker {
  const MapPlaceMarker({
    required this.id,
    required this.name,
    required this.category,
    required this.position,
    this.subtitle,
    this.distanceMeters,
  });

  final String id;
  final String name;
  final String category;
  final MapPoint position;
  final String? subtitle;
  final double? distanceMeters;
}

/// Route polyline model rendered on Google Maps (primary or alternative route).
class MapRoutePolyline {
  const MapRoutePolyline({
    required this.id,
    required this.points,
    this.isSelected = false,
    this.label,
  });

  final String id;
  final List<MapPoint> points;
  final bool isSelected;
  final String? label;

  bool get isRenderable => points.length >= 2;
}

/// Computes safe Google Maps `LatLngBounds` for a set of points without
/// triggering southwest > northeast assertions or zero-area crashes.
abstract final class MapViewportBounds {
  static const double _minDeltaDegrees = 0.002;

  static LatLngBounds? fromPoints(Iterable<MapPoint> points) {
    final list = points.toList(growable: false);
    if (list.isEmpty) {
      return null;
    }

    var minLat = list.first.latitude;
    var maxLat = list.first.latitude;
    var minLng = list.first.longitude;
    var maxLng = list.first.longitude;

    for (final point in list.skip(1)) {
      if (point.latitude < minLat) minLat = point.latitude;
      if (point.latitude > maxLat) maxLat = point.latitude;
      if (point.longitude < minLng) minLng = point.longitude;
      if (point.longitude > maxLng) maxLng = point.longitude;
    }

    if ((maxLat - minLat).abs() < _minDeltaDegrees) {
      minLat -= _minDeltaDegrees / 2;
      maxLat += _minDeltaDegrees / 2;
    }
    if ((maxLng - minLng).abs() < _minDeltaDegrees) {
      minLng -= _minDeltaDegrees / 2;
      maxLng += _minDeltaDegrees / 2;
    }

    return LatLngBounds(
      southwest: LatLng(minLat, minLng),
      northeast: LatLng(maxLat, maxLng),
    );
  }
}

/// View model describing what `RouteWiseGoogleMap` renders at any instant.
class MapViewState {
  const MapViewState({
    this.initialCenter = defaultRegionalCenter,
    this.initialZoom = defaultZoom,
    this.userLocation,
    this.showMyLocationBlueDot = false,
    this.placeMarkers = const [],
    this.routePolylines = const [],
    this.selectedPlaceId,
    this.isMapReady = false,
    this.errorMessage,
  });

  /// Neutral regional overview center used only before a verified GPS fix
  /// arrives in Task 3.2 (never represented as a fake user location).
  static const MapPoint defaultRegionalCenter = MapPoint(
    latitude: 10.8505,
    longitude: 76.2711,
  );
  static const double defaultZoom = 11.5;

  final MapPoint initialCenter;
  final double initialZoom;
  final MapPoint? userLocation;
  final bool showMyLocationBlueDot;
  final List<MapPlaceMarker> placeMarkers;
  final List<MapRoutePolyline> routePolylines;
  final String? selectedPlaceId;
  final bool isMapReady;
  final String? errorMessage;

  MapPlaceMarker? get selectedPlace {
    final targetId = selectedPlaceId;
    if (targetId == null) {
      return null;
    }
    for (final place in placeMarkers) {
      if (place.id == targetId) {
        return place;
      }
    }
    return null;
  }

  bool get hasRenderableRoute =>
      routePolylines.any((polyline) => polyline.isRenderable);

  List<MapPoint> get fitTargetPoints {
    final points = <MapPoint>[];
    for (final route in routePolylines) {
      if (route.isRenderable) {
        points.addAll(route.points);
      }
    }
    if (points.isEmpty) {
      for (final place in placeMarkers) {
        points.add(place.position);
      }
      if (userLocation != null) {
        points.add(userLocation!);
      }
    }
    return points;
  }

  MapViewState copyWith({
    MapPoint? initialCenter,
    double? initialZoom,
    MapPoint? userLocation,
    bool clearUserLocation = false,
    bool? showMyLocationBlueDot,
    List<MapPlaceMarker>? placeMarkers,
    List<MapRoutePolyline>? routePolylines,
    String? selectedPlaceId,
    bool clearSelectedPlace = false,
    bool? isMapReady,
    String? errorMessage,
    bool clearError = false,
  }) {
    return MapViewState(
      initialCenter: initialCenter ?? this.initialCenter,
      initialZoom: initialZoom ?? this.initialZoom,
      userLocation: clearUserLocation
          ? null
          : (userLocation ?? this.userLocation),
      showMyLocationBlueDot:
          showMyLocationBlueDot ?? this.showMyLocationBlueDot,
      placeMarkers: placeMarkers ?? this.placeMarkers,
      routePolylines: routePolylines ?? this.routePolylines,
      selectedPlaceId: clearSelectedPlace
          ? null
          : (selectedPlaceId ?? this.selectedPlaceId),
      isMapReady: isMapReady ?? this.isMapReady,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

