import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../map/widgets/map_overlay_builder.dart';
import '../travel_models.dart';

/// Honest, glanceable recommendation card displaying only verified attributes.
class RecommendationCard extends StatelessWidget {
  const RecommendationCard({
    super.key,
    required this.item,
    required this.isSaved,
    required this.isSelected,
    required this.hasActiveRoute,
    required this.onTap,
    required this.onAddStopOrNavigate,
    required this.onToggleSave,
    required this.onDismiss,
  });

  final RecommendationItemModel item;
  final bool isSaved;
  final bool isSelected;
  final bool hasActiveRoute;
  final VoidCallback onTap;
  final VoidCallback onAddStopOrNavigate;
  final VoidCallback onToggleSave;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final place = item.place;

    return Card(
      color: isSelected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
          : theme.colorScheme.surface,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _CategoryBadgeIcon(category: item.canonicalCategory),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          place.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _buildSubtitleLine(item),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isSaved ? 'Remove bookmark' : 'Save place',
                    onPressed: onToggleSave,
                    icon: Icon(
                      isSaved ? Icons.bookmark : Icons.bookmark_outline,
                      color: isSaved ? AppColors.secondary : null,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Not interested',
                    onPressed: onDismiss,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  if (item.gpsDistanceMeters != null)
                    _MetricChip(
                      icon: Icons.near_me_outlined,
                      label: MapOverlayBuilder.formatDistance(
                        item.gpsDistanceMeters!,
                      ),
                    ),
                  if (item.alongRouteMeters != null &&
                      item.alongRouteMeters! >= 0)
                    _MetricChip(
                      icon: Icons.alt_route_rounded,
                      label:
                          '${MapOverlayBuilder.formatDistance(item.alongRouteMeters!)} ahead',
                    ),
                  if (item.detourDurationSeconds != null)
                    _MetricChip(
                      icon: Icons.schedule_rounded,
                      label: _formatDetour(
                        item.detourDurationSeconds!,
                        item.detourDistanceMeters,
                      ),
                      highlighted: true,
                    ),
                  if (place.openNow != null)
                    _MetricChip(
                      icon: Icons.access_time_rounded,
                      label: place.openNow! ? 'Open now' : 'Closed',
                    ),
                  for (final tag in place.dietaryTags.take(2))
                    _MetricChip(icon: Icons.eco_outlined, label: tag),
                ],
              ),
              if (item.explanation.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  item.explanation,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onAddStopOrNavigate,
                      icon: Icon(
                        hasActiveRoute
                            ? Icons.add_location_alt_outlined
                            : Icons.directions_outlined,
                        size: 18,
                      ),
                      label: Text(
                        hasActiveRoute ? 'Add as stop' : 'Route here',
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  OutlinedButton(
                    onPressed: onTap,
                    child: const Text('Details'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _buildSubtitleLine(RecommendationItemModel item) {
    final parts = <String>[
      item.canonicalCategory.replaceAll('_', ' ').toUpperCase(),
    ];
    final rating = item.place.rating;
    final count = item.place.reviewCount;
    if (rating != null && count != null) {
      parts.add('${rating.toStringAsFixed(1)} ★ ($count)');
    } else if (rating != null) {
      parts.add('${rating.toStringAsFixed(1)} ★');
    }
    if (item.place.priceLevel != null && item.place.priceLevel! > 0) {
      parts.add('₹' * item.place.priceLevel!.clamp(1, 4));
    }
    return parts.join(' · ');
  }

  static String _formatDetour(int seconds, int? meters) {
    final mins = (seconds / 60).round().clamp(1, 999);
    if (meters == null) return '+$mins min detour';
    return '+$mins min (+${MapOverlayBuilder.formatDistance(meters.toDouble())})';
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.icon,
    required this.label,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: highlighted
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: highlighted
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: highlighted
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
              fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryBadgeIcon extends StatelessWidget {
  const _CategoryBadgeIcon({required this.category});

  final String category;

  @override
  Widget build(BuildContext context) {
    final icon = switch (category) {
      'food' => Icons.restaurant_rounded,
      'cafes' => Icons.local_cafe_rounded,
      'fuel' => Icons.local_gas_station_rounded,
      'nature' => Icons.landscape_rounded,
      'travel' => Icons.attractions_rounded,
      'shopping' => Icons.shopping_bag_rounded,
      'entertainment' => Icons.movie_rounded,
      'rest_stop' => Icons.hotel_rounded,
      _ => Icons.place_rounded,
    };

    return CircleAvatar(
      radius: 18,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
      child: Icon(icon, size: 18),
    );
  }
}
