import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';
import '../../location/location_models.dart';
import '../../location/location_provider.dart';
import '../../map/widgets/map_overlay_builder.dart';
import '../travel_models.dart';
import '../travel_providers.dart';
import 'recommendation_card.dart';

/// Multi-state Google Maps-inspired bottom sheet (collapsed, intermediate, expanded)
/// hosting recommendations, route preview, active journey stops, and place details.
class TravelBottomSheet extends ConsumerWidget {
  const TravelBottomSheet({super.key, required this.onConfirmAddStop});

  final Future<void> Function(RecommendationItemModel item) onConfirmAddStop;

  static const List<(String, String)> _quickFilters = [
    ('', 'All'),
    ('food', 'Food'),
    ('cafes', 'Cafes'),
    ('fuel', 'Fuel'),
    ('nature', 'Nature'),
    ('travel', 'Attractions'),
    ('shopping', 'Shopping'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = ref.watch(locationProvider);
    final session = ref.watch(travelSessionProvider);
    final theme = Theme.of(context);

    return DraggableScrollableSheet(
      initialChildSize: 0.34,
      minChildSize: 0.14,
      maxChildSize: 0.78,
      snap: true,
      snapSizes: const [0.14, 0.34, 0.78],
      builder: (context, scrollController) {
        return Material(
          color: theme.colorScheme.surface,
          elevation: 8,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.lg,
            ),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
              ),
              if (session.mode == SessionMode.routePreview)
                _RoutePreviewHeader(session: session),
              if (session.mode == SessionMode.activeNavigation &&
                  session.activeJourney != null)
                _ActiveJourneyStopsCard(journey: session.activeJourney!),
              _SheetTitleRow(session: session),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _quickFilters.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: AppSpacing.xs),
                  itemBuilder: (context, idx) {
                    final (catKey, label) = _quickFilters[idx];
                    final selected =
                        (catKey.isEmpty && session.focusCategory == null) ||
                        (catKey.isNotEmpty && session.focusCategory == catKey);
                    return ChoiceChip(
                      label: Text(label),
                      selected: selected,
                      onSelected: (_) {
                        ref
                            .read(travelSessionProvider.notifier)
                            .refreshRecommendations(
                              focusCategory: catKey.isEmpty ? null : catKey,
                              clearFocusCategory: catKey.isEmpty,
                            );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (session.limitedMode && session.noticeMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Card(
                    color: AppColors.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Text(
                        session.noticeMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
              if (!location.hasUsableFix)
                _LocationRecoveryCard(location: location)
              else if (session.isLoadingRecommendations &&
                  session.recommendations.isEmpty)
                const AppLoadingView(message: 'Discovering relevant places…')
              else if (session.errorMessage != null &&
                  session.recommendations.isEmpty)
                AppErrorView(
                  title: 'Recommendations unavailable',
                  message: session.errorMessage!,
                  onRetry: () => ref
                      .read(travelSessionProvider.notifier)
                      .refreshRecommendations(),
                )
              else if (session.recommendations.isEmpty)
                AppEmptyView(
                  icon: Icons.explore_outlined,
                  title: 'No matching places nearby',
                  message: 'Try widening your preferred radius or adjusting category preferences.',
                  actionLabel: 'Refresh',
                  onAction: () => ref
                      .read(travelSessionProvider.notifier)
                      .refreshRecommendations(),
                )
              else
                for (final item in session.recommendations) ...[
                  RecommendationCard(
                    item: item,
                    isSaved: session.savedPlaceIds.contains(item.place.placeId),
                    isSelected: session.selectedPlaceId == item.place.placeId,
                    hasActiveRoute: session.mode != SessionMode.explore,
                    onTap: () => ref
                        .read(travelSessionProvider.notifier)
                        .selectPlace(item.place.placeId),
                    onAddStopOrNavigate: () async {
                      if (session.mode == SessionMode.explore) {
                        await ref
                            .read(travelSessionProvider.notifier)
                            .previewDestination(item.place);
                      } else {
                        await onConfirmAddStop(item);
                      }
                    },
                    onToggleSave: () => ref
                        .read(travelSessionProvider.notifier)
                        .toggleSavePlace(item),
                    onDismiss: () => ref
                        .read(travelSessionProvider.notifier)
                        .dismissRecommendation(item),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _SheetTitleRow extends ConsumerWidget {
  const _SheetTitleRow({required this.session});

  final TravelSessionState session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = switch (session.mode) {
      SessionMode.explore => 'Recommended nearby',
      SessionMode.routePreview => 'Recommended along route',
      SessionMode.activeNavigation => 'Upcoming stops along route',
    };
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        if (session.isLoadingRecommendations)
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          IconButton(
            tooltip: 'Refresh recommendations',
            onPressed: () => ref
                .read(travelSessionProvider.notifier)
                .refreshRecommendations(),
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
      ],
    );
  }
}

class _RoutePreviewHeader extends ConsumerWidget {
  const _RoutePreviewHeader({required this.session});

  final TravelSessionState session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dest = session.previewDestination;
    final route = session.selectedRoute;
    final theme = Theme.of(context);
    if (dest == null) return const SizedBox.shrink();

    final mins = route != null ? (route.durationSeconds / 60).round() : null;
    final dist = route != null
        ? MapOverlayBuilder.formatDistance(route.distanceMeters.toDouble())
        : null;

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Route to ${dest.name}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (mins != null && dist != null)
                        Text(
                          '$mins min · $dist${session.previewStops.isNotEmpty ? ' · ${session.previewStops.length} stop(s)' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close preview',
                  onPressed: () =>
                      ref.read(travelSessionProvider.notifier).exitToExplore(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (session.routeAlternatives.length > 1) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                children: [
                  for (final alt in session.routeAlternatives)
                    ChoiceChip(
                      label: Text(
                        '${alt.summaryLabel} (${(alt.durationSeconds / 60).round()}m)',
                      ),
                      selected: alt.routeId == session.selectedRouteId,
                      onSelected: (_) => ref
                          .read(travelSessionProvider.notifier)
                          .selectRouteAlternative(alt.routeId),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: session.isLoadingRoute
                    ? null
                    : () => ref
                          .read(travelSessionProvider.notifier)
                          .startActiveNavigation(),
                icon: const Icon(Icons.navigation_rounded),
                label: const Text('Start navigation'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveJourneyStopsCard extends ConsumerWidget {
  const _ActiveJourneyStopsCard({required this.journey});

  final JourneyModel journey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pendingStops = journey.stops
        .where((s) => s.status == 'pending')
        .toList(growable: false);
    if (pendingStops.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Planned Stops (Final: ${journey.originalDestination.name})',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final stop in pendingStops)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.flag_outlined, size: 20),
                title: Text(stop.name),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Mark arrived',
                      onPressed: () => ref
                          .read(travelSessionProvider.notifier)
                          .completeActiveStop(stop.id),
                      icon: const Icon(Icons.check_circle_outline, size: 20),
                    ),
                    IconButton(
                      tooltip: 'Skip stop',
                      onPressed: () => ref
                          .read(travelSessionProvider.notifier)
                          .skipActiveStop(stop.id),
                      icon: const Icon(Icons.skip_next_rounded, size: 20),
                    ),
                    IconButton(
                      tooltip: 'Remove stop',
                      onPressed: () => ref
                          .read(travelSessionProvider.notifier)
                          .removeActiveStop(stop.id),
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LocationRecoveryCard extends ConsumerWidget {
  const _LocationRecoveryCard({required this.location});

  final LocationState location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBlocked =
        location.availability ==
        LocationAvailability.permissionPermanentlyDenied;
    final isDisabled =
        location.availability == LocationAvailability.serviceDisabled;

    return AppEmptyView(
      icon: Icons.location_off_outlined,
      title: isDisabled
          ? 'GPS is turned off'
          : 'Enable location for automatic Explore',
      message: location.errorMessage ?? 'Grant foreground location permission so RouteWise can discover relevant places automatically.',
      actionLabel: isBlocked
          ? 'Open app settings'
          : (isDisabled ? 'Open GPS settings' : 'Enable location'),
      onAction: () {
        if (isBlocked) {
          ref.read(locationProvider.notifier).openAppSettings();
        } else if (isDisabled) {
          ref.read(locationProvider.notifier).openLocationSettings();
        } else {
          ref.read(locationProvider.notifier).initializeAndTrack();
        }
      },
    );
  }
}
