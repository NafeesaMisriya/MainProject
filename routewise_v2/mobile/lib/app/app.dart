import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config/app_config.dart';
import '../core/theme/app_theme.dart';
import 'router.dart';

/// Root Flutter widget for RouteWise v2.
class RouteWiseApp extends ConsumerWidget {
  const RouteWiseApp({super.key, this.initialRoute = RouteNames.home});

  final String initialRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Eagerly validate environment configuration at startup so a misconfigured
    // release build fails immediately instead of silently calling localhost.
    ref.watch(appConfigProvider);

    return MaterialApp(
      title: 'RouteWise',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      initialRoute: initialRoute,
      onGenerateRoute: RouteWiseRouter.onGenerateRoute,
    );
  }
}
