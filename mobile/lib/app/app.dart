import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/app/theme/app_theme.dart';
import 'package:routewise/features/map/presentation/home_map_screen.dart';
import 'package:routewise/features/onboarding/presentation/onboarding_screen.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';

/// Root widget for the RouteWise Android application.
class RouteWiseApp extends ConsumerWidget {
  const RouteWiseApp({super.key, this.mapBuilder});

  final MapCanvasBuilder? mapBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefsState = ref.watch(preferencesProvider);

    Widget home;
    if (!prefsState.isLoaded) {
      home = const Scaffold(body: Center(child: CircularProgressIndicator()));
    } else if (!prefsState.onboardingCompleted) {
      home = const OnboardingScreen();
    } else {
      home = HomeMapScreen(mapBuilder: mapBuilder);
    }

    return MaterialApp(
      title: 'RouteWise',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: home,
    );
  }
}
