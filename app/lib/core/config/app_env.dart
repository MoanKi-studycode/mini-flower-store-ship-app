import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Thrown when a required compile-time `--dart-define` environment variable
/// was not provided during `flutter run` or `flutter build`.
class MissingEnvVarException implements Exception {
  const MissingEnvVarException(this.variableName);

  final String variableName;

  @override
  String toString() =>
      'MissingEnvVarException: Missing required --dart-define=$variableName.';
}

/// Compile-time environment configuration loaded via `--dart-define`.
///
/// Secrets such as `GOONG_API_KEY` must never be hardcoded or committed to Git.
/// Build the Android APK with:
/// `flutter build apk --release --dart-define=GOONG_API_KEY=<key>`
@immutable
class AppEnv {
  const AppEnv._({required String goongApiKey}) : _rawGoongApiKey = goongApiKey;

  /// Creates an [AppEnv] instance with injected values for unit tests.
  @visibleForTesting
  const AppEnv.forTesting({required String goongApiKey})
    : _rawGoongApiKey = goongApiKey;

  /// Environment variable name expected in `--dart-define`.
  static const String goongApiKeyEnvName = 'GOONG_API_KEY';

  static const String _compiledGoongApiKey = String.fromEnvironment(
    goongApiKeyEnvName,
  );

  /// Default application environment populated from compile-time `--dart-define`.
  static const AppEnv current = AppEnv._(goongApiKey: _compiledGoongApiKey);

  final String _rawGoongApiKey;

  /// Trimmed Goong Map API key, or empty string if not provided at build time.
  String get goongApiKey => _rawGoongApiKey.trim();

  /// Whether a non-empty Goong Map API key is available.
  bool get hasGoongApiKey => goongApiKey.isNotEmpty;

  /// Returns the configured Goong Map API key or throws [MissingEnvVarException].
  String requireGoongApiKey() {
    final key = goongApiKey;
    if (key.isEmpty) {
      throw const MissingEnvVarException(goongApiKeyEnvName);
    }
    return key;
  }

  /// Never expose raw secrets in logs or diagnostics.
  @override
  String toString() => 'AppEnv(hasGoongApiKey: $hasGoongApiKey)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppEnv && goongApiKey == other.goongApiKey;

  @override
  int get hashCode => goongApiKey.hashCode;
}

/// Riverpod provider exposing [AppEnv] so services and tests can override it.
final appEnvProvider = Provider<AppEnv>((ref) => AppEnv.current);
