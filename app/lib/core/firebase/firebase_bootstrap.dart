import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Default Cloud Firestore offline persistence settings for Android delivery flow.
const Settings firestoreOfflineSettings = Settings(
  persistenceEnabled: true,
  cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
);

/// Result of attempting to bootstrap Firebase and configure Firestore offline cache.
@immutable
class FirebaseBootstrapResult {
  const FirebaseBootstrapResult({
    required this.initialized,
    required this.offlinePersistenceEnabled,
    this.error,
    this.stackTrace,
  });

  /// Sentinel state before [FirebaseBootstrap.initializeSafely] has run.
  const FirebaseBootstrapResult.uninitialized()
    : initialized = false,
      offlinePersistenceEnabled = false,
      error = null,
      stackTrace = null;

  final bool initialized;
  final bool offlinePersistenceEnabled;
  final Object? error;
  final StackTrace? stackTrace;

  bool get isReady => initialized && offlinePersistenceEnabled;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FirebaseBootstrapResult &&
          initialized == other.initialized &&
          offlinePersistenceEnabled == other.offlinePersistenceEnabled &&
          error == other.error;

  @override
  int get hashCode =>
      Object.hash(initialized, offlinePersistenceEnabled, error);

  @override
  String toString() =>
      'FirebaseBootstrapResult(initialized: $initialized, '
      'offlinePersistenceEnabled: $offlinePersistenceEnabled, '
      'hasError: ${error != null})';
}

typedef HasFirebaseAppsFn = bool Function();
typedef InitializeFirebaseAppFn = Future<void> Function(FirebaseOptions? options);
typedef GetFirestoreInstanceFn = FirebaseFirestore Function();

/// Safely initializes Firebase once and enables Firestore offline persistence.
abstract final class FirebaseBootstrap {
  static bool _isDuplicateAppError(Object error) =>
      error is FirebaseException && error.code == 'duplicate-app';

  static bool _hasExpectedOfflineSettings(Settings settings) =>
      settings.persistenceEnabled == true &&
      settings.cacheSizeBytes == Settings.CACHE_SIZE_UNLIMITED;

  /// Initializes Firebase (if not already initialized) and applies
  /// [firestoreOfflineSettings] (`persistenceEnabled: true`,
  /// `cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED`).
  ///
  /// Handles `core/duplicate-app` races (e.g. Android native auto-init or
  /// concurrent FCM background wakeup) and hot-restart idempotency cleanly.
  static Future<FirebaseBootstrapResult> initializeSafely({
    FirebaseOptions? options,
    @visibleForTesting HasFirebaseAppsFn? hasExistingApps,
    @visibleForTesting InitializeFirebaseAppFn? initializeApp,
    @visibleForTesting GetFirestoreInstanceFn? getFirestore,
  }) async {
    final checkApps = hasExistingApps ?? () => Firebase.apps.isNotEmpty;
    final initApp =
        initializeApp ??
        (FirebaseOptions? opts) => Firebase.initializeApp(options: opts);
    final resolveFirestore = getFirestore ?? () => FirebaseFirestore.instance;

    try {
      if (!checkApps()) {
        await initApp(options);
      }
    } catch (error, stackTrace) {
      if (!_isDuplicateAppError(error)) {
        debugPrint('FirebaseBootstrap: Firebase.initializeApp failed: $error');
        return FirebaseBootstrapResult(
          initialized: false,
          offlinePersistenceEnabled: false,
          error: error,
          stackTrace: stackTrace,
        );
      }
      debugPrint(
        'FirebaseBootstrap: Reusing existing native default Firebase app.',
      );
    }

    try {
      final firestore = resolveFirestore();
      if (!_hasExpectedOfflineSettings(firestore.settings)) {
        firestore.settings = firestoreOfflineSettings;
      }
      return const FirebaseBootstrapResult(
        initialized: true,
        offlinePersistenceEnabled: true,
      );
    } catch (error, stackTrace) {
      debugPrint(
        'FirebaseBootstrap: Failed to apply Firestore offline settings: $error',
      );
      return FirebaseBootstrapResult(
        initialized: true,
        offlinePersistenceEnabled: false,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
