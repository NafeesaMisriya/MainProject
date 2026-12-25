import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:routewise_v2/features/map/models/map_models.dart';
import 'package:routewise_v2/features/map/widgets/map_overlay_builder.dart';
import 'package:routewise_v2/features/map/widgets/routewise_google_map.dart';

class _FakeCameraDriver implements MapCameraDriver {
  int zoomInCalls = 0;
  int zoomOutCalls = 0;
  final List<MapPoint> animatedPositions = [];
  final List<double?> animatedZooms = [];
  final List<LatLngBounds> animatedBounds = [];
  bool disposed = false;
  bool throwOnAction = false;

  @override
  Future<void> animateToBounds(
    LatLngBounds bounds, {
    double padding = 64,
  }) async {
    if (throwOnAction) {
      throw StateError('Camera bounds failed');
    }
    animatedBounds.add(bounds);
  }

  @override
  Future<void> animateToPosition(MapPoint target, {double? zoom}) async {
    if (throwOnAction) {
      throw StateError('Camera move failed');
    }
    animatedPositions.add(target);
    animatedZooms.add(zoom);
  }

  @override
  Future<void> zoomIn() async {
    if (throwOnAction) {
      throw StateError('Zoom in failed');
    }
    zoomInCalls++;
  }

  @override
  Future<void> zoomOut() async {
    if (throwOnAction) {
      throw StateError('Zoom out failed');
    }
    zoomOutCalls++;
  }

  @override
  void dispose() {
    disposed = true;
  }
}

