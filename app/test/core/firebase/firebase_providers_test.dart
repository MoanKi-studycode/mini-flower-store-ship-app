import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flower_ship_app/core/firebase/firebase.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockFirebaseAuth extends Mock implements FirebaseAuth {}

class _MockFirebaseFirestore extends Mock implements FirebaseFirestore {}

class _MockFirebaseStorage extends Mock implements FirebaseStorage {}

class _MockFirebaseMessaging extends Mock implements FirebaseMessaging {}

void main() {
  group('Firebase Riverpod providers', () {
    test('firebaseBootstrapResultProvider defaults to uninitialized and can be overridden', () {
      final defaultContainer = ProviderContainer();
      addTearDown(defaultContainer.dispose);
      expect(
        defaultContainer.read(firebaseBootstrapResultProvider).initialized,
        isFalse,
      );

      const readyResult = FirebaseBootstrapResult(
        initialized: true,
        offlinePersistenceEnabled: true,
      );
      final readyContainer = ProviderContainer(
        overrides: [
          firebaseBootstrapResultProvider.overrideWithValue(readyResult),
        ],
      );
      addTearDown(readyContainer.dispose);
      expect(
        readyContainer.read(firebaseBootstrapResultProvider).isReady,
        isTrue,
      );
    });

    test('all 4 Firebase SDK providers can be overridden with mocktail mocks', () {
      final mockAuth = _MockFirebaseAuth();
      final mockFirestore = _MockFirebaseFirestore();
      final mockStorage = _MockFirebaseStorage();
      final mockMessaging = _MockFirebaseMessaging();

      final container = ProviderContainer(
        overrides: [
          firebaseAuthProvider.overrideWithValue(mockAuth),
          firebaseFirestoreProvider.overrideWithValue(mockFirestore),
          firebaseStorageProvider.overrideWithValue(mockStorage),
          firebaseMessagingProvider.overrideWithValue(mockMessaging),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(firebaseAuthProvider), same(mockAuth));
      expect(container.read(firebaseFirestoreProvider), same(mockFirestore));
      expect(container.read(firebaseStorageProvider), same(mockStorage));
      expect(container.read(firebaseMessagingProvider), same(mockMessaging));
    });
  });
}
