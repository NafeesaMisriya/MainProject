import 'package:flutter/foundation.dart';

/// Configurable place category option (never hardcoded in presentation widgets).
@immutable
class PlaceCategoryOption {
  const PlaceCategoryOption({required this.id, required this.label});

  final String id;
  final String label;
}

const List<PlaceCategoryOption> availablePlaceCategories = [
  PlaceCategoryOption(id: 'cafe', label: 'Cafes'),
  PlaceCategoryOption(id: 'restaurant', label: 'Restaurants'),
  PlaceCategoryOption(id: 'special_food', label: 'Local / Special Food'),
  PlaceCategoryOption(id: 'tourist_attraction', label: 'Attractions'),
  PlaceCategoryOption(id: 'scenic', label: 'Scenic Spots'),
  PlaceCategoryOption(id: 'fuel', label: 'Fuel Stations'),
  PlaceCategoryOption(id: 'ev_charging', label: 'EV Charging'),
  PlaceCategoryOption(id: 'shopping', label: 'Shopping'),
  PlaceCategoryOption(id: 'rest_area', label: 'Rest Areas'),
  PlaceCategoryOption(id: 'hotel', label: 'Hotels'),
  PlaceCategoryOption(id: 'hospital', label: 'Hospitals'),
  PlaceCategoryOption(id: 'pharmacy', label: 'Pharmacies'),
  PlaceCategoryOption(id: 'parking', label: 'Parking'),
  PlaceCategoryOption(id: 'other', label: 'Other POIs'),
];

const List<String> defaultCategoryIds = [
  'cafe',
  'restaurant',
  'tourist_attraction',
  'fuel',
  'pharmacy',
];

const List<String> availableDietaryOptions = [
  'vegetarian',
  'vegan',
  'halal',
  'jain',
];

const List<String> availableAccessibilityOptions = [
  'wheelchair',
  'step_free_entry',
  'accessible_parking',
];

/// Typed user preferences persisted locally and synced to the backend.
@immutable
class UserPreferences {
  const UserPreferences({
    required this.categories,
    required this.preferredRadiusMeters,
    this.pricePreference,
    this.dietaryPreferences = const [],
    this.accessibilityNeeds = const [],
    this.voiceAlertsEnabled = true,
    this.alertFrequency = 'normal',
  });

  factory UserPreferences.defaults() {
    return const UserPreferences(
      categories: defaultCategoryIds,
      preferredRadiusMeters: 3000,
      pricePreference: null,
      dietaryPreferences: [],
      accessibilityNeeds: [],
      voiceAlertsEnabled: true,
      alertFrequency: 'normal',
    );
  }

  factory UserPreferences.fromJson(Map<String, dynamic> json) {
    final rawCats = json['categories'];
    final cats = rawCats is List
        ? rawCats.whereType<String>().where((c) => c.trim().isNotEmpty).toList()
        : <String>[];

    final rawRadius = json['preferred_radius_meters'];
    final radius = rawRadius is int ? rawRadius.clamp(500, 20000) : 3000;

    final rawPrice = json['price_preference'];
    final price =
        rawPrice is String &&
            const {'budget', 'moderate', 'premium'}.contains(rawPrice)
        ? rawPrice
        : null;

    final rawDietary = json['dietary_preferences'];
    final dietary = rawDietary is List
        ? rawDietary.whereType<String>().toList()
        : <String>[];

    final rawAccess = json['accessibility_needs'];
    final access = rawAccess is List
        ? rawAccess.whereType<String>().toList()
        : <String>[];

    final voiceAlerts = json['voice_alerts_enabled'] is bool
        ? json['voice_alerts_enabled'] as bool
        : true;

    final rawFreq = json['alert_frequency'];
    final freq =
        rawFreq is String && const {'low', 'normal', 'high'}.contains(rawFreq)
        ? rawFreq
        : 'normal';

    return UserPreferences(
      categories: cats.isEmpty ? defaultCategoryIds : cats,
      preferredRadiusMeters: radius,
      pricePreference: price,
      dietaryPreferences: dietary,
      accessibilityNeeds: access,
      voiceAlertsEnabled: voiceAlerts,
      alertFrequency: freq,
    );
  }

  final List<String> categories;
  final int preferredRadiusMeters;
  final String? pricePreference;
  final List<String> dietaryPreferences;
  final List<String> accessibilityNeeds;
  final bool voiceAlertsEnabled;
  final String alertFrequency;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'categories': categories.isEmpty ? defaultCategoryIds : categories,
      'preferred_radius_meters': preferredRadiusMeters,
      'price_preference': pricePreference,
      'dietary_preferences': dietaryPreferences,
      'accessibility_needs': accessibilityNeeds,
      'voice_alerts_enabled': voiceAlertsEnabled,
      'alert_frequency': alertFrequency,
    };
  }

  UserPreferences copyWith({
    List<String>? categories,
    int? preferredRadiusMeters,
    String? pricePreference,
    bool clearPricePreference = false,
    List<String>? dietaryPreferences,
    List<String>? accessibilityNeeds,
    bool? voiceAlertsEnabled,
    String? alertFrequency,
  }) {
    return UserPreferences(
      categories: categories ?? this.categories,
      preferredRadiusMeters:
          preferredRadiusMeters ?? this.preferredRadiusMeters,
      pricePreference: clearPricePreference
          ? null
          : (pricePreference ?? this.pricePreference),
      dietaryPreferences: dietaryPreferences ?? this.dietaryPreferences,
      accessibilityNeeds: accessibilityNeeds ?? this.accessibilityNeeds,
      voiceAlertsEnabled: voiceAlertsEnabled ?? this.voiceAlertsEnabled,
      alertFrequency: alertFrequency ?? this.alertFrequency,
    );
  }
}
