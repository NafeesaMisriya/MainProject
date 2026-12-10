import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';

IconData _drivingCategoryIcon(String category) {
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

/// Compact map-edge recommendation indicators (max 3) displayed during active Driving Mode
/// so the map stays dominant while surfacing relevant upcoming stops.
class DrivingRecommendationStrip extends StatelessWidget {
  const DrivingRecommendationStrip({
    super.key,
    required this.items,
    required this.onSelectPlace,
  });

  final List<RecommendationItem> items;
  final void Function(RecommendationItem item) onSelectPlace;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final topItems = items.take(3).toList(growable: false);

    return SizedBox(
      key: const Key('driving_recommendation_strip'),
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: topItems.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final item = topItems[index];
          final distMeters = item.place.distanceMeters;
          final distLabel = distMeters != null
              ? formatDistanceMeters(distMeters)
              : null;
          return Material(
            key: Key('driving_rec_pill_${item.place.placeId}'),
            color: theme.colorScheme.surface.withValues(alpha: 0.92),
            elevation: 3,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => onSelectPlace(item),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _drivingCategoryIcon(item.place.category),
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 130),
                      child: Text(
                        item.place.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (distLabel != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        distLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

