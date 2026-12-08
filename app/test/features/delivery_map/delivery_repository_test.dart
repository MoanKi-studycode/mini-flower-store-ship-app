import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/features/delivery_map/delivery_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

Order _makeOrder({
  required String id,
  OrderStatus status = OrderStatus.delivering,
  String? assignedTo = 'uid-bo',
  String? assignedToName = 'Bố',
  String addressText = '23 Trần Phú, Nha Trang',
  double? lat = 12.2388,
  double? lng = 109.1967,
  String? recipientName = 'Chú Bảy',
  String? recipientPhone = '0905111222',
  String? bannerText,
  String? lastAlertMessage,
  String? cancelReason,
  DateTime? scheduledAt,
  DateTime? createdAt,
  DateTime? expireAt,
}) {
  final created = (createdAt ?? DateTime.utc(2026, 12, 8, 8, 0)).toUtc();
  return Order(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    assignedTo: assignedTo,
    assignedToName: assignedToName,
    status: status,
    flowerType: FlowerType.wreath,
    bannerText: bannerText,
    recipientName: recipientName,
    recipientPhone: recipientPhone,
    addressText: addressText,
    lat: lat,
    lng: lng,
    deliveryTimeMode: DeliveryTimeMode.in15m,
    scheduledAt: (scheduledAt ?? created.add(const Duration(minutes: 15))).toUtc(),
    paymentStatus: PaymentStatus.unpaid,
    codAmount: 800000,
    lastAlertMessage: lastAlertMessage,
    cancelReason: cancelReason,
    createdAt: created,
    updatedAt: created,
    expireAt: expireAt ?? Order.calculateExpireAt(created),
  );
}

