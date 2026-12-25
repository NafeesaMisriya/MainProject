import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/network/client_id_store.dart';
import 'core/permissions/permission_provider.dart';
import 'features/location/location_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  const locationService = GeolocatorLocationService();

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        permissionServiceProvider.overrideWithValue(
          const RouteWisePermissionService(locationService),
        ),
      ],
      child: const RouteWiseApp(),
    ),
  );
}
