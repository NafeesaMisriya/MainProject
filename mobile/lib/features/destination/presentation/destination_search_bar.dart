import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';

/// Top destination search bar with debounced autocomplete, standalone route
/// preview (distance, duration, ETA, alternatives, Start navigation), and clear confirmation.
class DestinationSearchBar extends StatefulWidget {
  const DestinationSearchBar({
    super.key,
    required this.destinationState,
    required this.onQueryChanged,
    required this.onSelectCandidate,
    required this.onRequestClearDestination,
    this.onStartNavigation,
    this.onSelectAlternative,
    this.onChangeRouteOptions,
    this.onRemovePlannedStop,
    this.onMovePlannedStopUp,
    this.onRetryRoute,
  });

  final DestinationState destinationState;
  final void Function(String query) onQueryChanged;
  final void Function(GeocodeCandidate candidate) onSelectCandidate;
  final VoidCallback onRequestClearDestination;
  final VoidCallback? onStartNavigation;
  final void Function(RoutePlan route)? onSelectAlternative;
  final void Function(RouteOptionsModel options)? onChangeRouteOptions;
  final void Function(String placeId)? onRemovePlannedStop;
  final void Function(String placeId)? onMovePlannedStopUp;
  final VoidCallback? onRetryRoute;

  @override
  State<DestinationSearchBar> createState() => _DestinationSearchBarState();
}

class _DestinationSearchBarState extends State<DestinationSearchBar> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _formatEtaFromDuration(double durationSeconds) {
    final eta = DateTime.now()
        .add(Duration(seconds: durationSeconds.round()))
        .toLocal();
    final hh = eta.hour.toString().padLeft(2, '0');
    final mm = eta.minute.toString().padLeft(2, '0');
    return 'ETA $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final destState = widget.destinationState;
    final activeDest = destState.activeDestination;

    if (activeDest != null) {
      final route = destState.routePlan;
      final summary = route != null
          ? '${route.formattedDistance} · ${route.formattedDuration} · ${_formatEtaFromDuration(route.durationSeconds)} · ${route.trafficSourceLabel}'
          : (destState.isLoading || destState.isRefreshing
                ? 'Computing route...'
                : (destState.errorMessage ??
                      (destState.limitedReason != null
                          ? 'Route unavailable (${destState.limitedReason})'
                          : 'Route unavailable')));
      return Material(
        key: const Key('active_destination_bar'),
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
                    Icons.route,
                    color: theme.colorScheme.onPrimaryContainer,
                    size: 20,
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
                                'To: ${activeDest.name}',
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
                                'Route preview',
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          key: const Key('route_preview_summary_text'),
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
                    onPressed: widget.onRequestClearDestination,
                  ),
                ],
              ),
              if (widget.onChangeRouteOptions != null) ...[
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
                            key: Key('preview_pref_${pref.$1}'),
                            label: Text(pref.$2),
                            visualDensity: VisualDensity.compact,
                            selected:
                                destState.routeOptions.preference == pref.$1,
                            onSelected: (_) => widget.onChangeRouteOptions!(
                              destState.routeOptions.copyWith(
                                preference: pref.$1,
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          key: const Key('preview_avoid_tolls_chip'),
                          label: const Text('No tolls'),
                          visualDensity: VisualDensity.compact,
                          selected: destState.routeOptions.avoidTolls,
                          onSelected: (v) => widget.onChangeRouteOptions!(
                            destState.routeOptions.copyWith(avoidTolls: v),
                          ),
                        ),
                      ),
                      FilterChip(
                        key: const Key('preview_avoid_highways_chip'),
                        label: const Text('No highways'),
                        visualDensity: VisualDensity.compact,
                        selected: destState.routeOptions.avoidHighways,
                        onSelected: (v) => widget.onChangeRouteOptions!(
                          destState.routeOptions.copyWith(avoidHighways: v),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (destState.plannedStops.isNotEmpty) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 32,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: destState.plannedStops.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, idx) {
                      final stop = destState.plannedStops[idx];
                      return Container(
                        key: Key('preview_stop_chip_${stop.placeId}'),
                        padding: const EdgeInsets.only(left: 8, right: 2),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface.withValues(
                            alpha: 0.9,
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${idx + 1}. ${stop.name}',
                              style: theme.textTheme.labelSmall,
                            ),
                            if (idx > 0 && widget.onMovePlannedStopUp != null)
                              IconButton(
                                key: Key(
                                  'preview_move_stop_up_${stop.placeId}',
                                ),
                                tooltip: 'Move stop earlier',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                icon: const Icon(Icons.arrow_upward, size: 14),
                                onPressed: () =>
                                    widget.onMovePlannedStopUp!(stop.placeId),
                              ),
                            if (widget.onRemovePlannedStop != null)
                              IconButton(
                                key: Key('preview_remove_stop_${stop.placeId}'),
                                tooltip: 'Remove stop',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                icon: const Icon(Icons.close, size: 14),
                                onPressed: () =>
                                    widget.onRemovePlannedStop!(stop.placeId),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
              if (destState.alternatives.length > 1 &&
                  widget.onSelectAlternative != null) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: destState.alternatives.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, idx) {
                      final alt = destState.alternatives[idx];
                      final isSelected = route?.routeId == alt.routeId;
                      return ChoiceChip(
                        key: Key('preview_alt_${alt.routeId}'),
                        selected: isSelected,
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${alt.label} · ${alt.formattedDuration} · ${alt.formattedDistance}',
                        ),
                        onSelected: (_) => widget.onSelectAlternative!(alt),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (widget.onStartNavigation != null)
                    FilledButton.icon(
                      key: const Key('start_navigation_button'),
                      onPressed: widget.onStartNavigation,
                      icon: const Icon(Icons.navigation, size: 16),
                      label: const Text('Start navigation'),
                    ),
                  if (route == null &&
                      !destState.isLoading &&
                      widget.onRetryRoute != null)
                    OutlinedButton.icon(
                      key: const Key('preview_retry_route_button'),
                      onPressed: widget.onRetryRoute,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry route'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          elevation: 3,
          borderRadius: BorderRadius.circular(14),
          color: theme.colorScheme.surface.withValues(alpha: 0.96),
          child: TextField(
            key: const Key('destination_search_input'),
            controller: _controller,
            textInputAction: TextInputAction.search,
            onChanged: widget.onQueryChanged,
            decoration: InputDecoration(
              hintText: 'Where to? (Optional — Explore active)',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: destState.isSearching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : (_controller.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _controller.clear();
                              widget.onQueryChanged('');
                              setState(() {});
                            },
                          )
                        : null),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
            ),
          ),
        ),
        if (destState.searchError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Material(
              elevation: 2,
              borderRadius: BorderRadius.circular(10),
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  destState.searchError!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ),
          ),
        if (destState.searchResults.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Material(
              key: const Key('destination_search_results'),
              elevation: 4,
              borderRadius: BorderRadius.circular(12),
              color: theme.colorScheme.surface,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 210),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: destState.searchResults.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final candidate = destState.searchResults[index];
                    return ListTile(
                      key: Key('destination_result_${candidate.placeId}'),
                      dense: true,
                      leading: const Icon(Icons.place_outlined, size: 18),
                      title: Text(
                        candidate.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: candidate.formattedAddress != null
                          ? Text(
                              candidate.formattedAddress!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      onTap: () {
                        _controller.clear();
                        FocusScope.of(context).unfocus();
                        widget.onSelectCandidate(candidate);
                      },
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}
