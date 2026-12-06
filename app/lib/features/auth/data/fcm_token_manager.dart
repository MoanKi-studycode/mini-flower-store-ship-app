import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flutter/foundation.dart';

/// Persists a refreshed FCM token onto `family_members/{uid}` using the exact
/// allowed fields (`fcmToken`, `updatedAt`) defined in `firestore.rules`.
typedef SaveFcmTokenCallback =
    Future<void> Function({
      required String uid,
      required String? fcmToken,
      required DateTime updatedAt,
    });

/// Synchronizes the device's FCM token to `family_members/{uid}`, listens to
/// [FirebaseMessaging.onTokenRefresh], and manages subscription to the
/// `family_shippers` topic.
class FcmTokenManager {
  FcmTokenManager({
    FirebaseMessaging? messaging,
    FirebaseFirestore? firestore,
    SaveFcmTokenCallback? saveToken,
    DateTime Function()? clock,
    this.topicName = FcmConstants.familyShippersTopic,
  }) : _messaging = messaging,
       _firestore = firestore,
       _customSaveToken = saveToken,
       _clock = clock ?? DateTime.now;

  final FirebaseMessaging? _messaging;
  final FirebaseFirestore? _firestore;
  final SaveFcmTokenCallback? _customSaveToken;
  final DateTime Function() _clock;
  final String topicName;

  StreamSubscription<String>? _tokenRefreshSubscription;
  String? _activeUid;
  String? _lastSyncedUid;
  String? _lastSyncedToken;
  bool _disposed = false;

  bool get isListening => _tokenRefreshSubscription != null;

  String? get activeUid => _activeUid;

  FirebaseMessaging get _resolvedMessaging =>
      _messaging ?? FirebaseMessaging.instance;

  /// Requests notification permission (best-effort), saves the current FCM
  /// token to `family_members/{uid}`, subscribes to `family_shippers`, and
  /// attaches an `onTokenRefresh` listener.
  Future<String?> registerForMember(String uid) async {
    final trimmedUid = uid.trim();
    if (_disposed || trimmedUid.isEmpty) {
      return null;
    }

    _activeUid = trimmedUid;
    final messaging = _resolvedMessaging;

    try {
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (error) {
      debugPrint('FcmTokenManager: requestPermission skipped: $error');
    }

    String? currentToken;
    try {
      // Cloud Functions v2 sends via standard FCM registration tokens (`token`).
      // ignore: deprecated_member_use
      currentToken = await messaging.getToken();
      if (_disposed || _activeUid != trimmedUid) {
        return null;
      }
      if (currentToken != null && currentToken.trim().isNotEmpty) {
        await _persistTokenIfChanged(trimmedUid, currentToken.trim());
      }
    } catch (error) {
      debugPrint('FcmTokenManager: getToken/persist failed: $error');
    }

    if (_disposed || _activeUid != trimmedUid) {
      return null;
    }

    try {
      await messaging.subscribeToTopic(topicName);
    } catch (error) {
      debugPrint('FcmTokenManager: subscribeToTopic($topicName) failed: $error');
    }

    if (_disposed || _activeUid != trimmedUid) {
      return null;
    }

    await _attachTokenRefreshListener(trimmedUid);
    return currentToken;
  }

  /// Stops token refresh listening, unsubscribes from `family_shippers`, and
  /// clears `fcmToken` on `family_members/{uid}` (all best-effort for offline
  /// resilience during sign-out).
  Future<void> clearOnSignOut(String? uid) async {
    final targetUid = (uid ?? _activeUid)?.trim();
    _activeUid = null;
    _lastSyncedUid = null;
    _lastSyncedToken = null;
    await stopListening();

    final messaging = _resolvedMessaging;
    try {
      await messaging.unsubscribeFromTopic(topicName);
    } catch (error) {
      debugPrint(
        'FcmTokenManager: unsubscribeFromTopic($topicName) failed: $error',
      );
    }

    if (targetUid != null && targetUid.isNotEmpty) {
      try {
        await _persistToken(targetUid, null);
      } catch (error) {
        debugPrint('FcmTokenManager: clear fcmToken failed: $error');
      }
    }
  }

  /// Stops listening to [FirebaseMessaging.onTokenRefresh].
  Future<void> stopListening() async {
    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = null;
  }

  /// Releases subscriptions cleanly when the Riverpod provider disposes.
  Future<void> dispose() async {
    _disposed = true;
    _activeUid = null;
    await stopListening();
  }

  Future<void> _attachTokenRefreshListener(String uid) async {
    await stopListening();
    if (_disposed) {
      return;
    }

    // Listen to FCM token rotation so `family_members/{uid}.fcmToken` stays fresh.
    // ignore: deprecated_member_use
    _tokenRefreshSubscription = _resolvedMessaging.onTokenRefresh.listen(
      (newToken) {
        if (_disposed || _activeUid != uid) {
          return;
        }
        final trimmedToken = newToken.trim();
        if (trimmedToken.isEmpty) {
          return;
        }
        unawaited(
          _persistTokenIfChanged(uid, trimmedToken).catchError((Object error) {
            debugPrint('FcmTokenManager: onTokenRefresh persist failed: $error');
          }),
        );
      },
      onError: (Object error) {
        debugPrint('FcmTokenManager: onTokenRefresh stream error: $error');
      },
    );
  }

  Future<void> _persistTokenIfChanged(String uid, String fcmToken) async {
    if (_lastSyncedUid == uid && _lastSyncedToken == fcmToken) {
      return;
    }
    await _persistToken(uid, fcmToken);
    _lastSyncedUid = uid;
    _lastSyncedToken = fcmToken;
  }

  Future<void> _persistToken(String uid, String? fcmToken) async {
    final now = _clock().toUtc();
    final customSave = _customSaveToken;
    if (customSave != null) {
      await customSave(uid: uid, fcmToken: fcmToken, updatedAt: now);
      return;
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    await firestore
        .collection(FirestoreCollections.familyMembers)
        .doc(uid)
        .update(
          FamilyMember.toFcmTokenUpdatePayload(
            fcmToken: fcmToken,
            updatedAt: now,
          ),
        );
  }
}
