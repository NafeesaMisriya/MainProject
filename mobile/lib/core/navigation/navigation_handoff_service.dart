import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Optional user-triggered hand-off of the active leg to Google Maps (Rule 11).
/// RouteWise retains all journey state and never modifies or controls Google Maps.
abstract class NavigationHandoffService {
  Future<bool> openLegInGoogleMaps({
    required double latitude,
    required double longitude,
    required String label,
  });
}

class AndroidNavigationHandoffService implements NavigationHandoffService {
  static const MethodChannel _channel = MethodChannel(
    'routewise/navigation_handoff',
  );

  @override
  Future<bool> openLegInGoogleMaps({
    required double latitude,
    required double longitude,
    required String label,
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>('openGoogleMapsLeg', {
        'latitude': latitude,
        'longitude': longitude,
        'label': label,
      });
      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

final navigationHandoffServiceProvider = Provider<NavigationHandoffService>((
  ref,
) {
  return AndroidNavigationHandoffService();
});
