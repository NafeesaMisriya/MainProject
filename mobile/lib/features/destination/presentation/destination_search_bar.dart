import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';

/// Top destination search bar with debounced autocomplete results and explicit clear confirmation.
class DestinationSearchBar extends StatefulWidget {
  const DestinationSearchBar({
    super.key,
    required this.destinationState,
    required this.onQueryChanged,
    required this.onSelectCandidate,
    required this.onRequestClearDestination,
  });

  final DestinationState destinationState;
  final void Function(String query) onQueryChanged;
  final void Function(GeocodeCandidate candidate) onSelectCandidate;
  final VoidCallback onRequestClearDestination;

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final destState = widget.destinationState;
    final activeDest = destState.activeDestination;

    if (activeDest != null) {
      final route = destState.routePlan;
      final summary = route != null
          ? '${route.formattedDistance} · ${route.formattedDuration} (advisory)'
          : (destState.isLoading ? 'Computing route...' : 'Route unavailable');
      return Material(
        key: const Key('active_destination_bar'),
        elevation: 3,
        borderRadius: BorderRadius.circular(14),
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.96),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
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
                    Text(
                      'To: ${activeDest.name}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      summary,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                      maxLines: 1,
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
