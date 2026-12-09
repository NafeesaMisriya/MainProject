import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/features/account/presentation/privacy_policy_screen.dart';
import 'package:routewise/features/account/providers/account_provider.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';

/// Settings screen to edit preferences, check location guidance, and clear local data.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late Set<String> _categories;
  late double _radiusKm;
  String? _pricePreference;
  late Set<String> _dietary;
  late Set<String> _accessibility;
  late bool _voiceAlertsEnabled;
  late String _alertFrequency;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _syncFromPreferences(ref.read(preferencesProvider).preferences);
  }

  void _syncFromPreferences(UserPreferences prefs) {
    _categories = Set<String>.from(prefs.categories);
    _radiusKm = (prefs.preferredRadiusMeters / 1000.0).clamp(0.5, 20.0);
    _pricePreference = prefs.pricePreference;
    _dietary = Set<String>.from(prefs.dietaryPreferences);
    _accessibility = Set<String>.from(prefs.accessibilityNeeds);
    _voiceAlertsEnabled = prefs.voiceAlertsEnabled;
    _alertFrequency = prefs.alertFrequency;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final updated = UserPreferences(
      categories: _categories.isEmpty
          ? defaultCategoryIds
          : _categories.toList(),
      preferredRadiusMeters: (_radiusKm * 1000).round(),
      pricePreference: _pricePreference,
      dietaryPreferences: _dietary.toList(),
      accessibilityNeeds: _accessibility.toList(),
      voiceAlertsEnabled: _voiceAlertsEnabled,
      alertFrequency: _alertFrequency,
    );
    final synced = await ref
        .read(preferencesProvider.notifier)
        .updatePreferences(updated);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          synced
              ? 'Preferences saved and synced.'
              : 'Preferences saved locally.',
        ),
      ),
    );
  }

  Future<void> _confirmClearLocalData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear all local data?'),
        content: const Text(
          'This resets your saved preferences and returns to onboarding on next screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref.read(preferencesProvider.notifier).clearLocalData();
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _exportMyData() async {
    final jsonText = await ref.read(accountProvider.notifier).exportMyData();
    if (!mounted || jsonText == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('data_export_dialog'),
        title: const Text('Your RouteWise Data Export'),
        content: SingleChildScrollView(child: SelectableText(jsonText)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteAccountAndData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('delete_account_dialog'),
        title: const Text('Delete my account and data?'),
        content: const Text(
          'This permanently deletes your account, preferences, saved places, consent records, and journeys from RouteWise and this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_delete_account_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final ok = await ref
          .read(accountProvider.notifier)
          .deleteMyAccountAndData();
      if (ok && mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locState = ref.watch(locationProvider);
    final locNotifier = ref.read(locationProvider.notifier);
    final accountState = ref.watch(accountProvider);
    final accountNotifier = ref.read(accountProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          TextButton(
            key: const Key('settings_save_button'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving...' : 'Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Categories', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in availablePlaceCategories)
                FilterChip(
                  key: Key('settings_cat_${option.id}'),
                  label: Text(option.label),
                  selected: _categories.contains(option.id),
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _categories.add(option.id);
                      } else {
                        _categories.remove(option.id);
                      }
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Search radius: ${_radiusKm.toStringAsFixed(1)} km',
            style: theme.textTheme.titleMedium,
          ),
          Slider(
            value: _radiusKm,
            min: 0.5,
            max: 20.0,
            divisions: 39,
            label: '${_radiusKm.toStringAsFixed(1)} km',
            onChanged: (value) => setState(() => _radiusKm = value),
          ),
          const SizedBox(height: 12),
          Text('Price preference', style: theme.textTheme.titleMedium),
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
          const SizedBox(height: 12),
          Text('Dietary preferences', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final opt in availableDietaryOptions)
                FilterChip(
                  label: Text(opt),
                  selected: _dietary.contains(opt),
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _dietary.add(opt);
                      } else {
                        _dietary.remove(opt);
                      }
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Accessibility needs', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final opt in availableAccessibilityOptions)
                FilterChip(
                  label: Text(opt.replaceAll('_', ' ')),
                  selected: _accessibility.contains(opt),
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _accessibility.add(opt);
                      } else {
                        _accessibility.remove(opt);
                      }
                    });
                  },
                ),
            ],
          ),
          const Divider(height: 32),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Voice alerts'),
            subtitle: const Text('Controls spoken recommendation alerts'),
            value: _voiceAlertsEnabled,
            onChanged: (val) => setState(() => _voiceAlertsEnabled = val),
          ),
          if (_voiceAlertsEnabled) ...[
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'low', label: Text('Low')),
                ButtonSegment(value: 'normal', label: Text('Normal')),
                ButtonSegment(value: 'high', label: Text('High')),
              ],
              selected: <String>{_alertFrequency},
              onSelectionChanged: (v) =>
                  setState(() => _alertFrequency = v.first),
            ),
          ],
          const Divider(height: 32),
          Text('Location Permission', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text('Current status: ${locState.statusLabel}'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: locNotifier.openAppSettings,
                child: const Text('App Settings'),
              ),
              OutlinedButton(
                onPressed: locNotifier.openLocationSettings,
                child: const Text('Location Settings'),
              ),
            ],
          ),
          const Divider(height: 32),
          Text('Account & Sync', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            accountState.session.isAuthenticated
                ? 'Signed in as ${accountState.session.displayName ?? 'User'} (account sync enabled)'
                : 'Guest mode (local-only preferences, tighter daily quotas)',
            key: const Key('settings_account_status_text'),
          ),
          if (accountState.errorMessage != null) ...[
            const SizedBox(height: 4),
            Text(
              accountState.errorMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (accountState.session.isAuthenticated)
                OutlinedButton.icon(
                  key: const Key('settings_sign_out_button'),
                  onPressed: accountState.isBusy
                      ? null
                      : accountNotifier.signOut,
                  icon: const Icon(Icons.logout, size: 18),
                  label: const Text('Sign out'),
                )
              else
                FilledButton.tonalIcon(
                  key: const Key('settings_google_signin_button'),
                  onPressed: accountState.isBusy
                      ? null
                      : accountNotifier.signInWithGoogle,
                  icon: const Icon(Icons.login, size: 18),
                  label: const Text('Sign in with Google'),
                ),
            ],
          ),
          const Divider(height: 32),
          Text('Privacy & Data Rights', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'Foreground location is used only while RouteWise is open. No background location history is recorded. Do not use the screen while driving.',
          ),
          const SizedBox(height: 6),
          const Text(AppConfig.mapAttributionShort),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('settings_privacy_policy_button'),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrivacyPolicyScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.privacy_tip_outlined, size: 18),
                label: const Text('Privacy Policy & Consent'),
              ),
              OutlinedButton.icon(
                key: const Key('settings_export_data_button'),
                onPressed: accountState.isBusy ? null : _exportMyData,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Export my data'),
              ),
              OutlinedButton.icon(
                key: const Key('settings_delete_account_button'),
                onPressed: accountState.isBusy
                    ? null
                    : _confirmDeleteAccountAndData,
                icon: Icon(
                  Icons.delete_forever_outlined,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                label: Text(
                  'Delete my account and data',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () async {
                  await ref.read(exploreProvider.notifier).clearDismissed();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Dismissed places cleared.')),
                  );
                },
                child: const Text('Clear Dismissed'),
              ),
              OutlinedButton(
                onPressed: () async {
                  await ref
                      .read(preferencesProvider.notifier)
                      .resetToDefaults();
                  if (!mounted) return;
                  setState(() {
                    _syncFromPreferences(
                      ref.read(preferencesProvider).preferences,
                    );
                  });
                },
                child: const Text('Reset to Defaults'),
              ),
              TextButton(
                key: const Key('settings_clear_data_button'),
                onPressed: _confirmClearLocalData,
                child: Text(
                  'Clear Local Data',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
