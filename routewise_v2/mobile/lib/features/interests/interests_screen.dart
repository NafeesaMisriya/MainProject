import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';
import '../travel/travel_models.dart';
import '../travel/travel_providers.dart';

/// Full "My Interests & Preferences" screen for onboarding and ongoing editing.
class InterestsScreen extends ConsumerWidget {
  const InterestsScreen({super.key});

  static const List<(String, String, IconData)> _categories = [
    ('food', 'Restaurants', Icons.restaurant_rounded),
    ('cafes', 'Cafes', Icons.local_cafe_rounded),
    ('travel', 'Tourist Attractions', Icons.attractions_rounded),
    ('nature', 'Nature & Viewpoints', Icons.landscape_rounded),
    ('fuel', 'Fuel Stations', Icons.local_gas_station_rounded),
    ('shopping', 'Shopping', Icons.shopping_bag_rounded),
    ('entertainment', 'Entertainment', Icons.movie_rounded),
    ('rest_stop', 'Rest Stops', Icons.hotel_rounded),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefsAsync = ref.watch(preferencesProvider);
    final interestsAsync = ref.watch(interestsProvider);
    final theme = Theme.of(context);

    return prefsAsync.when(
      loading: () => const AppLoadingView(message: 'Loading preferences…'),
      error: (err, _) => AppErrorView(
        title: 'Preferences unavailable',
        message: 'Could not load your saved preferences.',
        onRetry: () => ref.invalidate(preferencesProvider),
      ),
      data: (prefs) => ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Travel Interests',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'RouteWise automatically recommends places matching your selected categories.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final (key, label, icon) in _categories)
                        FilterChip(
                          avatar: Icon(icon, size: 16),
                          label: Text(label),
                          selected: prefs.preferredCategories.contains(key),
                          onSelected: (selected) async {
                            final updated = List<String>.from(
                              prefs.preferredCategories,
                            );
                            if (selected && !updated.contains(key)) {
                              updated.add(key);
                            } else if (!selected) {
                              updated.remove(key);
                            }
                            await ref
                                .read(preferencesProvider.notifier)
                                .save(
                                  prefs.copyWith(
                                    preferredCategories: updated,
                                    onboardingCompleted: true,
                                  ),
                                );
                            ref.invalidate(interestsProvider);
                            await ref
                                .read(travelSessionProvider.notifier)
                                .refreshRecommendations();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Radius, Detour & Dietary Constraints',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Explore radius: ${(prefs.preferredRadiusMeters / 1000).toStringAsFixed(1)} km',
                  ),
                  Slider(
                    value: prefs.preferredRadiusMeters.toDouble().clamp(
                      1000,
                      10000,
                    ),
                    min: 1000,
                    max: 10000,
                    divisions: 9,
                    onChanged: (val) => ref
                        .read(preferencesProvider.notifier)
                        .save(
                          prefs.copyWith(preferredRadiusMeters: val.round()),
                        ),
                  ),
                  Text('Max route detour: ${prefs.maxDetourMinutes} min'),
                  Slider(
                    value: prefs.maxDetourMinutes.toDouble().clamp(5, 30),
                    min: 5,
                    max: 30,
                    divisions: 5,
                    onChanged: (val) => ref
                        .read(preferencesProvider.notifier)
                        .save(prefs.copyWith(maxDetourMinutes: val.round())),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Strict vegetarian filter'),
                    subtitle: const Text(
                      'Hard-filters verified non-vegetarian venues.',
                    ),
                    value:
                        prefs.strictDietary &&
                        prefs.dietaryRestrictions.contains('vegetarian'),
                    onChanged: (enabled) => ref
                        .read(preferencesProvider.notifier)
                        .save(
                          prefs.copyWith(
                            strictDietary: enabled,
                            dietaryRestrictions: enabled
                                ? const ['vegetarian']
                                : const [],
                          ),
                        ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Adaptive personalisation'),
                    subtitle: const Text(
                      'When off, ranking uses pure travel suitability (S = B).',
                    ),
                    value: prefs.personalisationEnabled,
                    onChanged: (enabled) async {
                      await ref
                          .read(preferencesProvider.notifier)
                          .save(
                            prefs.copyWith(personalisationEnabled: enabled),
                          );
                      ref.invalidate(interestsProvider);
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Proactive voice announcements'),
                    subtitle: const Text(
                      'Announce high-confidence recommendations automatically.',
                    ),
                    value: prefs.proactiveVoiceEnabled,
                    onChanged: (enabled) => ref
                        .read(preferencesProvider.notifier)
                        .save(prefs.copyWith(proactiveVoiceEnabled: enabled)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          interestsAsync.when(
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
            data: (profile) => _InferredInterestsCard(profile: profile),
          ),
        ],
      ),
    );
  }
}

class _InferredInterestsCard extends ConsumerWidget {
  const _InferredInterestsCard({required this.profile});

  final InterestProfileModel profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Active Interest Profile (${profile.status})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => ref
                      .read(interestsProvider.notifier)
                      .deleteData(scope: 'derived'),
                  child: const Text('Reset learned'),
                ),
              ],
            ),
            if (profile.nodes.isEmpty)
              Text(
                'No interest signals recorded yet. Select categories above or save places as you travel.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final node in profile.nodes)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    node.subcategory != null && node.subcategory!.isNotEmpty
                        ? '${node.category} / ${node.subcategory}'
                        : node.category,
                  ),
                  subtitle: Text(
                    'Score ${(node.score * 100).round()}% · Confidence ${(node.confidence * 100).round()}% · ${node.sources.join(', ')}',
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
