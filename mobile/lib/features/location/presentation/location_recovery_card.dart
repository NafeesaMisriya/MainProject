import 'package:material_ui/material_ui.dart';

import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/features/location/providers/location_provider.dart';

/// Displays actionable recovery UI when location is denied, off, or unavailable,
/// or a non-blocking notice for approximate/stale fixes.
class LocationRecoveryCard extends StatelessWidget {
  const LocationRecoveryCard({
    super.key,
    required this.locationState,
    required this.onGrantPermission,
    required this.onOpenAppSettings,
    required this.onOpenLocationSettings,
    required this.onRetry,
  });

  final LocationState locationState;
  final VoidCallback onGrantPermission;
  final VoidCallback onOpenAppSettings;
  final VoidCallback onOpenLocationSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = locationState.status;

    if (status == LocationStatus.checking) {
      return const SizedBox.shrink();
    }

    if (status == LocationStatus.ready) {
      final loc = locationState.location;
      if (loc == null || (!loc.isApproximate && !locationState.isStale)) {
        return const SizedBox.shrink();
      }
      final noticeText = loc.isApproximate
          ? 'Using approximate location (~${loc.accuracyMeters.round()} m). Enable precise location in settings for better accuracy.'
          : 'Location fix may be stale. Tap refresh to update.';
      return Card(
        key: const Key('location_quality_notice'),
        color: theme.colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                Icons.gps_not_fixed,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  noticeText,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              TextButton(
                onPressed: loc.isApproximate ? onOpenAppSettings : onRetry,
                child: Text(loc.isApproximate ? 'Settings' : 'Refresh'),
              ),
            ],
          ),
        ),
      );
    }

    final (
      IconData icon,
      String title,
      String message,
      String primaryLabel,
      VoidCallback primaryAction,
    ) = switch (status) {
      LocationStatus.permissionDenied => (
        Icons.location_disabled,
        'Location permission needed',
        locationState.errorMessage ?? 'Grant foreground location permission so RouteWise can show your position on the map.',
        'Allow Location',
        onGrantPermission,
      ),
      LocationStatus.permissionDeniedForever => (
        Icons.location_off,
        'Location permission blocked',
        locationState.errorMessage ?? 'Location permission was permanently denied. Open App Settings to enable it.',
        'Open Settings',
        onOpenAppSettings,
      ),
      LocationStatus.serviceDisabled => (
        Icons.gps_off,
        'Location services are off',
        locationState.errorMessage ??
            'Turn on device Location (GPS) to display your current position.',
        'Enable GPS',
        onOpenLocationSettings,
      ),
      LocationStatus.unavailable => (
        Icons.location_searching,
        'Location unavailable',
        locationState.errorMessage ??
            'Could not obtain a GPS fix. Move to an open area or retry.',
        'Retry',
        onRetry,
      ),
      _ => (
        Icons.info_outline,
        'Location status',
        'Checking location...',
        'Retry',
        onRetry,
      ),
    };

    return Card(
      key: const Key('location_recovery_card'),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.error),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: 6),
            Text(message, style: theme.textTheme.bodySmall),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (status != LocationStatus.unavailable)
                  TextButton(
                    key: const Key('location_retry_button'),
                    onPressed: onRetry,
                    child: const Text('Retry'),
                  ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('location_primary_action_button'),
                  onPressed: primaryAction,
                  child: Text(primaryLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
