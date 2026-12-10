import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/recommendation.dart';

/// Modal bottom sheet displaying honest place details, "Why this?" breakdown,
/// and Save (collections) / Dismiss actions.
class PlaceDetailsSheet extends StatelessWidget {
  const PlaceDetailsSheet({
    super.key,
    required this.item,
    required this.isSaved,
    this.hasActiveJourney = false,
    this.isRoutePreview = false,
    this.onAddStopOrNavigate,
    this.onUseAsNewDestination,
    required this.onSave,
    required this.onDismiss,
  });

  final RecommendationItem item;
  final bool isSaved;
  final bool hasActiveJourney;
  final bool isRoutePreview;
  final VoidCallback? onAddStopOrNavigate;
  final VoidCallback? onUseAsNewDestination;
  final void Function(String collection) onSave;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final place = item.place;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(place.name, style: theme.textTheme.titleLarge),
                  ),
                  Chip(
                    label: Text(place.category.replaceAll('_', ' ')),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                place.formattedDistance,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (item.detourPreviewLabel != null) ...[
                const SizedBox(height: 4),
                Text(
                  item.detourPreviewLabel!,
                  key: const Key('details_detour_label'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (place.address != null && place.address!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(place.address!, style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    avatar: const Icon(Icons.star_outline, size: 16),
                    label: Text(place.ratingLabel),
                    visualDensity: VisualDensity.compact,
                  ),
                  Chip(
                    avatar: const Icon(Icons.schedule, size: 16),
                    label: Text(place.hoursLabel),
                    visualDensity: VisualDensity.compact,
                  ),
                  if (place.phone != null)
                    Chip(
                      avatar: const Icon(Icons.phone_outlined, size: 16),
                      label: Text(place.phone!),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Why this place?', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              for (final reason in item.reasons)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: Text(reason)),
                    ],
                  ),
                ),
              if (item.scoreBreakdown.isNotEmpty) ...[
                const SizedBox(height: 8),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Score breakdown (${(item.score * 100).round()}%)',
                    style: theme.textTheme.labelLarge,
                  ),
                  children: [
                    for (final c in item.scoreBreakdown)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 120,
                              child: Text(
                                c.factor.replaceAll('_', ' '),
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            Expanded(
                              child: LinearProgressIndicator(value: c.value),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${(c.value * 100).round()}%',
                              style: theme.textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onAddStopOrNavigate != null)
                    FilledButton.icon(
                      key: const Key('details_add_stop_or_navigate_button'),
                      onPressed: () {
                        onAddStopOrNavigate!();
                        Navigator.of(context).pop();
                      },
                      icon: Icon(
                        hasActiveJourney || isRoutePreview
                            ? Icons.add_location_alt_outlined
                            : Icons.directions,
                      ),
                      label: Text(
                        hasActiveJourney
                            ? 'Add as stop'
                            : (isRoutePreview
                                  ? 'Add as intermediate stop'
                                  : 'Preview route'),
                      ),
                    ),
                  if (isRoutePreview &&
                      !hasActiveJourney &&
                      onUseAsNewDestination != null)
                    FilledButton.tonalIcon(
                      key: const Key('details_use_as_destination_button'),
                      onPressed: () {
                        onUseAsNewDestination!();
                        Navigator.of(context).pop();
                      },
                      icon: const Icon(Icons.flag_outlined, size: 18),
                      label: const Text('Use as new destination'),
                    ),
                  FilledButton.tonalIcon(
                    key: const Key('details_save_button'),
                    onPressed: () {
                      onSave('saved');
                      Navigator.of(context).pop();
                    },
                    icon: Icon(
                      isSaved ? Icons.bookmark : Icons.bookmark_border,
                    ),
                    label: Text(isSaved ? 'Saved' : 'Save'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      onSave('want_to_try');
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.flag_outlined),
                    label: const Text('Want to try'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      onSave('visited');
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.check),
                    label: const Text('Visited'),
                  ),
                  TextButton.icon(
                    key: const Key('details_dismiss_button'),
                    onPressed: () {
                      onDismiss();
                      Navigator.of(context).pop();
                    },
                    icon: Icon(
                      Icons.visibility_off_outlined,
                      color: theme.colorScheme.error,
                    ),
                    label: Text(
                      'Dismiss',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
              ),
              if (place.attribution.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Data: ${place.attribution}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
