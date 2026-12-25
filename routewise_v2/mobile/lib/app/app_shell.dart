import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/auth/auth_provider.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../core/network/api_error.dart';
import '../core/permissions/permission_provider.dart';
import '../core/permissions/permission_service.dart';
import '../core/theme/app_colors.dart';
import '../core/widgets/state_views.dart';
import '../features/map/models/map_models.dart';
import '../features/map/widgets/routewise_google_map.dart';

/// Top-level foundation shell for RouteWise v2.
///
/// Hosts the primary navigation tabs while later phases plug in Google Maps
/// (Phase 3), Interests (Phase 6), Recommendations (Phase 8), and Voice (Phase 9).
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, this.initialTabIndex = 0});

  final int initialTabIndex;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  late int _selectedIndex;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTabIndex.clamp(0, 2);
    Future<void>.microtask(() {
      ref.read(authProvider.notifier).ensureInitialized();
      ref.read(permissionProvider.notifier).refreshAll();
    });
  }

  @override
  Widget build(BuildContext context) {
    final destinations = const [
      NavigationDestination(
        icon: Icon(Icons.explore_outlined),
        selectedIcon: Icon(Icons.explore),
        label: 'Explore',
      ),
      NavigationDestination(
        icon: Icon(Icons.interests_outlined),
        selectedIcon: Icon(Icons.interests),
        label: 'Interests',
      ),
      NavigationDestination(
        icon: Icon(Icons.settings_outlined),
        selectedIcon: Icon(Icons.settings),
        label: 'Settings',
      ),
    ];

    final titles = const ['RouteWise', 'My Interests', 'Settings & Privacy'];

    return Scaffold(
      appBar: AppBar(title: Text(titles[_selectedIndex])),
      body: SafeArea(
        child: IndexedStack(
          index: _selectedIndex,
          children: const [
            _ExploreFoundationTab(),
            _InterestsFoundationTab(),
            SettingsFoundationTab(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() {
            _selectedIndex = index;
          });
        },
        destinations: destinations,
      ),
    );
  }
}

class _ExploreFoundationTab extends ConsumerStatefulWidget {
  const _ExploreFoundationTab();

  @override
  ConsumerState<_ExploreFoundationTab> createState() =>
      _ExploreFoundationTabState();
}

class _ExploreFoundationTabState extends ConsumerState<_ExploreFoundationTab> {
  String? _selectedPlaceId;

  @override
  Widget build(BuildContext context) {
    final healthAsync = ref.watch(backendHealthProvider);
    final locationStatus = ref
        .watch(permissionProvider)
        .statusFor(AppPermission.locationForeground);

    final mapState = MapViewState(
      showMyLocationBlueDot: locationStatus.isGranted,
      selectedPlaceId: _selectedPlaceId,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: RouteWiseGoogleMap(
            state: mapState,
            onPlaceSelected: (placeId) {
              setState(() {
                _selectedPlaceId = placeId;
              });
            },
          ),
        ),
        Positioned(
          top: AppSpacing.sm,
          left: AppSpacing.md,
          right: AppSpacing.md,
          child: _BackendStatusCard(
            healthAsync: healthAsync,
            onRefresh: () => ref.invalidate(backendHealthProvider),
          ),
        ),
      ],
    );
  }
}

class _InterestsFoundationTab extends StatelessWidget {
  const _InterestsFoundationTab();

  @override
  Widget build(BuildContext context) {
    return const AppEmptyView(
      icon: Icons.tune_rounded,
      title: 'Personal Interests Coming in Phase 6',
      message:
          'You will be able to select travel categories, review inferred '
          'interests with confidence scores, and toggle personalisation here.',
    );
  }
}

/// Settings and foundation diagnostics view showing backend status, session
/// identity mode, environment info, and runtime permission controls.
class SettingsFoundationTab extends ConsumerWidget {
  const SettingsFoundationTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final auth = ref.watch(authProvider);
    final permissions = ref.watch(permissionProvider);
    final healthAsync = ref.watch(backendHealthProvider);
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        _BackendStatusCard(
          healthAsync: healthAsync,
          onRefresh: () => ref.invalidate(backendHealthProvider),
        ),
        const SizedBox(height: AppSpacing.md),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Session & Environment',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                _KeyValueRow(label: 'Identity', value: auth.identityLabel),
                _KeyValueRow(
                  label: 'Environment',
                  value: config.environment.name,
                ),
                _KeyValueRow(label: 'API Base URL', value: config.apiBaseUrl),
                if (auth.isAuthenticated) ...[
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton(
                    onPressed: () => ref.read(authProvider.notifier).signOut(),
                    child: const Text('Sign out to Guest mode'),
                  ),
                ],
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
                  'Device Permissions',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Denying any permission never blocks core app startup.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                for (final permission in AppPermission.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(permission.title),
                    subtitle: Text(
                      '${permissions.statusFor(permission).label} · '
                      '${permission.rationale}',
                    ),
                    trailing: TextButton(
                      onPressed: permissions.isBusy
                          ? null
                          : () => ref
                                .read(permissionProvider.notifier)
                                .requestPermission(permission),
                      child: Text(
                        permissions.statusFor(permission).isGranted
                            ? 'Allowed'
                            : 'Check',
                      ),
                    ),
                  ),
                if (permissions.lastErrorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      permissions.lastErrorMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BackendStatusCard extends StatelessWidget {
  const _BackendStatusCard({
    required this.healthAsync,
    required this.onRefresh,
  });

  final AsyncValue<HealthStatus> healthAsync;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: healthAsync.when(
          loading: () => const Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              SizedBox(width: AppSpacing.md),
              Expanded(child: Text('Checking backend connection…')),
            ],
          ),
          data: (health) => Row(
            children: [
              Icon(
                health.isHealthy
                    ? Icons.check_circle_outline_rounded
                    : Icons.warning_amber_rounded,
                color: health.isHealthy ? AppColors.success : AppColors.warning,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      health.isHealthy
                          ? 'Backend connected (v${health.version})'
                          : 'Backend degraded (${health.database})',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${health.environment} · ${health.databaseEngine}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh health',
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          error: (error, _) {
            final message = error is ApiError
                ? error.userMessage
                : 'Could not reach the RouteWise backend.';
            return Row(
              children: [
                Icon(Icons.cloud_off_rounded, color: theme.colorScheme.error),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Backend unavailable',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(onPressed: onRefresh, child: const Text('Retry')),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
