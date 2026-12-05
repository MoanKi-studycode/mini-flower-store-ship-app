import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/firebase/firebase_bootstrap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockFirebaseFirestore extends Mock implements FirebaseFirestore {}

void main() {
  setUpAll(() {
    registerFallbackValue(const Settings());
  });

  group('FirebaseBootstrap', () {
    test('firestoreOfflineSettings enables persistence with unlimited cache', () {
      expect(firestoreOfflineSettings.persistenceEnabled, isTrue);
      expect(
        firestoreOfflineSettings.cacheSizeBytes,
        Settings.CACHE_SIZE_UNLIMITED,
      );
    });

    test('initializes Firebase when no apps exist and configures offline persistence', () async {
      var initCallCount = 0;
      final mockFirestore = _MockFirebaseFirestore();
      when(() => mockFirestore.settings).thenReturn(const Settings());
      Settings? appliedSettings;
      when(() => mockFirestore.settings = any()).thenAnswer((invocation) {
        final settings = invocation.positionalArguments.first as Settings;
        appliedSettings = settings;
        return settings;
      });

      final result = await FirebaseBootstrap.initializeSafely(
        hasExistingApps: () => false,
        initializeApp: (_) async {
          initCallCount += 1;
        },
        getFirestore: () => mockFirestore,
      );

      expect(initCallCount, 1);
      expect(result.initialized, isTrue);
      expect(result.offlinePersistenceEnabled, isTrue);
      expect(result.isReady, isTrue);
      expect(result.error, isNull);
      expect(appliedSettings?.persistenceEnabled, isTrue);
      expect(appliedSettings?.cacheSizeBytes, Settings.CACHE_SIZE_UNLIMITED);
    });

    test('skips duplicate Firebase.initializeApp when an app already exists', () async {
      var initCallCount = 0;
      final mockFirestore = _MockFirebaseFirestore();
      when(() => mockFirestore.settings).thenReturn(const Settings());
      when(() => mockFirestore.settings = any()).thenAnswer(
        (invocation) => invocation.positionalArguments.first as Settings,
      );

      final result = await FirebaseBootstrap.initializeSafely(
        hasExistingApps: () => true,
        initializeApp: (_) async {
          initCallCount += 1;
        },
        getFirestore: () => mockFirestore,
      );

      expect(initCallCount, 0);
      expect(result.isReady, isTrue);
      verify(() => mockFirestore.settings = firestoreOfflineSettings).called(1);
    });

    test('treats core/duplicate-app race during initializeApp as already initialized', () async {
      final mockFirestore = _MockFirebaseFirestore();
      when(() => mockFirestore.settings).thenReturn(const Settings());
      when(() => mockFirestore.settings = any()).thenAnswer(
        (invocation) => invocation.positionalArguments.first as Settings,
      );

      final result = await FirebaseBootstrap.initializeSafely(
        hasExistingApps: () => false,
        initializeApp: (_) async => throw FirebaseException(
          plugin: 'core',
          code: 'duplicate-app',
          message: 'A Firebase App named "[DEFAULT]" already exists',
        ),
        getFirestore: () => mockFirestore,
      );

      expect(result.isReady, isTrue);
      expect(result.error, isNull);
      verify(() => mockFirestore.settings = firestoreOfflineSettings).called(1);
    });

    test('avoids mutating firestore.settings on hot restart when offline persistence is already active', () async {
      final mockFirestore = _MockFirebaseFirestore();
      when(() => mockFirestore.settings).thenReturn(firestoreOfflineSettings);

      final result = await FirebaseBootstrap.initializeSafely(
        hasExistingApps: () => true,
        initializeApp: (_) async {},
        getFirestore: () => mockFirestore,
      );

      expect(result.isReady, isTrue);
      verifyNever(() => mockFirestore.settings = any());
    });

    test('returns safe failure result without throwing when Firebase.initializeApp fails', () async {
      final mockFirestore = _MockFirebaseFirestore();
      final simulatedError = StateError('Missing google-services.json');

      final result = await FirebaseBootstrap.initializeSafely(
        hasExistingApps: () => false,
        initializeApp: (_) async => throw simulatedError,
        getFirestore: () => mockFirestore,
      );

      expect(result.initialized, isFalse);
      expect(result.offlinePersistenceEnabled, isFalse);
      expect(result.isReady, isFalse);
      expect(result.error, same(simulatedError));
      expect(result.stackTrace, isNotNull);
      verifyNever(() => mockFirestore.settings = any());
    });

    test('returns partial success when Firestore settings throw after init', () async {
      final mockFirestore = _MockFirebaseFirestore();
      final settingsError = StateError('Firestore already started');
      when(() => mockFirestore.settings).thenReturn(const Settings());
      when(() => mockFirestore.settings = any()).thenThrow(settingsError);

      final result = await FirebaseBootstrap.initializeSafely(
        hasExistingApps: () => false,
        initializeApp: (_) async {},
        getFirestore: () => mockFirestore,
      );

      expect(result.initialized, isTrue);
      expect(result.offlinePersistenceEnabled, isFalse);
      expect(result.isReady, isFalse);
      expect(result.error, same(settingsError));
    });

    test('supports value equality and readable toString on FirebaseBootstrapResult', () {
      const a = FirebaseBootstrapResult.uninitialized();
      const b = FirebaseBootstrapResult(
        initialized: false,
        offlinePersistenceEnabled: false,
      );
      const ready = FirebaseBootstrapResult(
        initialized: true,
        offlinePersistenceEnabled: true,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(ready)));
      expect(
        a.toString(),
        'FirebaseBootstrapResult(initialized: false, '
        'offlinePersistenceEnabled: false, hasError: false)',
      );
    });
  });
}
