import 'package:cloud_firestore/cloud_firestore.dart';

/// Standard Firestore collection names defined in `ARCHITECTURE.md`.
abstract final class FirestoreCollections {
  static const String familyMembers = 'family_members';
  static const String savedPlaces = 'saved_places';
  static const String orders = 'orders';
}

/// Standard FCM constants matching `functions/src/constants.ts`.
abstract final class FcmConstants {
  static const String familyShippersTopic = 'family_shippers';
  static const String newOrderChannelId = 'new_orders';
  static const String urgentAlertChannelId = 'urgent_order_alerts';
}

/// Number of days before orders and order photos are automatically purged.
const int kOrderRetentionDays = 15;

/// Computes `expireAt = createdAt + 15 days` in UTC for Firestore TTL Policy.
DateTime computeOrderExpireAt(DateTime createdAt) =>
    createdAt.toUtc().add(const Duration(days: kOrderRetentionDays));

/// Computes Firestore [Timestamp] for `expireAt = createdAt + 15 days`.
Timestamp computeOrderExpireAtTimestamp(DateTime createdAt) =>
    Timestamp.fromDate(computeOrderExpireAt(createdAt));
