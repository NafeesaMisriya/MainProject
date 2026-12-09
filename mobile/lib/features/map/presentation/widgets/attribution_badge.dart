import 'package:material_ui/material_ui.dart';

import 'package:routewise/core/config/app_config.dart';

/// Mandatory visible map attribution overlay (ODbL / OpenFreeMap / OpenMapTiles).
class AttributionBadge extends StatelessWidget {
  const AttributionBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.90),
      elevation: 2,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        key: const Key('map_attribution_badge'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => _showAttributionDialog(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.info_outline,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  AppConfig.mapAttributionShort,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAttributionDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Map & Data Attribution'),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Map Rendering: MapLibre GL Native (BSD-2-Clause)'),
              SizedBox(height: 8),
              Text('Vector Tiles: © OpenFreeMap · © OpenMapTiles'),
              SizedBox(height: 8),
              Text(
                'Map Data: © OpenStreetMap contributors, available under the Open Database License (ODbL).',
              ),
              SizedBox(height: 8),
              Text(
                'Places & Geocoding: Powered by Geoapify | Data © OpenStreetMap contributors.',
              ),
              SizedBox(height: 8),
              Text(
                'Routing (advisory): © openrouteservice by HeiGIT | Data © OpenStreetMap contributors (CC-BY-SA 4.0).',
              ),
              SizedBox(height: 8),
              SelectableText(AppConfig.osmCopyrightUrl),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
