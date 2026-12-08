import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/features/map/providers/map_foundation_provider.dart';

/// Compact status pill surfacing backend health and map initialization state.
class BackendStatusBanner extends StatelessWidget {
  const BackendStatusBanner({
    super.key,
    required this.healthAsync,
    required this.mapLoadState,
    required this.onRetry,
  });

  final AsyncValue<HealthStatus> healthAsync;
  final MapLoadState mapLoadState;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final (
      IconData icon,
      Color color,
      String label,
      bool showRetry,
    ) = healthAsync.when(
      loading: () =>
          (Icons.sync, theme.colorScheme.primary, 'Checking backend...', false),
      data: (health) {
        if (health.isHealthy) {
          final mapTag = mapLoadState == MapLoadState.ready
              ? 'Map ready'
              : mapLoadState == MapLoadState.failed
              ? 'Map error'
              : 'Loading map';
          return (
            Icons.check_circle_outline,
            Colors.green.shade700,
            'Backend OK (v${health.version}) · $mapTag',
            false,
          );
        }
        return (
          Icons.warning_amber_rounded,
          Colors.orange.shade800,
          'Backend degraded (db: ${health.database})',
          true,
        );
      },
      error: (err, _) {
        final message = err is AppException
            ? err.userMessage
            : 'Backend unreachable';
        return (Icons.cloud_off, theme.colorScheme.error, message, true);
      },
    );

    return Material(
      key: const Key('backend_status_banner'),
      elevation: 3,
      borderRadius: BorderRadius.circular(24),
      color: theme.colorScheme.surface.withValues(alpha: 0.95),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (showRetry) ...[
              const SizedBox(width: 8),
              TextButton(
                key: const Key('backend_retry_button'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onRetry,
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
