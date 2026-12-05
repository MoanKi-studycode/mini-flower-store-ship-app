import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Firestore & FCM constants', () {
    test('match ARCHITECTURE.md schema and Cloud Functions constants', () {
      expect(FirestoreCollections.familyMembers, 'family_members');
      expect(FirestoreCollections.savedPlaces, 'saved_places');
      expect(FirestoreCollections.orders, 'orders');

      expect(FcmConstants.familyShippersTopic, 'family_shippers');
      expect(FcmConstants.newOrderChannelId, 'new_orders');
      expect(FcmConstants.urgentAlertChannelId, 'urgent_order_alerts');
      expect(kOrderRetentionDays, 15);
    });

    test('computeOrderExpireAt adds exactly 15 days in UTC for both UTC and local dates', () {
      final createdAtUtc = DateTime.utc(2026, 5, 10, 9, 30);
      final expireAt = computeOrderExpireAt(createdAtUtc);

      expect(expireAt.isUtc, isTrue);
      expect(expireAt, DateTime.utc(2026, 5, 25, 9, 30));
      expect(expireAt.difference(createdAtUtc).inDays, 15);
      expect(
        computeOrderExpireAtTimestamp(createdAtUtc).toDate().toUtc(),
        DateTime.utc(2026, 5, 25, 9, 30),
      );

      final createdAtLocal = DateTime(2026, 5, 10, 16, 30);
      final expireAtFromLocal = computeOrderExpireAt(createdAtLocal);
      expect(expireAtFromLocal.isUtc, isTrue);
      expect(expireAtFromLocal.difference(createdAtLocal.toUtc()).inDays, 15);
    });
  });
}
