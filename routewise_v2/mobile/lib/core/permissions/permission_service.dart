/// Runtime permissions required across RouteWise v2 phases.
enum AppPermission {
  locationForeground(
    title: 'Location',
    rationale:
        'Used to show your position on Google Maps and discover nearby places.',
  ),
  microphone(
    title: 'Microphone',
    rationale: 'Used only when you tap to speak to the voice travel assistant.',
  ),
  notifications(
    title: 'Notifications',
    rationale: 'Used for optional trip reminders and spoken-alert controls.',
  );

  const AppPermission({required this.title, required this.rationale});

  final String title;
  final String rationale;
}

/// Normalized cross-platform status for any runtime permission.
enum AppPermissionStatus {
  unknown,
  granted,
  denied,
  permanentlyDenied,
  serviceDisabled,
  restricted;

  bool get isGranted => this == AppPermissionStatus.granted;

  String get label {
    switch (this) {
      case AppPermissionStatus.unknown:
        return 'Not checked';
      case AppPermissionStatus.granted:
        return 'Allowed';
      case AppPermissionStatus.denied:
        return 'Not allowed';
      case AppPermissionStatus.permanentlyDenied:
        return 'Blocked in settings';
      case AppPermissionStatus.serviceDisabled:
        return 'Service turned off';
      case AppPermissionStatus.restricted:
        return 'Restricted';
    }
  }
}

/// Platform-agnostic permission service contract.
///
/// Phase 3 (location) and Phase 9 (microphone) plug native adapters into this
/// interface without changing consumers or crashing when denied.
abstract interface class PermissionService {
  Future<AppPermissionStatus> check(AppPermission permission);
  Future<AppPermissionStatus> request(AppPermission permission);
  Future<bool> openAppSettings();
}

/// Safe non-crashing default implementation used before native permission
/// adapters are bound in Phases 3 and 9.
class DefaultPermissionService implements PermissionService {
  const DefaultPermissionService();

  @override
  Future<AppPermissionStatus> check(AppPermission permission) async {
    return AppPermissionStatus.denied;
  }

  @override
  Future<AppPermissionStatus> request(AppPermission permission) async {
    return AppPermissionStatus.denied;
  }

  @override
  Future<bool> openAppSettings() async {
    return false;
  }
}
