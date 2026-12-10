import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';

/// Maps ORS numeric maneuver codes and Geoapify string maneuver types to Material icons.
IconData maneuverIconForType(String? maneuverType) {
  final raw = (maneuverType ?? '').trim().toLowerCase();
  switch (raw) {
    case '0':
    case 'left':
    case 'turnleft':
      return Icons.turn_left;
    case '1':
    case 'right':
    case 'turnright':
      return Icons.turn_right;
    case '2':
    case 'sharpleft':
      return Icons.turn_sharp_left;
    case '3':
    case 'sharpright':
      return Icons.turn_sharp_right;
    case '4':
    case 'slightleft':
      return Icons.turn_slight_left;
    case '5':
    case 'slightright':
      return Icons.turn_slight_right;
    case '6':
    case 'straight':
    case 'continue':
      return Icons.straight;
    case '7':
    case '8':
    case 'roundabout':
      return Icons.roundabout_left;
    case '9':
    case 'uturn':
      return Icons.u_turn_left;
    case '10':
    case 'arrive':
    case 'destination':
      return Icons.flag;
    default:
      return Icons.navigation_outlined;
  }
}

/// Top advisory guidance, route-alternative selector & intermediate-stop banner (Rules 5 & 11).
class JourneyGuidanceBanner extends StatelessWidget {
  const JourneyGuidanceBanner({
    super.key,
    required this.journeyState,
    this.drivingMode = false,
    this.fallbackRoute,
    this.alternatives = const [],
    this.routeOptions = const RouteOptionsModel(),
    this.isLoadingAlternatives = false,
    this.onSelectAlternative,
    this.onChangeRouteOptions,
    this.onRetryRoute,
    required this.onCompleteStop,
    required this.onSkipStop,
    this.onRemoveStop,
    this.onMoveStopUp,
    required this.onOpenInGoogleMaps,
    required this.onRequestClearDestination,
  });

  final JourneyControllerState journeyState;
  final bool drivingMode;
  final RoutePlan? fallbackRoute;
  final List<RoutePlan> alternatives;
  final RouteOptionsModel routeOptions;
  final bool isLoadingAlternatives;
  final void Function(RoutePlan route)? onSelectAlternative;
  final void Function(RouteOptionsModel options)? onChangeRouteOptions;
  final VoidCallback? onRetryRoute;
  final void Function(String stopId) onCompleteStop;
  final void Function(String stopId) onSkipStop;
  final void Function(String stopId)? onRemoveStop;
  final void Function(String stopId)? onMoveStopUp;
  final VoidCallback onOpenInGoogleMaps;
  final VoidCallback onRequestClearDestination;

  String _formatEta(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return 'ETA $hh:$mm';
  }

  String _unavailableReasonText() {
    if (journeyState.errorMessage != null &&
        journeyState.errorMessage!.isNotEmpty) {
      return 'Route unavailable · ${journeyState.errorMessage}';
    }
    if (journeyState.limitedReason != null &&
        journeyState.limitedReason!.isNotEmpty) {
      return 'Route unavailable (${journeyState.limitedReason})';
    }
    return 'Route unavailable';
  }

