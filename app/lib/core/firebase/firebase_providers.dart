import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flower_ship_app/core/firebase/firebase_bootstrap.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Holds the startup [FirebaseBootstrapResult] overridden in `main()`.
final firebaseBootstrapResultProvider = Provider<FirebaseBootstrapResult>(
  (ref) => const FirebaseBootstrapResult.uninitialized(),
);

/// Riverpod provider for [FirebaseAuth]. Override in tests with a mock.
final firebaseAuthProvider = Provider<FirebaseAuth>(
  (ref) => FirebaseAuth.instance,
);

/// Riverpod provider for [FirebaseFirestore]. Override in tests with a mock.
final firebaseFirestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instance,
);

/// Riverpod provider for [FirebaseStorage]. Override in tests with a mock.
final firebaseStorageProvider = Provider<FirebaseStorage>(
  (ref) => FirebaseStorage.instance,
);

/// Riverpod provider for [FirebaseMessaging]. Override in tests with a mock.
final firebaseMessagingProvider = Provider<FirebaseMessaging>(
  (ref) => FirebaseMessaging.instance,
);
