import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:routewise_v2/core/permissions/permission_provider.dart';
import 'package:routewise_v2/core/permissions/permission_service.dart';

class _FakePermissionService implements PermissionService {
  _FakePermissionService({
    required this.initialStatuses,
    this.requestResults = const {},
    this.throwOnRequest = false,
  });

  final Map<AppPermission, AppPermissionStatus> initialStatuses;
  final Map<AppPermission, AppPermissionStatus> requestResults;
  final bool throwOnRequest;
  bool settingsOpened = false;

  @override
  Future<AppPermissionStatus> check(AppPermission permission) async {
    return initialStatuses[permission] ?? AppPermissionStatus.denied;
  }

  @override
  Future<AppPermissionStatus> request(AppPermission permission) async {
    if (throwOnRequest) {
      throw StateError('Simulated platform channel failure');
    }
    return requestResults[permission] ?? AppPermissionStatus.denied;
  }

  @override
  Future<bool> openAppSettings() async {
    settingsOpened = true;
    return true;
  }
}

void main() {
  group('PermissionController', () {
    test(
      'refreshes and updates statuses across granted, denied, and blocked',
      () async {
        final fakeService = _FakePermissionService(
          initialStatuses: {
            AppPermission.locationForeground: AppPermissionStatus.denied,
            AppPermission.microphone: AppPermissionStatus.permanentlyDenied,
            AppPermission.notifications: AppPermissionStatus.serviceDisabled,
          },
          requestResults: {
            AppPermission.locationForeground: AppPermissionStatus.granted,
          },
        );

        final container = ProviderContainer(
          overrides: [permissionServiceProvider.overrideWithValue(fakeService)],
        );
        addTearDown(container.dispose);

        await container.read(permissionProvider.notifier).refreshAll();
        final afterRefresh = container.read(permissionProvider);
        expect(
          afterRefresh.statusFor(AppPermission.locationForeground),
          AppPermissionStatus.denied,
        );
        expect(
          afterRefresh.statusFor(AppPermission.microphone),
          AppPermissionStatus.permanentlyDenied,
        );
        expect(
          afterRefresh.statusFor(AppPermission.notifications),
          AppPermissionStatus.serviceDisabled,
        );

        final result = await container
            .read(permissionProvider.notifier)
            .requestPermission(AppPermission.locationForeground);
        expect(result, AppPermissionStatus.granted);
        expect(
          container
              .read(permissionProvider)
              .statusFor(AppPermission.locationForeground)
              .isGranted,
          isTrue,
        );

        final opened = await container
            .read(permissionProvider.notifier)
            .openSettings();
        expect(opened, isTrue);
        expect(fakeService.settingsOpened, isTrue);
      },
    );

    test('handles platform exceptions safely without crashing', () async {
      final fakeService = _FakePermissionService(
        initialStatuses: const {},
        throwOnRequest: true,
      );

      final container = ProviderContainer(
        overrides: [permissionServiceProvider.overrideWithValue(fakeService)],
      );
      addTearDown(container.dispose);

      final result = await container
          .read(permissionProvider.notifier)
          .requestPermission(AppPermission.microphone);
      expect(result, AppPermissionStatus.denied);
      expect(container.read(permissionProvider).lastErrorMessage, isNotNull);
    });
  });
}
