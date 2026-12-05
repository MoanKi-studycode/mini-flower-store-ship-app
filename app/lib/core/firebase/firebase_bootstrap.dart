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
  /// Initializes Firebase (if not already initialized) and applies
  /// [firestoreOfflineSettings] (`persistenceEnabled: true`,
  /// `cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED`).
  ///
  /// Never throws on startup so the UI can show a clear recovery message if
  /// `google-services.json` is missing or Firestore settings are locked.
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
      debugPrint('FirebaseBootstrap: Firebase.initializeApp failed: $error');
      return FirebaseBootstrapResult(
        initialized: false,
        offlinePersistenceEnabled: false,
        error: error,
        stackTrace: stackTrace,
      );
    }

    try {
      final firestore = resolveFirestore();
      firestore.settings = firestoreOfflineSettings;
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
