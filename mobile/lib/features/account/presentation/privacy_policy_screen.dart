import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/features/account/providers/account_provider.dart';

/// In-app Privacy Policy & Consent screen (Rule 9).
class PrivacyPolicyScreen extends ConsumerWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final accountState = ref.watch(accountProvider);
    final accountNotifier = ref.read(accountProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy & Consent')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'RouteWise Privacy Policy (Version ${accountState.policyVersion})',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          const Text(
            '1. Location Minimisation: Foreground location is used strictly while RouteWise is open to discover nearby places and compute advisory routes. RouteWise does NOT track background location and does NOT store location history.',
          ),
          const SizedBox(height: 10),
          const Text(
            '2. Accounts & Guest Mode: You may use RouteWise in Guest Mode with local-only preferences and tighter daily quotas, or sign in via Google Sign-In (Firebase Spark) to sync preferences and saved places.',
          ),
          const SizedBox(height: 10),
          const Text(
            '3. Third-Party Open Providers: Map tiles are loaded from OpenFreeMap (OpenStreetMap ODbL). Place search and geocoding use Geoapify, and advisory routes use OpenRouteService. Coordinates are rounded/minimised in backend logs.',
          ),
          const SizedBox(height: 10),
          const Text(
            '4. Your Data Rights: You can export your stored data (JSON) or permanently delete your account and all associated server/local data at any time from Settings.',
          ),
          const SizedBox(height: 20),
          if (accountState.consentAccepted)
            const Chip(
              avatar: Icon(Icons.check_circle_outline, size: 18),
              label: Text('Policy accepted'),
            )
          else
            FilledButton.icon(
              key: const Key('accept_privacy_policy_button'),
              onPressed: accountState.isBusy
                  ? null
                  : () async {
                      final ok = await accountNotifier.acceptPrivacyPolicy();
                      if (ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Privacy policy consent recorded.'),
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.verified_user_outlined),
              label: Text(
                accountState.isBusy ? 'Saving...' : 'Accept Privacy Policy',
              ),
            ),
        ],
      ),
    );
  }
}

