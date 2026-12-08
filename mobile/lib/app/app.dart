import 'package:material_ui/material_ui.dart';

import 'package:routewise/app/theme/app_theme.dart';
import 'package:routewise/features/map/presentation/home_map_screen.dart';

/// Root widget for the RouteWise Android application.
class RouteWiseApp extends StatelessWidget {
  const RouteWiseApp({super.key, this.mapBuilder});

  final MapCanvasBuilder? mapBuilder;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RouteWise',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: HomeMapScreen(mapBuilder: mapBuilder),
    );
  }
}
