import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/map/providers/map_foundation_provider.dart';

/// Developer-only debug and request-budget inspection sheet.
class DebugPanelSheet extends ConsumerWidget {
  const DebugPanelSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final explore = ref.watch(exploreProvider);
    final location = ref.watch(locationProvider);
    final health = ref.watch(mapFoundationProvider).backendHealth;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'RouteWise Debug & Budget Panel',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Text('Backend URL: ${config.apiBaseUrl}'),
            Text('Debug quota override header: ${config.debugQuotaOverride}'),
            Text('Location status: ${location.statusLabel}'),
            Text(
              'Explore provider: ${explore.providerUsed.isEmpty ? 'none yet' : explore.providerUsed}',
            ),
            Text('Explore fetches this session: ${explore.fetchCount}'),
            Text('Visible recommendations: ${explore.visibleItems.length}'),
            Text(
              'Saved: ${explore.savedPlaceIds.length} · Dismissed: ${explore.dismissedPlaceIds.length}',
            ),
            if (explore.limitedMode)
              Text('Limited reason: ${explore.limitedReason}'),
            const SizedBox(height: 8),
            health.when(
              loading: () => const Text('Backend health: loading...'),
              error: (_, _) => const Text('Backend health: unreachable'),
              data: (h) => Text(
                'Backend v${h.version} (${h.environment}) · db=${h.database}',
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
