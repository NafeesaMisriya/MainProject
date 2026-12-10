import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';

IconData _categoryIcon(String category) {
  switch (category.toLowerCase()) {
    case 'cafe':
      return Icons.local_cafe_outlined;
    case 'restaurant':
    case 'special_food':
    case 'fast_food':
      return Icons.restaurant_outlined;
    case 'fuel':
    case 'ev_charging':
      return Icons.local_gas_station_outlined;
    case 'tourist_attraction':
    case 'scenic':
      return Icons.landscape_outlined;
    case 'hotel':
      return Icons.hotel_outlined;
    case 'hospital':
    case 'pharmacy':
      return Icons.local_hospital_outlined;
    case 'parking':
      return Icons.local_parking_outlined;
    default:
      return Icons.place_outlined;
  }
}

/// Compact, collapsible, map-first recommendation panel shared by Explore & Destination modes.
class ExploreBottomPanel extends StatefulWidget {
  const ExploreBottomPanel({
    super.key,
    required this.exploreState,
    this.isDestinationMode = false,
    this.initiallyCollapsed = false,
    this.preferenceSummary,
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
  final bool initiallyCollapsed;
  final String? preferenceSummary;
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

  @override
  State<ExploreBottomPanel> createState() => _ExploreBottomPanelState();
}

class _ExploreBottomPanelState extends State<ExploreBottomPanel> {
  late bool _collapsed;

  static const _quickFilters = <(String type, String value, String label)>[
    ('purpose', 'quick_stop', 'Quick stop'),
    ('purpose', 'meal', 'Meal'),
    ('purpose', 'sightseeing', 'Sightseeing'),
    ('purpose', 'emergency', 'Emergency'),
    ('category', 'cafe', 'Cafes'),
    ('category', 'fuel', 'Fuel'),
  ];

  @override
  void initState() {
    super.initState();
    _collapsed = widget.initiallyCollapsed;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final exploreState = widget.exploreState;
    final isDestinationMode = widget.isDestinationMode;
    final visible = exploreState.visibleItems;

    return Material(
      key: const Key('explore_bottom_panel'),
      elevation: 6,
      borderRadius: BorderRadius.circular(18),
      color: theme.colorScheme.surface.withValues(alpha: 0.96),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 12, _collapsed ? 8 : 10),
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
                if (!exploreState.hasFocus &&
                    widget.preferenceSummary != null &&
                    widget.preferenceSummary!.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      widget.preferenceSummary!,
                      key: const Key('explore_preference_summary'),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
                if (_collapsed && visible.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· ${visible.length} places',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (exploreState.isRefreshing) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
                const Spacer(),
                if (kDebugMode && widget.onOpenDebugPanel != null)
                  IconButton(
                    key: const Key('open_debug_panel_button'),
                    tooltip: 'Debug & Budget Panel',
                    icon: const Icon(Icons.bug_report_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onOpenDebugPanel,
                  ),
                IconButton(
                  key: const Key('explore_refresh_button'),
                  tooltip: 'Refresh nearby places',
                  icon: const Icon(Icons.refresh, size: 18),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onRefresh,
                ),
                IconButton(
                  key: const Key('explore_collapse_toggle'),
                  tooltip: _collapsed
                      ? 'Expand recommendations'
                      : 'Collapse recommendations',
                  icon: Icon(
                    _collapsed ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _collapsed = !_collapsed),
                ),
              ],
            ),
            if (!_collapsed) ...[
              SizedBox(
                height: 34,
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
                            isDestinationMode
                                ? 'All along route'
                                : 'All nearby',
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onClearFocus,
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
                              widget.onClearFocus();
                            } else if (f.$1 == 'category') {
                              widget.onFocusCategory(f.$2);
                            } else {
                              widget.onTripPurpose(f.$2);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
              if (exploreState.limitedMode ||
                  exploreState.isOfflineFallback) ...[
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
              const SizedBox(height: 6),
              if (exploreState.isLoading && visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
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
                  padding: const EdgeInsets.symmetric(vertical: 8),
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
                        onPressed: widget.onRefresh,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              else
                SizedBox(
                  height: 162,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: visible.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      if (index == visible.length) {
                        return Center(
                          child: OutlinedButton.icon(
                            key: const Key('explore_show_more_button'),
                            onPressed: widget.onLoadMore,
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
                        width: 236,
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
                            onTap: () => widget.onSelectPlace(item),
                            child: Padding(
                              padding: const EdgeInsets.all(9),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _categoryIcon(place.category),
                                        size: 16,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          place.name,
                                          style: theme.textTheme.titleSmall,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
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
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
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
                                  const SizedBox(height: 2),
                                  Text(
                                    place.hoursLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (item.reasons.isNotEmpty) ...[
                                    const SizedBox(height: 3),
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
                                          minimumSize: const Size(0, 26),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () =>
                                            widget.onOpenDetails(item),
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
                                          size: 17,
                                        ),
                                        onPressed: () => widget.onSave(place),
                                      ),
                                      IconButton(
                                        tooltip: 'Dismiss',
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.close, size: 17),
                                        onPressed: () =>
                                            widget.onDismiss(place),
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
          ],
        ),
      ),
    );
  }
}
