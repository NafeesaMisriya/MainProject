import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// Structured logger that redacts secrets and precise coordinates (>2 decimals).
class AppLogger {
  const AppLogger(this.tag);

  final String tag;

  static final RegExp _tokenPattern = RegExp(
    r'(?:authorization\s*[=:]\s*(?:bearer\s+)?\S+|bearer\s+\S+|(?:api[_-]?key|token)\s*[=:]\s*[^\s,;]+)',
    caseSensitive: false,
  );
  static final RegExp _querySecretPattern = RegExp(
    r'([?&](?:apiKey|api_key|key|token)=)([^&\s]+)',
    caseSensitive: false,
  );
  static final RegExp _coordKvPattern = RegExp(
    r'\b(lat(?:itude)?|lon(?:gitude)?|lng)\s*([=:])\s*(-?\d+\.\d{3,})',
    caseSensitive: false,
  );
  static final RegExp _coordPairPattern = RegExp(
    r'\b(-?\d{1,3}\.\d{4,})\s*,\s*(-?\d{1,3}\.\d{4,})\b',
  );

  static String redact(String message) {
    var clean = message.replaceAll(_tokenPattern, '[REDACTED_SECRET]');
    clean = clean.replaceAllMapped(
      _querySecretPattern,
      (m) => '${m.group(1)}[REDACTED_SECRET]',
    );
    clean = clean.replaceAllMapped(
      _coordKvPattern,
      (m) => '${m.group(1)}${m.group(2)}[REDACTED_COORD]',
    );
    clean = clean.replaceAll(
      _coordPairPattern,
      '[REDACTED_COORD],[REDACTED_COORD]',
    );
    return clean;
  }

  void info(String message) => _emit('INFO', message, 800);

  void warning(String message) => _emit('WARN', message, 900);

  void error(String message, [Object? error]) {
    final suffix = error != null ? ' (${error.runtimeType})' : '';
    _emit('ERROR', '$message$suffix', 1000);
  }

  void _emit(String level, String message, int levelValue) {
    final safeMessage = redact(message);
    if (kDebugMode) {
      developer.log(
        '[$level] $safeMessage',
        name: 'RouteWise.$tag',
        level: levelValue,
      );
    }
  }
}
