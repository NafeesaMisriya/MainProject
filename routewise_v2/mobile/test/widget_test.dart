import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:routewise_v2/app/app.dart';
import 'package:routewise_v2/core/network/api_client.dart';
import 'package:routewise_v2/core/network/api_error.dart';
import 'package:routewise_v2/core/network/client_id_store.dart';
import 'package:routewise_v2/core/widgets/state_views.dart';
import 'package:routewise_v2/features/map/models/map_models.dart';
import 'package:routewise_v2/features/map/widgets/routewise_google_map.dart';

class _NoopCameraDriver implements MapCameraDriver {
  @override
  Future<void> animateToBounds(LatLngBounds bounds, {double padding = 64}) async {}

  @override
  Future<void> animateToPosition(MapPoint target, {double? zoom}) async {}

  @override
  void dispose() {}

  @override
  Future<void> zoomIn() async {}

  @override
  Future<void> zoomOut() async {}
}

Widget _fakeMapSurface(BuildContext context, GoogleMapSurfaceConfig config) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    config.onCameraDriverReady(_NoopCameraDriver());
  });
  return const ColoredBox(
    key: Key('test-google-map-surface'),
    color: Color(0xFFE5EEF0),
  );
}

void main() {
  group('RouteWiseApp foundation shell', () {
    testWidgets('renders Explore Google Map, switches tabs, and displays healthy backend', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mapSurfaceBuilderProvider.overrideWithValue(_fakeMapSurface),
            clientIdStoreProvider.overrideWithValue(
              InMemoryClientIdStore(initialId: 'guest-widget-01'),
            ),
            backendHealthProvider.overrideWith(
              (ref) async => const HealthStatus(
                status: 'ok',
                appName: 'RouteWise v2',
                version: '0.1.0',
                environment: 'development',
                database: 'ok',
                databaseEngine: 'sqlite',
                googleMapsConfigured: true,
                googleNavigationSdkEnabled: false,
              ),
            ),
          ],
          child: const RouteWiseApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('RouteWise'), findsOneWidget);
      expect(find.text('Backend connected (v0.1.0)'), findsOneWidget);
      expect(find.byKey(const Key('test-google-map-surface')), findsOneWidget);
      expect(find.byTooltip('Zoom in'), findsOneWidget);

      // Switch to Interests tab.
      await tester.tap(find.text('Interests'));
      await tester.pumpAndSettle();
      expect(find.text('My Interests'), findsOneWidget);
      expect(find.text('Personal Interests Coming in Phase 6'), findsOneWidget);

      // Switch to Settings tab and verify guest session + permission controls.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Settings & Privacy'), findsOneWidget);
      expect(find.text('Guest session'), findsOneWidget);
      expect(find.text('Device Permissions'), findsOneWidget);

      // Tapping a permission check button when denied must not throw.
      await tester.tap(find.text('Check').first);
      await tester.pumpAndSettle();
      expect(find.text('Device Permissions'), findsOneWidget);
    });

    testWidgets('shows loading and error states cleanly for backend health', (
      tester,
    ) async {
      final completer = Completer<HealthStatus>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mapSurfaceBuilderProvider.overrideWithValue(_fakeMapSurface),
            backendHealthProvider.overrideWith((ref) => completer.future),
          ],
          child: const RouteWiseApp(),
        ),
      );
      await tester.pump();
      expect(find.text('Checking backend connection…'), findsOneWidget);

      // Complete with an ApiError and verify safe error UI renders.
      completer.completeError(
        const ApiError(
          errorCode: 'network_unavailable',
          message: 'Unable to reach the RouteWise server right now.',
          isNetworkError: true,
          isRetryable: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Backend unavailable'), findsOneWidget);
      expect(
        find.text('Unable to reach the RouteWise server right now.'),
        findsOneWidget,
      );
    });

    testWidgets('routes unknown paths to the safe error fallback view', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mapSurfaceBuilderProvider.overrideWithValue(_fakeMapSurface),
            backendHealthProvider.overrideWith(
              (ref) async => const HealthStatus(
                status: 'ok',
                appName: 'RouteWise v2',
                version: '0.1.0',
                environment: 'development',
                database: 'ok',
                databaseEngine: 'sqlite',
                googleMapsConfigured: true,
                googleNavigationSdkEnabled: false,
              ),
            ),
          ],
          child: const RouteWiseApp(initialRoute: '/does-not-exist'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page not found'), findsOneWidget);
      expect(find.text('Go home'), findsOneWidget);

      await tester.tap(find.text('Go home'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('test-google-map-surface')), findsOneWidget);
    });
  });

  group('Shared state view conventions', () {
    testWidgets(
      'AppLoadingView, AppEmptyView, and AppErrorView work with callbacks',
      (tester) async {
        var actionTapped = false;
        var retryTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const AppLoadingView(message: 'Fetching routes…'),
                    AppEmptyView(
                      icon: Icons.explore_outlined,
                      title: 'No stops yet',
                      message: 'Add a destination to begin.',
                      actionLabel: 'Explore',
                      onAction: () => actionTapped = true,
                    ),
                    AppErrorView(
                      title: 'Something went wrong',
                      message: 'Please retry shortly.',
                      onRetry: () => retryTapped = true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(find.text('Fetching routes…'), findsOneWidget);
        expect(find.text('No stops yet'), findsOneWidget);
        expect(find.text('Something went wrong'), findsOneWidget);

        await tester.tap(find.text('Explore'));
        await tester.tap(find.text('Try again'));
        expect(actionTapped, isTrue);
        expect(retryTapped, isTrue);
      },
    );
  });
}