void main() {
  final now = DateTime.utc(2026, 12, 8, 10, 0);

  group('partitionAssignedOrders', () {
    test('partitions non-expired DELIVERING and CANCELLED orders for shipper', () {
      final expiredCreated = DateTime.utc(2026, 11, 1, 8, 0);
      final orders = <Order>[
        _makeOrder(
          id: 'ord-delivering-late',
          scheduledAt: DateTime.utc(2026, 12, 8, 12, 0),
        ),
        _makeOrder(
          id: 'ord-delivering-early',
          scheduledAt: DateTime.utc(2026, 12, 8, 10, 30),
        ),
        _makeOrder(
          id: 'ord-cancelled',
          status: OrderStatus.cancelled,
          cancelReason: 'Khách đổi lịch',
        ),
        _makeOrder(
          id: 'ord-other-shipper',
          assignedTo: 'uid-anh',
        ),
        _makeOrder(
          id: 'ord-delivered',
          status: OrderStatus.delivered,
        ),
        _makeOrder(
          id: 'ord-expired',
          createdAt: expiredCreated,
          expireAt: Order.calculateExpireAt(expiredCreated),
        ),
      ];

      final snapshot = partitionAssignedOrders(
        orders,
        shipperUid: 'uid-bo',
        now: now,
      );

      expect(
        snapshot.deliveringOrders.map((o) => o.id).toList(),
        <String>['ord-delivering-early', 'ord-delivering-late'],
      );
      expect(
        snapshot.cancelledAlertOrders.map((o) => o.id).toList(),
        <String>['ord-cancelled'],
      );
    });
  });

  group('DeliveryRepository', () {
    test('returnOrderToPending resets status to PENDING and clears assignee', () async {
      String? updatedOrderId;
      Map<String, dynamic>? updatedFields;
      final repo = DeliveryRepository(
        clock: () => now,
        updateOrderFields: (orderId, fields) async {
          updatedOrderId = orderId;
          updatedFields = fields;
        },
      );

      await repo.returnOrderToPending(
        order: _makeOrder(id: 'ord-1'),
        shipperUid: 'uid-bo',
      );

      expect(updatedOrderId, 'ord-1');
      expect(updatedFields, <String, dynamic>{
        'status': 'PENDING',
        'assignedTo': null,
        'assignedToName': null,
        'lastAlertMessage': null,
        'updatedBy': 'uid-bo',
        'updatedAt': Timestamp.fromDate(now),
      });
    });

    test('completeDelivery enqueues POD photo, marks DELIVERED, and saves doorstep to saved_places', () async {
      String? enqueuedOrderId;
      String? enqueuedPath;
      String? updatedOrderId;
      Map<String, dynamic>? updatedFields;
      SavedPlace? savedPlace;

      final repo = DeliveryRepository(
        clock: () => now,
        preparePodPhoto: ({required orderId, required sourceFile}) async => (
          localFilePath: sourceFile.path,
          contentType: 'image/webp',
        ),
        enqueuePodPhoto: ({
          required orderId,
          required localFilePath,
          contentType,
        }) async {
          enqueuedOrderId = orderId;
          enqueuedPath = localFilePath;
        },
        updateOrderFields: (orderId, fields) async {
          updatedOrderId = orderId;
          updatedFields = fields;
        },
        saveDoorstepPlace: (place) async {
          savedPlace = place;
        },
        savedPlaceIdGenerator: () => 'place-001',
      );

      final result = await repo.completeDelivery(
        order: _makeOrder(
          id: 'ord-1',
          addressText: '23 Trần Phú, Nha Trang',
          lat: 12.2388,
          lng: 109.1967,
        ),
        shipperUid: 'uid-bo',
        podPhotoFile: File('/tmp/pod_sample.webp'),
        saveDoorstepToSavedPlaces: true,
        currentGps: const LatLng(12.2401, 109.1972),
        customPlaceName: 'Nhà hàng ABC',
      );

      expect(result.podQueued, isTrue);
      expect(enqueuedOrderId, 'ord-1');
      expect(enqueuedPath, '/tmp/pod_sample.webp');
      expect(updatedOrderId, 'ord-1');
      expect(updatedFields!['status'], 'DELIVERED');
      expect(
        (updatedFields!['deliveredAt'] as Timestamp).toDate().toUtc(),
        now,
      );
      expect(updatedFields!['updatedBy'], 'uid-bo');

      expect(savedPlace, isNotNull);
      expect(savedPlace!.id, 'place-001');
      expect(savedPlace!.placeName, 'Nhà hàng ABC');
      expect(savedPlace!.lat, closeTo(12.2401, 1e-6));
      expect(savedPlace!.lng, closeTo(109.1972, 1e-6));
      expect(savedPlace!.coordSource, CoordSource.shipperVerified);
      expect(savedPlace!.phone, '0905111222');
    });

    test(
      'completes immediately in Airplane Mode without hanging on unacknowledged Firestore writes',
      () async {
        var orderWriteDispatched = false;
        var savedPlaceWriteDispatched = false;
        var podEnqueued = false;

        final repo = DeliveryRepository(
          clock: () => now,
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.none,
          ],
          preparePodPhoto: ({required orderId, required sourceFile}) async => (
            localFilePath: sourceFile.path,
            contentType: 'image/webp',
          ),
          enqueuePodPhoto: ({
            required orderId,
            required localFilePath,
            contentType,
          }) async {
            podEnqueued = true;
          },
          // Simulate Cloud Firestore offline SDK behavior: dispatches write to
          // local cache immediately, while the server ACK Future never resolves.
          updateOrderFields: (orderId, fields) {
            orderWriteDispatched = true;
            return Completer<void>().future;
          },
          saveDoorstepPlace: (place) {
            savedPlaceWriteDispatched = true;
            return Completer<void>().future;
          },
          savedPlaceIdGenerator: () => 'place-offline-1',
        );

        final result = await repo.completeDelivery(
          order: _makeOrder(id: 'ord-offline'),
          shipperUid: 'uid-bo',
          podPhotoFile: File('/tmp/offline_pod.webp'),
          saveDoorstepToSavedPlaces: true,
          currentGps: const LatLng(12.241, 109.198),
        );

        expect(result.queuedOffline, isTrue);
        expect(result.podQueued, isTrue);
        expect(result.savedPlace, isNotNull);
        expect(podEnqueued, isTrue);
        expect(orderWriteDispatched, isTrue);
        expect(savedPlaceWriteDispatched, isTrue);
      },
    );

    test(
      'keeps delivery successful when saving optional doorstep SavedPlace fails',
      () async {
        final repo = DeliveryRepository(
          clock: () => now,
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          updateOrderFields: (orderId, fields) async {},
          saveDoorstepPlace: (place) async {
            throw StateError('saved_places write failed');
          },
          savedPlaceIdGenerator: () => 'place-err',
        );

        final result = await repo.completeDelivery(
          order: _makeOrder(id: 'ord-partial-save'),
          shipperUid: 'uid-bo',
          saveDoorstepToSavedPlaces: true,
          currentGps: const LatLng(12.241, 109.198),
        );

        expect(result.orderId, 'ord-partial-save');
        expect(result.savedPlace, isNull);
        expect(result.savedPlaceFailed, isTrue);
      },
    );

    test('acknowledgeOrderAlert and dismissCancelledOrder write minimal valid updates', () async {
      final writes = <(String, Map<String, dynamic>)>[];
      final repo = DeliveryRepository(
        clock: () => now,
        updateOrderFields: (orderId, fields) async {
          writes.add((orderId, fields));
        },
      );

      await repo.acknowledgeOrderAlert(
        order: _makeOrder(id: 'ord-alert'),
        shipperUid: 'uid-bo',
      );
      await repo.dismissCancelledOrder(
        order: _makeOrder(id: 'ord-cancel', status: OrderStatus.cancelled),
        shipperUid: 'uid-bo',
      );

      expect(writes, hasLength(2));
      expect(writes[0].$1, 'ord-alert');
      expect(writes[0].$2['lastAlertMessage'], isNull);
      expect(writes[1].$1, 'ord-cancel');
      expect(writes[1].$2['assignedTo'], isNull);
      expect(writes[1].$2['assignedToName'], isNull);
    });
  });

  group('ShipperLocationService', () {
    Position fakePosition(double lat, double lng) => Position(
      longitude: lng,
      latitude: lat,
      timestamp: now,
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

    test('returns foreground GPS fix and falls back safely when denied or disabled', () async {
      final onlineService = ShipperLocationService(
        isLocationServiceEnabled: () async => true,
        checkPermission: () async => LocationPermission.whileInUse,
        getCurrentPosition: ({locationSettings}) async =>
            fakePosition(12.245, 109.195),
      );
      expect(
        await onlineService.getCurrentLocation(),
        const LatLng(12.245, 109.195),
      );

      final deniedService = ShipperLocationService(
        isLocationServiceEnabled: () async => true,
        checkPermission: () async => LocationPermission.denied,
        requestPermission: () async => LocationPermission.deniedForever,
      );
      expect(await deniedService.getCurrentLocation(), isNull);

      final fallbackService = ShipperLocationService(
        isLocationServiceEnabled: () async => false,
        getLastKnownPosition: () async => fakePosition(12.239, 109.197),
      );
      expect(
        await fallbackService.getCurrentLocation(),
        const LatLng(12.239, 109.197),
      );
    });
  });
}
