import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../location/location_provider.dart';
import '../travel_models.dart';
import '../travel_providers.dart';
import '../travel_repository.dart';

/// Compact floating search bar with Google Places Autocomplete and Voice button.
class DestinationSearchBar extends ConsumerStatefulWidget {
  const DestinationSearchBar({super.key, required this.onOpenVoice});

  final VoidCallback onOpenVoice;

  @override
  ConsumerState<DestinationSearchBar> createState() =>
      _DestinationSearchBarState();
}

class _DestinationSearchBarState extends ConsumerState<DestinationSearchBar> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<AutocompleteSuggestionModel> _suggestions = const [];
  bool _isSearching = false;
  String? _searchError;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      setState(() {
        _suggestions = const [];
        _searchError = null;
        _isSearching = false;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() {
        _isSearching = true;
        _searchError = null;
      });
      try {
        final fix = ref.read(locationProvider).currentFix;
        final items = await ref
            .read(travelRepositoryProvider)
            .autocompletePlaces(
              query: trimmed,
              latitude: fix?.latitude,
              longitude: fix?.longitude,
            );
        if (!mounted) return;
        setState(() {
          _suggestions = items;
          _isSearching = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _isSearching = false;
          _searchError = 'Destination search unavailable right now.';
        });
      }
    });
  }

  Future<void> _selectSuggestion(AutocompleteSuggestionModel suggestion) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _controller.text = suggestion.mainText;
      _suggestions = const [];
      _isSearching = true;
      _searchError = null;
    });
    try {
      final place = await ref
          .read(travelRepositoryProvider)
          .fetchPlaceDetails(suggestion.placeId, enriched: false);
      if (!mounted) return;
      setState(() => _isSearching = false);
      await ref.read(travelSessionProvider.notifier).previewDestination(place);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _searchError = 'Could not resolve destination coordinates.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(travelSessionProvider);
    final theme = Theme.of(context);

    if (session.mode == SessionMode.activeNavigation &&
        session.activeJourney != null) {
      final journey = session.activeJourney!;
      final route = session.selectedRoute;
      final firstStep = (route != null && route.steps.isNotEmpty)
          ? route.steps.first
          : null;

      return Card(
        elevation: 4,
        color: AppColors.primary,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              const Icon(Icons.navigation_rounded, color: Colors.white),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      firstStep?.instruction ??
                          'Heading to ${journey.activeTarget.name}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      journey.activeTarget.type == 'stop'
                          ? 'Stop: ${journey.activeTarget.name} · Final: ${journey.originalDestination.name}'
                          : 'Destination: ${journey.originalDestination.name}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Voice assistant',
                onPressed: widget.onOpenVoice,
                icon: const Icon(Icons.mic_rounded, color: Colors.white),
              ),
              IconButton(
                tooltip: 'End navigation',
                onPressed: () =>
                    ref.read(travelSessionProvider.notifier).exitToExplore(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Card(
          elevation: 3,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Row(
              children: [
                const Icon(Icons.search_rounded),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    onChanged: _onQueryChanged,
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: 'Where to? Search destination…',
                      border: InputBorder.none,
                    ),
                  ),
                ),
                if (_isSearching)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_controller.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _controller.clear();
                      setState(() {
                        _suggestions = const [];
                        _searchError = null;
                      });
                      if (session.mode == SessionMode.routePreview) {
                        ref
                            .read(travelSessionProvider.notifier)
                            .exitToExplore();
                      }
                    },
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                IconButton(
                  tooltip: 'Voice travel assistant',
                  onPressed: widget.onOpenVoice,
                  icon: Icon(
                    Icons.mic_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_searchError != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Text(
                  _searchError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ),
          ),
        if (_suggestions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Card(
              elevation: 4,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _suggestions.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = _suggestions[index];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.place_outlined, size: 20),
                      title: Text(item.mainText),
                      subtitle: item.secondaryText != null
                          ? Text(
                              item.secondaryText!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      onTap: () => _selectSuggestion(item),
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
