import 'package:material_ui/material_ui.dart';

/// Brand and semantic color tokens for RouteWise v2.
///
/// Uses an original Deep Slate Teal + Warm Amber palette with high contrast for
/// outdoor and in-vehicle glanceability.
abstract final class AppColors {
  static const Color primary = Color(0xFF0F5C5C);
  static const Color primaryContainer = Color(0xFFD2EFEF);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onPrimaryContainer = Color(0xFF062E2E);

  static const Color secondary = Color(0xFFD97706);
  static const Color secondaryContainer = Color(0xFFFFE7C2);
  static const Color onSecondary = Color(0xFFFFFFFF);
  static const Color onSecondaryContainer = Color(0xFF3E1F00);

  static const Color lightBackground = Color(0xFFF6F8F9);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightOutline = Color(0xFFD5DFE2);

  static const Color darkBackground = Color(0xFF0D1517);
  static const Color darkSurface = Color(0xFF152226);
  static const Color darkOutline = Color(0xFF2B3D42);

  static const Color success = Color(0xFF15803D);
  static const Color warning = Color(0xFFB45309);
  static const Color danger = Color(0xFFB91C1C);
  static const Color info = Color(0xFF0369A1);
}

/// Consistent layout spacing scale (logical pixels).
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
}

/// Consistent corner radii tokens.
abstract final class AppRadii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double pill = 999;
}
