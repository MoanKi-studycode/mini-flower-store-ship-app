import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flower_ship_app/core/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// ignore: subtype_of_sealed_class
class _MockDocumentSnapshot extends Mock
    implements DocumentSnapshot<Map<String, dynamic>> {}

void main() {
  group('Order', () {
    final createdAtUtc = DateTime.utc(2026, 5, 10, 2, 30);
    final scheduledAtUtc = DateTime.utc(2026, 5, 10, 2, 45);

    test('createNew sets PENDING status and expireAt = createdAt + 15 days across rollovers', () {
      final order = Order.createNew(
        id: 'order-uuid',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        flowerType: FlowerType.wreath,
        bannerText: 'Công ty XYZ kính viếng',
        addressText: '23 Trần Phú, Nha Trang',
        lat: 12.2388,
        lng: 109.1967,
        coordSource: CoordSource.zaloLink,
        deliveryTimeMode: DeliveryTimeMode.in15m,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.unpaid,
        codAmount: 800000,
        createdAt: createdAtUtc,
      );

      expect(order.status, OrderStatus.pending);
      expect(order.expireAt, DateTime.utc(2026, 5, 25, 2, 30));
      expect(order.expireAt.difference(order.createdAt).inDays, 15);
      expect(order.hasValidExpireAtWindow, isTrue);
      expect(order.hasCoordinates, isTrue);

      // Month/year rollover and leap-year rollover cases.
      expect(
        Order.calculateExpireAt(DateTime.utc(2026, 12, 25, 10, 0)),
        DateTime.utc(2027, 1, 9, 10, 0),
      );
      expect(
        Order.calculateExpireAt(DateTime.utc(2028, 2, 20, 8, 0)),
        DateTime.utc(2028, 3, 6, 8, 0),
      );

      // Local DateTime input normalizes to UTC before +15 days.
      final localDate = DateTime(2026, 5, 10, 9, 30);
      expect(
        Order.calculateExpireAt(localDate),
        localDate.toUtc().add(const Duration(days: 15)),
      );
    });

    test('createNew enforces codAmount == 0 for PAID_TRANSFER and rejects negative COD', () {
      final paidOrder = Order.createNew(
        id: 'order-paid',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        flowerType: FlowerType.bouquet,
        addressText: '10 Hoàng Hoa Thám',
        deliveryTimeMode: DeliveryTimeMode.now,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.paidTransfer,
        codAmount: 500000,
        createdAt: createdAtUtc,
      );
      expect(paidOrder.codAmount, 0);

      expect(
        () => Order.createNew(
          id: 'order-neg',
          createdBy: 'uid-tin',
          createdByName: 'Tín',
          flowerType: FlowerType.basket,
          addressText: '10 Hoàng Hoa Thám',
          deliveryTimeMode: DeliveryTimeMode.now,
          scheduledAt: scheduledAtUtc,
          paymentStatus: PaymentStatus.unpaid,
          codAmount: -50000,
          createdAt: createdAtUtc,
        ),
        throwsArgumentError,
      );
    });

    test('toFirestore and fromFirestore round-trip all 28 fields with int codAmount', () {
      final deliveredAt = DateTime.utc(2026, 5, 10, 3, 15);
      final order = Order(
        id: 'order-full',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        updatedBy: 'uid-bo',
        assignedTo: 'uid-bo',
        assignedToName: 'Bố',
        status: OrderStatus.delivered,
        flowerType: FlowerType.stand,
        bannerText: 'Chúc mừng khai trương',
        flowerPhotoUrl: 'https://storage/orders/order-full/flower.webp',
        podPhotoUrl: 'https://storage/orders/order-full/pod.webp',
        recipientName: 'Chú Bảy',
        recipientPhone: '0905999888',
        addressText: '23 Trần Phú, Nha Trang',
        lat: 12.2388,
        lng: 109.1967,
        coordSource: CoordSource.shipperVerified,
        deliveryTimeMode: DeliveryTimeMode.custom,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.unpaid,
        codAmount: 1200000,
        note: 'Gọi trước 5 phút',
        cancelReason: null,
        lastAlertMessage: 'CHÚ Ý: Đơn 23 Trần Phú vừa cập nhật',
        deliveredAt: deliveredAt,
        createdAt: createdAtUtc,
        updatedAt: deliveredAt,
        expireAt: Order.calculateExpireAt(createdAtUtc),
      );

      final map = order.toFirestore();
      expect(map.length, 28);
      expect(map['codAmount'], isA<int>());
      expect(map['codAmount'], 1200000);
      expect(map['createdAt'], isA<Timestamp>());
      expect(map['expireAt'], isA<Timestamp>());
      expect(
        (map['expireAt'] as Timestamp).toDate().toUtc(),
        DateTime.utc(2026, 5, 25, 2, 30),
      );

      final mockDoc = _MockDocumentSnapshot();
      when(() => mockDoc.id).thenReturn('order-full');
      when(() => mockDoc.data()).thenReturn(map);

      final decoded = Order.fromFirestore(mockDoc);
      expect(decoded, equals(order));
      expect(decoded.hashCode, equals(order.hashCode));
    });

    test('fromMap rejects double codAmount and half-null lat/lng coordinates', () {
      final baseOrder = Order.createNew(
        id: 'order-1',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        flowerType: FlowerType.wreath,
        addressText: '23 Trần Phú',
        deliveryTimeMode: DeliveryTimeMode.in15m,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.unpaid,
        codAmount: 800000,
        createdAt: createdAtUtc,
      );
      final validMap = baseOrder.toFirestore();

      expect(
        () => Order.fromMap(<String, dynamic>{
          ...validMap,
          'codAmount': 800000.5,
        }),
        throwsA(isA<FormatException>()),
      );

      expect(
        () => Order.fromMap(<String, dynamic>{
          ...validMap,
          'lat': 12.2388,
          'lng': null,
        }),
        throwsArgumentError,
      );
    });

    test('fromFirestore throws StateError when document snapshot has null data', () {
      final mockDoc = _MockDocumentSnapshot();
      when(() => mockDoc.id).thenReturn('missing-order');
      when(() => mockDoc.data()).thenReturn(null);

      expect(() => Order.fromFirestore(mockDoc), throwsStateError);
    });

    test('copyWith clears nullable fields when returning order to queue', () {
      final deliveringOrder = Order.createNew(
        id: 'order-delivering',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        assignedTo: 'uid-bo',
        assignedToName: 'Bố',
        flowerType: FlowerType.basket,
        addressText: '45 Lê Thánh Tôn',
        deliveryTimeMode: DeliveryTimeMode.in30m,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.unpaid,
        codAmount: 500000,
        createdAt: createdAtUtc,
      ).copyWith(status: OrderStatus.delivering);

      final returnedToQueue = deliveringOrder.copyWith(
        status: OrderStatus.pending,
        assignedTo: null,
        assignedToName: null,
        updatedBy: 'uid-bo',
      );

      expect(returnedToQueue.status, OrderStatus.pending);
      expect(returnedToQueue.assignedTo, isNull);
      expect(returnedToQueue.assignedToName, isNull);
      expect(returnedToQueue.updatedBy, 'uid-bo');
    });

    test('isExpiredAt evaluates TTL cutoff accurately', () {
      final order = Order.createNew(
        id: 'order-ttl',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        flowerType: FlowerType.bouquet,
        addressText: '12 Quang Trung',
        deliveryTimeMode: DeliveryTimeMode.now,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.paidTransfer,
        createdAt: createdAtUtc,
      );

      expect(order.isExpiredAt(DateTime.utc(2026, 5, 25, 2, 29, 59)), isFalse);
      expect(order.isExpiredAt(DateTime.utc(2026, 5, 25, 2, 30, 0)), isTrue);
      expect(order.isExpiredAt(DateTime.utc(2026, 5, 26, 0, 0, 0)), isTrue);
    });

    test('copyWith auto-zeros codAmount when switching to PAID_TRANSFER and validates expireAt window in toFirestore', () {
      final unpaidOrder = Order.createNew(
        id: 'order-switch-payment',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        flowerType: FlowerType.basket,
        addressText: '23 Trần Phú',
        deliveryTimeMode: DeliveryTimeMode.in15m,
        scheduledAt: scheduledAtUtc,
        paymentStatus: PaymentStatus.unpaid,
        codAmount: 800000,
        createdAt: createdAtUtc,
      );
      expect(unpaidOrder.formattedCodAmount, '800.000đ');

      final switchedToPaid = unpaidOrder.copyWith(
        paymentStatus: PaymentStatus.paidTransfer,
      );
      expect(switchedToPaid.codAmount, 0);
      expect(switchedToPaid.formattedCodAmount, '0đ');
      expect(switchedToPaid.toFirestore()['codAmount'], 0);

      final invalidExpireOrder = unpaidOrder.copyWith(
        expireAt: createdAtUtc.add(const Duration(days: 5)),
      );
      expect(invalidExpireOrder.hasValidExpireAtWindow, isFalse);
      expect(invalidExpireOrder.toFirestore, throwsArgumentError);
    });
  });
}
