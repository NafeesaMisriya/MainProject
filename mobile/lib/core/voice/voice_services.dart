import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef SttResultCallback = void Function(String transcript, bool isFinal);
typedef SttErrorCallback = void Function(String message);
typedef TtsStateCallback = void Function(bool speaking);

/// Provider-agnostic speech-to-text & text-to-speech interface (Rule 4).
abstract class VoiceEngineService {
  void setCallbacks({
    SttResultCallback? onSttResult,
    SttErrorCallback? onSttError,
    TtsStateCallback? onTtsStateChanged,
  });

  Future<({bool started, String? error})> startListening();
  Future<void> stopListening();
  Future<bool> speak(String text);
  Future<void> stopSpeaking();
}

/// Zero-cost native Android SpeechRecognizer + TextToSpeech bridge over MethodChannel.
class AndroidVoiceEngineService implements VoiceEngineService {
  AndroidVoiceEngineService() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('routewise/voice');

  SttResultCallback? _onSttResult;
  SttErrorCallback? _onSttError;
  TtsStateCallback? _onTtsStateChanged;

  @override
  void setCallbacks({
    SttResultCallback? onSttResult,
    SttErrorCallback? onSttError,
    TtsStateCallback? onTtsStateChanged,
  }) {
    _onSttResult = onSttResult;
    _onSttError = onSttError;
    _onTtsStateChanged = onTtsStateChanged;
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onSttResult':
        final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
        final transcript = (args['transcript'] as String?) ?? '';
        final isFinal = (args['isFinal'] as bool?) ?? true;
        _onSttResult?.call(transcript, isFinal);
      case 'onSttError':
        final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
        final msg =
            (args['message'] as String?) ?? 'Speech recognition failed.';
        _onSttError?.call(msg);
      case 'onTtsStarted':
        _onTtsStateChanged?.call(true);
      case 'onTtsCompleted':
        _onTtsStateChanged?.call(false);
    }
  }

  @override
  Future<({bool started, String? error})> startListening() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'startListening',
      );
      final started = (res?['started'] as bool?) ?? false;
      final err = res?['error'] as String?;
      return (started: started, error: err);
    } on PlatformException catch (e) {
      return (started: false, error: e.message ?? 'Voice input unavailable.');
    } on MissingPluginException {
      return (
        started: false,
        error: 'Voice recognition is only available on Android devices.',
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
}

final voiceEngineServiceProvider = Provider<VoiceEngineService>((ref) {
  return AndroidVoiceEngineService();
});
