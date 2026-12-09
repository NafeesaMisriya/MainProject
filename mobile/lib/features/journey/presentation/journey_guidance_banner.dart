import 'package:material_ui/material_ui.dart';

import 'package:routewise/features/journey/providers/journey_provider.dart';

/// Top advisory guidance & intermediate-stop management banner (Rules 5 & 11).
class JourneyGuidanceBanner extends StatelessWidget {
  const JourneyGuidanceBanner({
    super.key,
    required this.journeyState,
    required this.onCompleteStop,
    required this.onSkipStop,
    required this.onOpenInGoogleMaps,
    required this.onRequestClearDestination,
  });

  final JourneyControllerState journeyState;
  final void Function(String stopId) onCompleteStop;
  final void Function(String stopId) onSkipStop;
  final VoidCallback onOpenInGoogleMaps;
  final VoidCallback onRequestClearDestination;

  @override
  Widget build(BuildContext context) {
    final journey = journeyState.journey;
    if (journey == null || !journey.isActive) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final route = journeyState.routePlan;
    final step = journeyState.currentStep;
    final target = journey.activeTarget ?? journey.originalDestination;
    final remainingStops = journey.remainingStops;

    final routeSummary = route != null
        ? '${route.formattedDistance} · ${route.formattedDuration}'
        : (journeyState.isLoading ? 'Computing route...' : 'Route unavailable');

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
                  Icons.navigation_outlined,
                  size: 20,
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
                      Text(
                        step != null
                            ? '${step.instruction} · $routeSummary'
                            : routeSummary,
                        style: theme.textTheme.bodySmall?.copyWith(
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
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                OutlinedButton.icon(
                  key: const Key('open_leg_in_google_maps_button'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  onPressed: onOpenInGoogleMaps,
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: const Text('Open leg in Google Maps'),
                ),
                if (journeyState.isRerouting) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
