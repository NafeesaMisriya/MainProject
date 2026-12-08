import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/repositories/health_repository.dart';

/// Map initialization lifecycle state for the Phase 1 MapLibre foundation.
enum MapLoadState { initializing, ready, failed }

@immutable
class MapFoundationState {
  const MapFoundationState({
    this.mapLoadState = MapLoadState.initializing,
    this.mapErrorMessage,
    this.backendHealth = const AsyncValue.loading(),
  });

  final MapLoadState mapLoadState;
  final String? mapErrorMessage;
  final AsyncValue<HealthStatus> backendHealth;

  MapFoundationState copyWith({
    MapLoadState? mapLoadState,
    String? mapErrorMessage,
    bool clearMapError = false,
    AsyncValue<HealthStatus>? backendHealth,
  }) {
    return MapFoundationState(
      mapLoadState: mapLoadState ?? this.mapLoadState,
      mapErrorMessage: clearMapError
          ? null
          : (mapErrorMessage ?? this.mapErrorMessage),
      backendHealth: backendHealth ?? this.backendHealth,
    );
  }
}

class MapFoundationNotifier extends StateNotifier<MapFoundationState> {
  MapFoundationNotifier(this._healthRepository)
    : super(const MapFoundationState()) {
    checkBackendHealth();
  }

  final HealthRepository _healthRepository;
  static const _logger = AppLogger('MapFoundation');

  Future<void> checkBackendHealth() async {
    state = state.copyWith(backendHealth: const AsyncValue.loading());
    try {
      final status = await _healthRepository.fetchHealth();
      _logger.info(
        'Backend health=${status.status} db=${status.database} env=${status.environment}',
      );
      if (mounted) {
        state = state.copyWith(backendHealth: AsyncValue.data(status));
      }
    } on AppException catch (error, stackTrace) {
      _logger.warning('Backend health check failed: ${error.code}');
      if (mounted) {
        state = state.copyWith(
          backendHealth: AsyncValue.error(error, stackTrace),
        );
      }
    } catch (error, stackTrace) {
      _logger.error('Unexpected error checking backend health', error);
      if (mounted) {
        state = state.copyWith(
          backendHealth: AsyncValue.error(
            const NetworkException(
              userMessage: 'Unable to check backend status.',
            ),
            stackTrace,
          ),
        );
      }
    }
  }

  void onMapStyleLoaded() {
    _logger.info('MapLibre style loaded successfully.');
    state = state.copyWith(
      mapLoadState: MapLoadState.ready,
      clearMapError: true,
    );
  }

  void onMapLoadError(String message) {
    _logger.warning('MapLibre initialization warning: $message');
    state = state.copyWith(
      mapLoadState: MapLoadState.failed,
      mapErrorMessage: message,
    );
  }
}

final mapFoundationProvider =
    StateNotifierProvider<MapFoundationNotifier, MapFoundationState>((ref) {
      return MapFoundationNotifier(ref.watch(healthRepositoryProvider));
    });
