import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/repositories/health_repository.dart';

/// Supported zero-cost OpenFreeMap vector tile styles.
enum MapLayerStyle {
  liberty('Liberty', 'https://tiles.openfreemap.org/styles/liberty'),
  bright('Bright', 'https://tiles.openfreemap.org/styles/bright'),
  positron('Light', 'https://tiles.openfreemap.org/styles/positron');

  const MapLayerStyle(this.label, this.styleUrl);
  final String label;
  final String styleUrl;
}

/// Map initialization lifecycle state for the Phase 1 MapLibre foundation.
enum MapLoadState { initializing, ready, failed }

@immutable
class MapFoundationState {
  const MapFoundationState({
    this.mapLoadState = MapLoadState.initializing,
    this.mapErrorMessage,
    this.backendHealth = const AsyncValue.loading(),
    this.layerStyle = MapLayerStyle.liberty,
  });

  final MapLoadState mapLoadState;
  final String? mapErrorMessage;
  final AsyncValue<HealthStatus> backendHealth;
  final MapLayerStyle layerStyle;

  MapFoundationState copyWith({
    MapLoadState? mapLoadState,
    String? mapErrorMessage,
    bool clearMapError = false,
    AsyncValue<HealthStatus>? backendHealth,
    MapLayerStyle? layerStyle,
  }) {
    return MapFoundationState(
      mapLoadState: mapLoadState ?? this.mapLoadState,
      mapErrorMessage: clearMapError
          ? null
          : (mapErrorMessage ?? this.mapErrorMessage),
      backendHealth: backendHealth ?? this.backendHealth,
      layerStyle: layerStyle ?? this.layerStyle,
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

  void selectLayerStyle(MapLayerStyle style) {
    if (state.layerStyle == style) return;
    state = state.copyWith(layerStyle: style);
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
