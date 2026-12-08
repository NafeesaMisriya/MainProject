import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/repositories/health_repository.dart';

class _FakeHealthRepository extends HealthRepository {
  _FakeHealthRepository(this._onFetch) : super(Dio());

  final Future<HealthStatus> Function() _onFetch;
  int calls = 0;

  @override
  Future<HealthStatus> fetchHealth() {
    calls++;
    return _onFetch();
  }
}

void main() {
  testWidgets(
    'renders map foundation, OpenFreeMap attribution, and healthy backend banner',
    (tester) async {
      String? capturedStyleUrl;
      var styleNotified = false;
      final fakeRepo = _FakeHealthRepository(
        () async => const HealthStatus(
          status: 'ok',
          app: 'RouteWise',
          version: '0.1.0',
          environment: 'development',
          database: 'ok',
          providers: <String, ProviderHealthInfo>{},
          flags: <String, bool>{},
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [healthRepositoryProvider.overrideWithValue(fakeRepo)],
          child: RouteWiseApp(
            mapBuilder: (context, styleUrl, onStyleLoaded) {
              capturedStyleUrl = styleUrl;
              if (!styleNotified) {
                styleNotified = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  onStyleLoaded();
                });
              }
              return const ColoredBox(
                key: Key('stub_map_canvas'),
                color: Colors.blueGrey,
              );
            },
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byKey(const Key('stub_map_canvas')), findsOneWidget);
      expect(capturedStyleUrl, AppConfig.defaultMapStyleUrl);
      expect(find.textContaining('Backend OK (v0.1.0)'), findsOneWidget);
      expect(find.textContaining('Map ready'), findsOneWidget);
      expect(find.byKey(const Key('map_attribution_badge')), findsOneWidget);
      expect(find.text(AppConfig.mapAttributionShort), findsOneWidget);

      await tester.tap(find.byKey(const Key('map_attribution_badge')));
      await tester.pumpAndSettle();
      expect(find.text('Map & Data Attribution'), findsOneWidget);
      expect(find.text(AppConfig.osmCopyrightUrl), findsOneWidget);
    },
  );

  testWidgets(
    'shows recoverable error banner with Retry when backend is unreachable',
    (tester) async {
      var shouldFail = true;
      final fakeRepo = _FakeHealthRepository(() async {
        if (shouldFail) {
          throw const NetworkException(
            userMessage: 'Unable to reach the RouteWise backend.',
          );
        }
        return const HealthStatus(
          status: 'ok',
          app: 'RouteWise',
          version: '0.1.0',
          environment: 'development',
          database: 'ok',
          providers: <String, ProviderHealthInfo>{},
          flags: <String, bool>{},
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [healthRepositoryProvider.overrideWithValue(fakeRepo)],
          child: RouteWiseApp(
            mapBuilder: (context, styleUrl, onStyleLoaded) {
              return const ColoredBox(
                key: Key('stub_map_canvas'),
                color: Colors.grey,
              );
            },
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(
        find.text('Unable to reach the RouteWise backend.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('backend_retry_button')), findsOneWidget);

      shouldFail = false;
      await tester.tap(find.byKey(const Key('backend_retry_button')));
      await tester.pumpAndSettle();

      expect(fakeRepo.calls, 2);
      expect(find.textContaining('Backend OK (v0.1.0)'), findsOneWidget);
    },
  );
}
