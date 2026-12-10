import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';

/// Compact, non-flickering recommendation bottom panel shared by Explore & Destination modes.
class ExploreBottomPanel extends StatelessWidget {
  const ExploreBottomPanel({
    super.key,
    required this.exploreState,
    this.isDestinationMode = false,
    required this.onRefresh,
    required this.onSelectPlace,
    required this.onOpenDetails,
    required this.onSave,
    required this.onDismiss,
    required this.onLoadMore,
    required this.onFocusCategory,
    required this.onTripPurpose,
    required this.onClearFocus,
    this.onOpenDebugPanel,
  });

  final ExploreState exploreState;
  final bool isDestinationMode;
  final VoidCallback onRefresh;
  final void Function(RecommendationItem item) onSelectPlace;
  final void Function(RecommendationItem item) onOpenDetails;
  final void Function(CanonicalPlace place) onSave;
  final void Function(CanonicalPlace place) onDismiss;
  final VoidCallback onLoadMore;
  final void Function(String category) onFocusCategory;
  final void Function(String purpose) onTripPurpose;
  final VoidCallback onClearFocus;
  final VoidCallback? onOpenDebugPanel;

  static const _quickFilters = <(String type, String value, String label)>[
    ('purpose', 'quick_stop', 'Quick stop'),
    ('purpose', 'meal', 'Meal'),
    ('purpose', 'sightseeing', 'Sightseeing'),
    ('purpose', 'emergency', 'Emergency'),
    ('category', 'cafe', 'Cafes'),
    ('category', 'fuel', 'Fuel'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = exploreState.visibleItems;

    return Material(
      key: const Key('explore_bottom_panel'),
      elevation: 6,
      borderRadius: BorderRadius.circular(18),
      color: theme.colorScheme.surface.withValues(alpha: 0.96),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isDestinationMode ? Icons.alt_route : Icons.explore_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  isDestinationMode
                      ? (exploreState.hasFocus
                            ? 'Along route · Filtered'
                            : 'Along your route')
                      : (exploreState.hasFocus
                            ? 'Explore · Filtered'
                            : 'Explore nearby'),
                  style: theme.textTheme.titleSmall,
                ),
                if (exploreState.isRefreshing) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
                const Spacer(),
                if (kDebugMode && onOpenDebugPanel != null)
                  IconButton(
                    key: const Key('open_debug_panel_button'),
                    tooltip: 'Debug & Budget Panel',
                    icon: const Icon(Icons.bug_report_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: onOpenDebugPanel,
                  ),
                IconButton(
                  key: const Key('explore_refresh_button'),
                  tooltip: 'Refresh nearby places',
                  icon: const Icon(Icons.refresh, size: 18),
                  visualDensity: VisualDensity.compact,
                  onPressed: onRefresh,
                ),
              ],
            ),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  if (exploreState.hasFocus)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        key: const Key('clear_focus_chip'),
                        avatar: const Icon(Icons.close, size: 14),
                        label: Text(
                          isDestinationMode ? 'All along route' : 'All nearby',
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: onClearFocus,
                      ),
                    ),
                  for (final f in _quickFilters)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        key: Key('explore_filter_${f.$2}'),
                        label: Text(f.$3),
                        visualDensity: VisualDensity.compact,
                        selected:
                            (f.$1 == 'category' &&
                                exploreState.focusCategory == f.$2) ||
                            (f.$1 == 'purpose' &&
                                exploreState.tripPurpose == f.$2),
                        onSelected: (selected) {
                          if (!selected) {
                            onClearFocus();
                          } else if (f.$1 == 'category') {
                            onFocusCategory(f.$2);
                          } else {
                            onTripPurpose(f.$2);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (exploreState.limitedMode || exploreState.isOfflineFallback) ...[
              const SizedBox(height: 6),
              Container(
                key: const Key('explore_limited_banner'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  exploreState.isOfflineFallback
                      ? 'Offline · Showing last saved recommendations'
                      : 'Limited mode (${exploreState.limitedReason ?? 'quota'}) · Showing available results',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (exploreState.isLoading && visible.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      isDestinationMode
                          ? 'Finding places along your route...'
                          : 'Discovering nearby places...',
                    ),
                  ],
                ),
              )
            else if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        exploreState.errorMessage ??
                            (exploreState.limitedMode
                                ? 'No places available right now (${exploreState.limitedReason ?? 'limited mode'}).'
                                : 'No nearby places matched your current filters.'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: onRefresh,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else
              SizedBox(
                height: 174,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: visible.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    if (index == visible.length) {
                      return Center(
                        child: OutlinedButton.icon(
                          key: const Key('explore_show_more_button'),
                          onPressed: onLoadMore,
                          icon: const Icon(Icons.add),
                          label: const Text('Show more'),
                        ),
                      );
                    }
                    final item = visible[index];
                    final place = item.place;
                    final isSelected =
                        exploreState.selectedPlaceId == place.placeId;
                    final isSaved = exploreState.savedPlaceIds.contains(
                      place.placeId,
                    );

                    return SizedBox(
                      width: 248,
                      child: Card(
                        key: Key('recommendation_card_${place.placeId}'),
                        elevation: isSelected ? 4 : 1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: isSelected
                              ? BorderSide(
                                  color: theme.colorScheme.primary,
                                  width: 2,
                                )
                              : BorderSide.none,
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => onSelectPlace(item),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        place.name,
                                        style: theme.textTheme.titleSmall,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      place.category.replaceAll('_', ' '),
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: theme.colorScheme.primary,
                                          ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                if (item.detourPreviewLabel != null) ...[
                                  Text(
                                    item.detourPreviewLabel!,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.secondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                ],
                                Text(
                                  '${place.formattedDistance} · ${place.ratingLabel}',
                                  style: theme.textTheme.labelSmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  place.hoursLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (item.reasons.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Why: ${item.reasons.first}',
                                    style: theme.textTheme.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                                const Spacer(),
                                Row(
                                  children: [
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        minimumSize: const Size(0, 28),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () => onOpenDetails(item),
                                      child: const Text('Details'),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      tooltip: isSaved ? 'Saved' : 'Save',
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        isSaved
                                            ? Icons.bookmark
                                            : Icons.bookmark_border,
                                        size: 18,
                                      ),
                                      onPressed: () => onSave(place),
                                    ),
                                    IconButton(
                                      tooltip: 'Dismiss',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () => onDismiss(place),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
