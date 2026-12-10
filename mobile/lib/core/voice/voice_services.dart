import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef SttResultCallback = void Function(
  String transcript,
  bool isFinal, {
  double? confidence,
});
typedef SttErrorCallback = void Function(String message, {bool isTimeout});
typedef SttStoppedCallback = void Function();
typedef SttLifecycleCallback = void Function();
typedef TtsStateCallback = void Function(bool speaking);

typedef StartListeningResult = ({
  bool started,
  String? error,
  bool permanentlyDenied,
});

/// Parses a native STT confidence value safely, returning null when missing or out of [0, 1].
double? parseValidConfidence(Object? raw) {
  if (raw is! num) return null;
  final value = raw.toDouble();
  if (!value.isFinite || value < 0.0 || value > 1.0) return null;
  return value;
}

/// Provider-agnostic speech-to-text & text-to-speech interface (Rule 4).
abstract class VoiceEngineService {
  void setCallbacks({
    SttResultCallback? onSttResult,
    SttErrorCallback? onSttError,
    SttStoppedCallback? onSttStopped,
    SttLifecycleCallback? onSttReady,
    SttLifecycleCallback? onSttSpeechDetected,
    SttLifecycleCallback? onSttProcessing,
    TtsStateCallback? onTtsStateChanged,
  });

  Future<StartListeningResult> startListening();
  Future<void> stopListening();
  Future<bool> speak(String text);
  Future<void> stopSpeaking();
  Future<bool> openAppSettings();
}

/// Zero-cost native Android SpeechRecognizer + TextToSpeech bridge over MethodChannel.
class AndroidVoiceEngineService implements VoiceEngineService {
  AndroidVoiceEngineService() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('routewise/voice');

  SttResultCallback? _onSttResult;
  SttErrorCallback? _onSttError;
  SttStoppedCallback? _onSttStopped;
  SttLifecycleCallback? _onSttReady;
  SttLifecycleCallback? _onSttSpeechDetected;
  SttLifecycleCallback? _onSttProcessing;
  TtsStateCallback? _onTtsStateChanged;

  @override
  void setCallbacks({
    SttResultCallback? onSttResult,
    SttErrorCallback? onSttError,
    SttStoppedCallback? onSttStopped,
    SttLifecycleCallback? onSttReady,
    SttLifecycleCallback? onSttSpeechDetected,
    SttLifecycleCallback? onSttProcessing,
    TtsStateCallback? onTtsStateChanged,
  }) {
    _onSttResult = onSttResult;
    _onSttError = onSttError;
    _onSttStopped = onSttStopped;
    _onSttReady = onSttReady;
    _onSttSpeechDetected = onSttSpeechDetected;
    _onSttProcessing = onSttProcessing;
    _onTtsStateChanged = onTtsStateChanged;
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onSttReady':
        _onSttReady?.call();
      case 'onSttSpeechDetected':
        _onSttSpeechDetected?.call();
      case 'onSttProcessing':
        _onSttProcessing?.call();
      case 'onSttResult':
        final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
        final transcript = (args['transcript'] as String?) ?? '';
        final isFinal = (args['isFinal'] as bool?) ?? true;
        final confidence = parseValidConfidence(args['confidence']);
        _onSttResult?.call(transcript, isFinal, confidence: confidence);
      case 'onSttError':
        final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
        final msg =
            (args['message'] as String?) ?? 'Speech recognition failed.';
        final isTimeout = (args['isTimeout'] as bool?) ?? false;
        _onSttError?.call(msg, isTimeout: isTimeout);
      case 'onSttStopped':
        _onSttStopped?.call();
      case 'onTtsStarted':
        _onTtsStateChanged?.call(true);
      case 'onTtsCompleted':
        _onTtsStateChanged?.call(false);
    }
  }

  @override
  Future<StartListeningResult> startListening() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'startListening',
      );
      final started = (res?['started'] as bool?) ?? false;
      final err = res?['error'] as String?;
      final permanentlyDenied = (res?['permanentlyDenied'] as bool?) ?? false;
      return (
        started: started,
        error: err,
        permanentlyDenied: permanentlyDenied,
      );
    } on PlatformException catch (e) {
      return (
        started: false,
        error: e.message ?? 'Voice input unavailable.',
        permanentlyDenied: false,
      );
    } on MissingPluginException {
      return (
        started: false,
        error: 'Voice recognition is only available on Android devices.',
        permanentlyDenied: false,
      );
    }
  }

  @override
  Future<void> stopListening() async {
    try {
      await _channel.invokeMethod<void>('stopListening');
    } catch (_) {
      // Ignore stop errors when channel unavailable.
    }
  }

  @override
  Future<bool> speak(String text) async {
    try {
      final ok = await _channel.invokeMethod<bool>('speak', {'text': text});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _channel.invokeMethod<void>('stopSpeaking');
    } catch (_) {
      // Ignore stop errors when channel unavailable.
    }
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      final ok = await _channel.invokeMethod<bool>('openAppSettings');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}

final voiceEngineServiceProvider = Provider<VoiceEngineService>((ref) {
  return AndroidVoiceEngineService();
});
