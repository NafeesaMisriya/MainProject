import 'package:material_ui/material_ui.dart';

import '../core/widgets/state_views.dart';
import 'app_shell.dart';

/// Named routes for RouteWise v2 navigation.
abstract final class RouteNames {
  static const String home = '/';
  static const String interests = '/interests';
  static const String settings = '/settings';
}

/// Central route table with safe unknown-route fallback handling.
abstract final class RouteWiseRouter {
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    switch (settings.name) {
      case null:
      case '':
      case RouteNames.home:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AppShell(initialTabIndex: 0),
        );
      case RouteNames.interests:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AppShell(initialTabIndex: 1),
        );
      case RouteNames.settings:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AppShell(initialTabIndex: 2),
        );
      default:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('RouteWise')),
            body: AppErrorView(
              title: 'Page not found',
              message:
                  'The requested screen "${settings.name}" does not exist.',
              retryLabel: 'Go home',
              onRetry: () {
                Navigator.of(context)
                    .pushNamedAndRemoveUntil(RouteNames.home, (route) => false);
              },
            ),
          ),
        );
    }
  }
}
