import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'permission_service.dart';

/// Immutable snapshot of runtime permission states.
class PermissionState {
  const PermissionState({
    required this.statuses,
    this.isBusy = false,
    this.lastErrorMessage,
  });

  factory PermissionState.initial() {
    return PermissionState(
      statuses: {
        for (final permission in AppPermission.values)
          permission: AppPermissionStatus.unknown,
      },
    );
  }

  final Map<AppPermission, AppPermissionStatus> statuses;
  final bool isBusy;
  final String? lastErrorMessage;

  AppPermissionStatus statusFor(AppPermission permission) =>
      statuses[permission] ?? AppPermissionStatus.unknown;

  PermissionState copyWith({
    Map<AppPermission, AppPermissionStatus>? statuses,
    bool? isBusy,
    String? lastErrorMessage,
    bool clearError = false,
  }) {
    return PermissionState(
      statuses: statuses ?? this.statuses,
      isBusy: isBusy ?? this.isBusy,
      lastErrorMessage: clearError
          ? null
          : (lastErrorMessage ?? this.lastErrorMessage),
    );
  }
}

/// Riverpod controller for checking and requesting permissions without ever
/// throwing unhandled platform errors into the UI.
class PermissionController extends Notifier<PermissionState> {
  @override
  PermissionState build() => PermissionState.initial();

  Future<void> refreshAll() async {
    final service = ref.read(permissionServiceProvider);
    state = state.copyWith(isBusy: true, clearError: true);
    final updated = Map<AppPermission, AppPermissionStatus>.from(
      state.statuses,
    );
    String? errorMessage;

    for (final permission in AppPermission.values) {
      try {
        updated[permission] = await service.check(permission);
      } catch (_) {
        updated[permission] = AppPermissionStatus.unknown;
        errorMessage = 'Could not inspect all device permissions.';
      }
    }

    state = state.copyWith(
      statuses: updated,
      isBusy: false,
      lastErrorMessage: errorMessage,
    );
  }

  Future<AppPermissionStatus> requestPermission(
    AppPermission permission,
  ) async {
    final service = ref.read(permissionServiceProvider);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final result = await service.request(permission);
      final updated = Map<AppPermission, AppPermissionStatus>.from(
        state.statuses,
      )..[permission] = result;
      state = state.copyWith(statuses: updated, isBusy: false);
      return result;
    } catch (_) {
      final updated = Map<AppPermission, AppPermissionStatus>.from(
        state.statuses,
      )..[permission] = AppPermissionStatus.denied;
      state = state.copyWith(
        statuses: updated,
        isBusy: false,
        lastErrorMessage:
            'Could not request ${permission.title.toLowerCase()} permission.',
      );
      return AppPermissionStatus.denied;
    }
  }

  Future<bool> openSettings() async {
    final service = ref.read(permissionServiceProvider);
    try {
      return await service.openAppSettings();
    } catch (_) {
      state = state.copyWith(
        lastErrorMessage: 'Unable to open system settings on this device.',
      );
      return false;
    }
  }
}

/// Overridden with platform adapters in Phases 3 and 9 or fakes in tests.
final permissionServiceProvider = Provider<PermissionService>(
  (ref) => const DefaultPermissionService(),
);

/// Authoritative Riverpod provider for runtime permission state.
final permissionProvider =
    NotifierProvider<PermissionController, PermissionState>(
      PermissionController.new,
    );