  @override
  Widget build(BuildContext context) {
    final journey = journeyState.journey;
    if (journey == null || !journey.isActive) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final route = journeyState.routePlan ?? fallbackRoute;
    final step = journeyState.currentStep;
    final target = journey.activeTarget ?? journey.originalDestination;
    final remainingStops = journey.remainingStops;

    final remDist =
        journeyState.remainingDistanceMeters ?? route?.distanceMeters;
    final remDur =
        journeyState.remainingDurationSeconds ?? route?.durationSeconds;
    final eta = journeyState.estimatedArrivalTime;
    final speedKmh = journeyState.currentSpeedKmh;
    final nextTurnDist = journeyState.distanceToNextManeuverMeters;

    String distanceLabel = '';
    if (route != null) {
      if (remDist != null && journeyState.progressFraction > 0.02) {
        distanceLabel =
            '${formatDistanceMeters(remDist)} left of ${route.formattedDistance}';
      } else {
        distanceLabel = route.formattedDistance;
      }
    }

    String routeSummary;
    if (journeyState.destinationReached) {
      routeSummary = 'Destination reached';
    } else if (route != null) {
      final parts = <String>[
        distanceLabel,
        if (remDur != null)
          formatDurationSeconds(remDur)
        else
          route.formattedDuration,
        if (eta != null) _formatEta(eta),
        if (speedKmh != null) '${speedKmh.round()} km/h',
        route.trafficSourceLabel,
      ];
      routeSummary = parts.join(' · ');
    } else if (journeyState.isLoading || journeyState.isRerouting) {
      routeSummary = 'Computing route...';
    } else {
      routeSummary = _unavailableReasonText();
    }

    final maneuverLine = (step != null && !journeyState.destinationReached)
        ? (nextTurnDist != null && nextTurnDist > 0
              ? 'In ${formatDistanceMeters(nextTurnDist)} · ${step.instruction}'
              : step.instruction)
        : null;

    return Material(
      key: const Key('journey_guidance_banner'),
      elevation: 4,
      borderRadius: BorderRadius.circular(14),
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.97),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  journeyState.destinationReached
                      ? Icons.flag
                      : maneuverIconForType(step?.maneuverType),
                  key: const Key('journey_maneuver_icon'),
                  size: 22,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              journey.hasIntermediateTarget
                                  ? 'Next stop: ${target.name}'
                                  : 'To: ${journey.originalDestination.name}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (!drivingMode) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surface.withValues(
                                  alpha: 0.65,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Advisory',
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (journey.hasIntermediateTarget)
                        Text(
                          'Final destination: ${journey.originalDestination.name}',
                          key: const Key('preserved_original_destination_text'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (maneuverLine != null)
                        Text(
                          maneuverLine,
                          key: const Key('journey_next_maneuver_text'),
                          style:
                              (drivingMode
                                      ? theme.textTheme.titleSmall
                                      : theme.textTheme.bodySmall)
                                  ?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (!drivingMode || route == null)
                        Text(
                          routeSummary,
                          key: const Key('journey_route_summary_text'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('clear_destination_button'),
                  tooltip: 'Clear destination',
                  icon: Icon(
                    Icons.close,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                  onPressed: onRequestClearDestination,
                ),
              ],
            ),
            if (route != null && !journeyState.destinationReached) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  key: const Key('journey_progress_bar'),
                  value: journeyState.progressFraction.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: theme.colorScheme.surface.withValues(
                    alpha: 0.45,
                  ),
                ),
              ),
            ],
            if (!drivingMode &&
                onChangeRouteOptions != null &&
                !journeyState.destinationReached) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final pref in const [
                      ('fastest', 'Fastest'),
                      ('shortest', 'Shortest'),
                      ('easiest', 'Easiest'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: Key('route_pref_${pref.$1}'),
                          label: Text(pref.$2),
                          visualDensity: VisualDensity.compact,
                          selected: routeOptions.preference == pref.$1,
                          onSelected: (_) => onChangeRouteOptions!(
                            routeOptions.copyWith(preference: pref.$1),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        key: const Key('route_avoid_tolls_chip'),
                        label: const Text('No tolls'),
                        visualDensity: VisualDensity.compact,
                        selected: routeOptions.avoidTolls,
                        onSelected: (v) => onChangeRouteOptions!(
                          routeOptions.copyWith(avoidTolls: v),
                        ),
                      ),
                    ),
                    FilterChip(
                      key: const Key('route_avoid_highways_chip'),
                      label: const Text('No highways'),
                      visualDensity: VisualDensity.compact,
                      selected: routeOptions.avoidHighways,
                      onSelected: (v) => onChangeRouteOptions!(
                        routeOptions.copyWith(avoidHighways: v),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (!drivingMode &&
                alternatives.length > 1 &&
                onSelectAlternative != null) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: alternatives.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final alt = alternatives[idx];
                    final isSelected = route?.routeId == alt.routeId;
                    return ChoiceChip(
                      key: Key('route_alt_${alt.routeId}'),
                      selected: isSelected,
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${alt.label} · ${alt.formattedDuration} · ${alt.formattedDistance}'
                        '${alt.hasTolls == true ? ' · Tolls' : ''}',
                      ),
                      onSelected: (_) => onSelectAlternative!(alt),
                    );
                  },
                ),
              ),
            ],
            if (journeyState.arrivedStopNotice != null) ...[
              const SizedBox(height: 6),
              Text(
                journeyState.arrivedStopNotice!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (remainingStops.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: remainingStops.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, index) {
                    final stop = remainingStops[index];
                    return Container(
                      key: Key('journey_stop_chip_${stop.stopId}'),
                      padding: const EdgeInsets.only(left: 8, right: 4),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${index + 1}. ${stop.name}',
                            style: theme.textTheme.labelSmall,
                          ),
                          if (index > 0 && onMoveStopUp != null)
                            IconButton(
                              key: Key('move_stop_up_${stop.stopId}'),
                              tooltip: 'Move stop earlier',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 26,
                                minHeight: 26,
                              ),
                              icon: const Icon(Icons.arrow_upward, size: 15),
                              onPressed: () => onMoveStopUp!(stop.stopId),
                            ),
                          IconButton(
                            key: Key('complete_stop_${stop.stopId}'),
                            tooltip: 'Mark stop done',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            icon: const Icon(Icons.check, size: 16),
                            onPressed: () => onCompleteStop(stop.stopId),
                          ),
                          IconButton(
                            key: Key('skip_stop_${stop.stopId}'),
                            tooltip: 'Skip stop',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            icon: const Icon(Icons.skip_next, size: 16),
                            onPressed: () => onSkipStop(stop.stopId),
                          ),
                          if (onRemoveStop != null)
                            IconButton(
                              key: Key('remove_stop_${stop.stopId}'),
                              tooltip: 'Remove stop',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              icon: const Icon(Icons.delete_outline, size: 16),
                              onPressed: () => onRemoveStop!(stop.stopId),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
            if (!drivingMode ||
                (route == null &&
                    !journeyState.isLoading &&
                    !journeyState.isRerouting &&
                    onRetryRoute != null) ||
                journeyState.isRerouting ||
                journeyState.isLoading) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (route == null &&
                      !journeyState.isLoading &&
                      !journeyState.isRerouting &&
                      onRetryRoute != null)
                    FilledButton.tonalIcon(
                      key: const Key('retry_route_button'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                      ),
                      onPressed: onRetryRoute,
                      icon: const Icon(Icons.refresh, size: 14),
                      label: const Text('Retry route'),
                    ),
                  if (!drivingMode)
                    TextButton.icon(
                      key: const Key('open_leg_in_google_maps_button'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                      ),
                      onPressed: onOpenInGoogleMaps,
                      icon: const Icon(Icons.open_in_new, size: 14),
                      label: const Text('External Maps fallback'),
                    ),
                  if (journeyState.isRerouting ||
                      journeyState.isLoading ||
                      (!drivingMode && isLoadingAlternatives))
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