void main() {
  group('MapViewportBounds', () {
    test('returns null for empty points and expands single point safely', () {
      expect(MapViewportBounds.fromPoints(const []), isNull);

      final single = MapViewportBounds.fromPoints(const [
        MapPoint(latitude: 9.9312, longitude: 76.2673),
      ]);
      expect(single, isNotNull);
      expect(single!.southwest.latitude, lessThan(single.northeast.latitude));
      expect(single.southwest.longitude, lessThan(single.northeast.longitude));
    });

    test('computes enclosing bounds across route coordinates', () {
      final bounds = MapViewportBounds.fromPoints(const [
        MapPoint(latitude: 9.9312, longitude: 76.2673),
        MapPoint(latitude: 10.1076, longitude: 76.3516),
      ]);
      expect(bounds, isNotNull);
      expect(bounds!.southwest.latitude, closeTo(9.9312, 1e-6));
      expect(bounds.northeast.latitude, closeTo(10.1076, 1e-6));
      expect(bounds.southwest.longitude, closeTo(76.2673, 1e-6));
      expect(bounds.northeast.longitude, closeTo(76.3516, 1e-6));
    });
  });

  group('MapOverlayBuilder', () {
    test('builds user location marker and interactive place markers', () {
      String? tappedId;
      const state = MapViewState(
        userLocation: MapPoint(latitude: 9.9312, longitude: 76.2673),
        selectedPlaceId: 'p2',
        placeMarkers: [
          MapPlaceMarker(
            id: 'p1',
            name: 'Kochi Spice Cafe',
            category: 'Cafes',
            position: MapPoint(latitude: 9.96, longitude: 76.28),
            distanceMeters: 650,
          ),
          MapPlaceMarker(
            id: 'p2',
            name: 'Athirappilly Viewpoint',
            category: 'Nature',
            position: MapPoint(latitude: 10.2851, longitude: 76.5698),
            distanceMeters: 4250,
          ),
        ],
      );

      final markers = MapOverlayBuilder.buildMarkers(
        state,
        onPlaceTap: (id) => tappedId = id,
      );

      expect(markers.length, 3);
      expect(
        markers.any(
          (m) => m.markerId.value == MapOverlayBuilder.userLocationMarkerId,
        ),
        isTrue,
      );

      final selected = markers.firstWhere(
        (m) => m.markerId.value == 'place_p2',
      );
      final unselected = markers.firstWhere(
        (m) => m.markerId.value == 'place_p1',
      );
      expect(selected.zIndexInt, greaterThan(unselected.zIndexInt));
      expect(selected.infoWindow.snippet, 'Nature · 4.3 km');
      expect(unselected.infoWindow.snippet, 'Cafes · 650 m');

      selected.onTap?.call();
      expect(tappedId, 'p2');
    });

    test(
      'builds selected and alternative polylines while skipping invalid routes',
      () {
        String? tappedRouteId;
        const state = MapViewState(
          routePolylines: [
            MapRoutePolyline(
              id: 'primary',
              isSelected: true,
              points: [
                MapPoint(latitude: 9.9312, longitude: 76.2673),
                MapPoint(latitude: 10.0261, longitude: 76.3125),
              ],
            ),
            MapRoutePolyline(
              id: 'alt_1',
              isSelected: false,
              points: [
                MapPoint(latitude: 9.9312, longitude: 76.2673),
                MapPoint(latitude: 9.98, longitude: 76.34),
                MapPoint(latitude: 10.0261, longitude: 76.3125),
              ],
            ),
            MapRoutePolyline(
              id: 'degenerate',
              points: [MapPoint(latitude: 9.9312, longitude: 76.2673)],
            ),
          ],
        );

        final polylines = MapOverlayBuilder.buildPolylines(
          state,
          onRouteTap: (id) => tappedRouteId = id,
        );

        expect(polylines.length, 2);
        final primary = polylines.firstWhere(
          (p) => p.polylineId.value == 'route_primary',
        );
        final alt = polylines.firstWhere(
          (p) => p.polylineId.value == 'route_alt_1',
        );
        expect(primary.width, greaterThan(alt.width));
        expect(primary.zIndex, greaterThan(alt.zIndex));

        alt.onTap?.call();
        expect(tappedRouteId, 'alt_1');
      },
    );
  });

  group('RouteWiseGoogleMap widget', () {
    testWidgets(
      'transitions from loading to ready, executes camera controls, and handles place selection',
      (tester) async {
        final driver = _FakeCameraDriver();
        late GoogleMapSurfaceConfig capturedConfig;
        String? selectedPlaceId = 'p1';

        const state = MapViewState(
          userLocation: MapPoint(latitude: 9.9312, longitude: 76.2673),
          selectedPlaceId: 'p1',
          placeMarkers: [
            MapPlaceMarker(
              id: 'p1',
              name: 'Fort Kochi Tea House',
              category: 'Cafes',
              position: MapPoint(latitude: 9.9658, longitude: 76.2421),
              subtitle: 'Open now',
              distanceMeters: 1200,
            ),
          ],
          routePolylines: [
            MapRoutePolyline(
              id: 'r1',
              isSelected: true,
              points: [
                MapPoint(latitude: 9.9312, longitude: 76.2673),
                MapPoint(latitude: 9.9658, longitude: 76.2421),
              ],
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    return RouteWiseGoogleMap(
                      state: selectedPlaceId == null
                          ? state.copyWith(clearSelectedPlace: true)
                          : state.copyWith(selectedPlaceId: selectedPlaceId),
                      onPlaceSelected: (id) {
                        setState(() {
                          selectedPlaceId = id;
                        });
                      },
                      surfaceBuilder: (context, config) {
                        capturedConfig = config;
                        return const SizedBox.expand(
                          key: Key('fake-google-map-surface'),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        );

        // Before onCameraDriverReady fires, loading indicator is shown.
        expect(find.text('Loading Google Map…'), findsOneWidget);
        expect(capturedConfig.markers.length, 2);
        expect(capturedConfig.polylines.length, 1);

        // Mark map ready.
        capturedConfig.onCameraDriverReady(driver);
        await tester.pumpAndSettle();

        expect(find.text('Loading Google Map…'), findsNothing);
        expect(find.text('Fort Kochi Tea House'), findsOneWidget);
        expect(find.text('Cafes · 1.2 km'), findsOneWidget);

        // Camera controls delegate to MapCameraDriver.
        await tester.tap(find.byTooltip('Zoom in'));
        await tester.tap(find.byTooltip('Zoom out'));
        await tester.tap(find.byTooltip('Fit route'));
        await tester.tap(find.byTooltip('Center on my location'));
        await tester.pumpAndSettle();

        expect(driver.zoomInCalls, 1);
        expect(driver.zoomOutCalls, 1);
        expect(driver.animatedBounds.length, 1);
        expect(driver.animatedPositions.single, state.userLocation);

        // Dismiss selected place card.
        await tester.tap(find.byTooltip('Dismiss place details'));
        await tester.pumpAndSettle();
        expect(find.text('Fort Kochi Tea House'), findsNothing);
      },
    );

    testWidgets('shows map error state and supports retry recovery', (
      tester,
    ) async {
      var retryCount = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: RouteWiseGoogleMap(
                state: const MapViewState(
                  errorMessage:
                      'Google Maps could not initialize on this device.',
                ),
                onRetry: () => retryCount++,
                surfaceBuilder: (context, config) => const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Map unavailable'), findsOneWidget);
      expect(
        find.text('Google Maps could not initialize on this device.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Retry map'));
      await tester.pump();
      expect(retryCount, 1);
    });
  });
}
