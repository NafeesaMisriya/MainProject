import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';

/// Compact bottom navigation telemetry strip displayed during active navigation.
/// Shows ETA, remaining duration, remaining distance, reliable GPS speed, and
/// honest traffic data source without fabricating unavailable values.
class NavigationBottomBar extends StatelessWidget {
  const NavigationBottomBar({
    super.key,
    required this.journeyState,
    this.fallbackRoute,
    required this.onEndNavigation,
  });

  final JourneyControllerState journeyState;
  final RoutePlan? fallbackRoute;
  final VoidCallback onEndNavigation;

  String _formatEta(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    if (!journeyState.isActive) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final route = journeyState.routePlan ?? fallbackRoute;
    final remDist =
        journeyState.remainingDistanceMeters ?? route?.distanceMeters;
    final remDur =
        journeyState.remainingDurationSeconds ?? route?.durationSeconds;
    final eta = journeyState.estimatedArrivalTime;
    final speedKmh = journeyState.currentSpeedKmh;

    return Material(
      key: const Key('navigation_bottom_bar'),
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      color: theme.colorScheme.surface.withValues(alpha: 0.96),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        journeyState.destinationReached
                            ? 'Arrived'
                            : (remDur != null
                                  ? formatDurationSeconds(remDur)
                                  : 'Duration unavailable'),
                        key: const Key('nav_bottom_duration_text'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (remDist != null && !journeyState.destinationReached)
                        Text(
                          formatDistanceMeters(remDist),
                          key: const Key('nav_bottom_distance_text'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      if (eta != null && !journeyState.destinationReached)
                        Text(
                          'ETA ${_formatEta(eta)}',
                          key: const Key('nav_bottom_eta_text'),
                          style: theme.textTheme.labelSmall,
                        ),
                      if (speedKmh != null)
                        Text(
                          '${speedKmh.round()} km/h',
                          key: const Key('nav_bottom_speed_text'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (route != null && route.trafficDataSource == 'live')
                        Text(
                          route.trafficSourceLabel,
                          key: const Key('nav_bottom_traffic_text'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            FilledButton.tonal(
              key: const Key('nav_bottom_end_button'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: onEndNavigation,
              child: const Text('Exit'),
            ),
          ],
        ),
      ),
    );
  }
}
