import 'package:flutter/foundation.dart';

import 'package:routewise/data/models/route_models.dart';

@immutable
class JourneyDestination {
  const JourneyDestination({
    required this.placeId,
    required this.name,
    required this.location,
  });

  factory JourneyDestination.fromJson(Map<String, dynamic> json) {
    return JourneyDestination(
      placeId: (json['place_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      location: RoutePoint.fromJson(
        json['location'] as Map<String, dynamic>? ?? const {},
      ),
    );
  }

  final String placeId;
  final String name;
  final RoutePoint location;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'place_id': placeId,
    'name': name,
    'location': location.toJson(),
  };
}

@immutable
class JourneyStop {
  const JourneyStop({
    required this.stopId,
    required this.placeId,
    required this.name,
    required this.location,
    required this.sequence,
    required this.status,
  });

  factory JourneyStop.fromJson(Map<String, dynamic> json) {
    return JourneyStop(
      stopId: (json['stop_id'] as String?) ?? '',
      placeId: (json['place_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      location: RoutePoint.fromJson(
        json['location'] as Map<String, dynamic>? ?? const {},
      ),
      sequence: (json['sequence'] as num?)?.toInt() ?? 1,
      status: (json['status'] as String?) ?? 'pending',
    );
  }

  final String stopId;
  final String placeId;
  final String name;
  final RoutePoint location;
  final int sequence;
  final String status; // pending | active | completed | skipped

  bool get isPendingOrActive => status == 'pending' || status == 'active';
}

@immutable
class JourneyState {
  const JourneyState({
    required this.journeyId,
    required this.mode,
    required this.originalDestination,
    this.activeTarget,
    this.stops = const [],
    this.completedStopIds = const [],
    this.skippedStopIds = const [],
    this.status = 'active',
  });

  factory JourneyState.fromJson(Map<String, dynamic> json) {
    final rawStops = json['stops'];
    final stops = rawStops is List
        ? rawStops
              .whereType<Map<String, dynamic>>()
              .map(JourneyStop.fromJson)
              .toList()
        : <JourneyStop>[];
    final rawCompleted = json['completed_stop_ids'];
    final completed = rawCompleted is List
        ? rawCompleted.whereType<String>().toList()
        : <String>[];
    final rawSkipped = json['skipped_stop_ids'];
    final skipped = rawSkipped is List
        ? rawSkipped.whereType<String>().toList()
        : <String>[];
    final rawTarget = json['active_target'];
    return JourneyState(
      journeyId: (json['journey_id'] as String?) ?? '',
      mode: (json['mode'] as String?) ?? 'destination',
      originalDestination: JourneyDestination.fromJson(
        json['original_destination'] as Map<String, dynamic>? ?? const {},
      ),
      activeTarget: rawTarget is Map<String, dynamic>
          ? JourneyDestination.fromJson(rawTarget)
          : null,
      stops: stops,
      completedStopIds: completed,
      skippedStopIds: skipped,
      status: (json['status'] as String?) ?? 'active',
    );
  }

  final String journeyId;
  final String mode;
  final JourneyDestination originalDestination;
  final JourneyDestination? activeTarget;
  final List<JourneyStop> stops;
  final List<String> completedStopIds;
  final List<String> skippedStopIds;
  final String status;

  bool get isActive => status == 'active';

  List<JourneyStop> get remainingStops =>
      stops.where((s) => s.isPendingOrActive).toList();

  bool get hasIntermediateTarget =>
      activeTarget != null &&
      activeTarget!.placeId != originalDestination.placeId;
}

@immutable
class JourneyResponse {
  const JourneyResponse({
    required this.journey,
    this.route,
    this.limitedMode = false,
    this.limitedReason,
  });

  factory JourneyResponse.fromJson(Map<String, dynamic> json) {
    final rawRoute = json['route'];
    return JourneyResponse(
      journey: JourneyState.fromJson(
        json['journey'] as Map<String, dynamic>? ?? const {},
      ),
      route: rawRoute is Map<String, dynamic>
          ? RoutePlan.fromJson(rawRoute)
          : null,
      limitedMode: (json['limited_mode'] as bool?) ?? false,
      limitedReason: json['limited_reason'] as String?,
    );
  }

  final JourneyState journey;
  final RoutePlan? route;
  final bool limitedMode;
  final String? limitedReason;
}
