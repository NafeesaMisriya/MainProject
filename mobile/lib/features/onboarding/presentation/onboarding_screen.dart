import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';

/// First-launch onboarding explaining foreground location and collecting preferences.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late Set<String> _selectedCategories;
  double _radiusKm = 3.0;
  String? _pricePreference;
  bool _voiceAlertsEnabled = true;
  String _alertFrequency = 'normal';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final defaults = UserPreferences.defaults();
    _selectedCategories = Set<String>.from(defaults.categories);
    _radiusKm = defaults.preferredRadiusMeters / 1000.0;
    _pricePreference = defaults.pricePreference;
    _voiceAlertsEnabled = defaults.voiceAlertsEnabled;
    _alertFrequency = defaults.alertFrequency;
  }

  Future<void> _continue() async {
    setState(() => _saving = true);
    final prefs = UserPreferences(
      categories: _selectedCategories.isEmpty
          ? defaultCategoryIds
          : _selectedCategories.toList(),
      preferredRadiusMeters: (_radiusKm * 1000).round(),
      pricePreference: _pricePreference,
      voiceAlertsEnabled: _voiceAlertsEnabled,
      alertFrequency: _alertFrequency,
    );
    await ref.read(preferencesProvider.notifier).completeOnboarding(prefs);
    if (mounted) {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome to RouteWise')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Discover useful places automatically as you travel.',
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Card(
              color: theme.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Why location is needed',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'RouteWise uses your foreground location while the app is open to center the map and discover nearby places. No background location history is stored.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Safety reminder: Do not interact with the screen while driving.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('What interests you?', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Pick one or more categories. If none are chosen, sensible defaults will be used.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in availablePlaceCategories)
                  FilterChip(
                    key: Key('onboarding_cat_${option.id}'),
                    label: Text(option.label),
                    selected: _selectedCategories.contains(option.id),
                    onSelected: (selected) {
                      setState(() {
                        if (selected) {
                          _selectedCategories.add(option.id);
                        } else {
                          _selectedCategories.remove(option.id);
                        }
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              'Preferred search radius: ${_radiusKm.toStringAsFixed(1)} km',
              style: theme.textTheme.titleMedium,
            ),
            Slider(
              key: const Key('onboarding_radius_slider'),
              value: _radiusKm,
              min: 0.5,
              max: 15.0,
              divisions: 29,
              label: '${_radiusKm.toStringAsFixed(1)} km',
              onChanged: (value) => setState(() => _radiusKm = value),
            ),
            const SizedBox(height: 12),
            Text(
              'Price preference (optional)',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final entry in const <(String?, String)>[
                  (null, 'Any'),
                  ('budget', 'Budget'),
                  ('moderate', 'Moderate'),
                  ('premium', 'Premium'),
                ])
                  ChoiceChip(
                    label: Text(entry.$2),
                    selected: _pricePreference == entry.$1,
                    onSelected: (_) =>
                        setState(() => _pricePreference = entry.$1),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              key: const Key('onboarding_voice_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Voice alerts'),
              subtitle: const Text(
                'Spoken alerts for nearby highlights (can be muted anytime)',
              ),
              value: _voiceAlertsEnabled,
              onChanged: (val) => setState(() => _voiceAlertsEnabled = val),
            ),
            if (_voiceAlertsEnabled) ...[
              const SizedBox(height: 4),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'low', label: Text('Low')),
                  ButtonSegment(value: 'normal', label: Text('Normal')),
                  ButtonSegment(value: 'high', label: Text('High')),
                ],
                selected: <String>{_alertFrequency},
                onSelectionChanged: (values) {
                  setState(() => _alertFrequency = values.first);
                },
              ),
            ],
            const SizedBox(height: 28),
            FilledButton.icon(
              key: const Key('onboarding_continue_button'),
              onPressed: _saving ? null : _continue,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.map_outlined),
              label: Text(_saving ? 'Saving...' : 'Continue to Map'),
            ),
          ],
        ),
      ),
    );
  }
}
