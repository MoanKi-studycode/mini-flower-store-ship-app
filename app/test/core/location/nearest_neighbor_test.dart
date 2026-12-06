import 'package:flower_ship_app/core/location/nearest_neighbor.dart';
import 'package:flower_ship_app/core/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

Order _makeOrder({
  required String id,
  double? lat,
  double? lng,
  DateTime? scheduledAt,
}) {
  final createdAt = DateTime.utc(2026, 5, 10, 1, 0);
  return Order.createNew(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    flowerType: FlowerType.bouquet,
    addressText: 'Địa chỉ $id',
    lat: lat,
    lng: lng,
    coordSource: lat != null ? CoordSource.mapSearch : null,
    deliveryTimeMode: DeliveryTimeMode.in15m,
    scheduledAt: scheduledAt ?? DateTime.utc(2026, 5, 10, 2, 0),
    paymentStatus: PaymentStatus.paidTransfer,
    createdAt: createdAt,
  );
}

void main() {
  group('Haversine distance & formatting', () {
    test('returns 0 for identical coordinates and accurate distance in Nha Trang', () {
      const tranPhu = LatLng(12.2388, 109.1967);
      const ponagar = LatLng(12.2654, 109.1954);

      expect(haversineDistanceMeters(tranPhu, tranPhu), 0.0);

      final meters = haversineDistanceMeters(tranPhu, ponagar);
      // ~2.96 km great-circle distance.
      expect(meters, closeTo(2960.0, 50.0));
      expect(haversineDistanceMeters(ponagar, tranPhu), closeTo(meters, 1e-9));
      expect(haversineDistanceKm(tranPhu, ponagar), closeTo(2.96, 0.05));
    });

    test('formatDistance displays meters under 1km and km with 1 decimal above', () {
      expect(formatDistance(0), '0 m');
      expect(formatDistance(450.4), '450 m');
      expect(formatDistance(999), '999 m');
      expect(formatDistance(999.6), '1.0 km');
      expect(formatDistance(1000), '1.0 km');
      expect(formatDistance(2460), '2.5 km');
    });
  });

  group('Nearest Neighbor Near -> Far route planning', () {
    test('handles empty order list and single order safely', () {
      const origin = LatLng(12.2388, 109.1967);
      final emptyRoute = buildNearestNeighborRoute(origin, const <Order>[]);

      expect(emptyRoute.stops, isEmpty);
      expect(emptyRoute.orderedOrders, isEmpty);
      expect(emptyRoute.totalDistanceMeters, 0.0);
      expect(emptyRoute.unlocatedCount, 0);

      final single = _makeOrder(id: 'o1', lat: 12.2450, lng: 109.1967);
      final singleSorted = sortNearestToFarthest(origin, <Order>[single]);
      expect(singleSorted.map((Order o) => o.id), <String>['o1']);
    });

    test('uses chained Nearest Neighbor rather than radial distance from origin', () {
      // Origin at (0, 0):
      // A at (0, 1.0) is closest to origin (1.0 deg east).
      // B at (0, 1.2) is 0.2 deg from A (closer to A than C is!).
      // C at (0, -1.1) is 1.1 deg from origin (closer to origin than B, but 2.1 deg from A).
      // Chained Nearest Neighbor MUST visit A -> B -> C (not A -> C -> B).
      const origin = LatLng(0.0, 0.0);
      final orderA = _makeOrder(id: 'A', lat: 0.0, lng: 1.0);
      final orderB = _makeOrder(id: 'B', lat: 0.0, lng: 1.2);
      final orderC = _makeOrder(id: 'C', lat: 0.0, lng: -1.1);

      final route = buildNearestNeighborRoute(origin, <Order>[
        orderC,
        orderB,
        orderA,
      ]);

      expect(route.orderedOrders.map((Order o) => o.id), <String>['A', 'B', 'C']);
      expect(route.stops.map((RoutedStop s) => s.stopNumber), <int>[1, 2, 3]);
      expect(route.stops[0].legDistanceMeters, greaterThan(0));
      expect(
        route.stops[2].cumulativeDistanceMeters,
        closeTo(route.totalDistanceMeters, 1e-6),
      );
    });

    test('re-sorts remaining deliveries cleanly when shipper GPS changes mid-route', () {
      final northOrder = _makeOrder(id: 'north', lat: 12.2800, lng: 109.1967);
      final southOrder = _makeOrder(id: 'south', lat: 12.2100, lng: 109.1967);

      final fromSouthGps = sortNearestToFarthest(
        const LatLng(12.2150, 109.1967),
        <Order>[northOrder, southOrder],
      );
      expect(fromSouthGps.map((Order o) => o.id), <String>['south', 'north']);

      final fromNorthGps = sortNearestToFarthest(
        const LatLng(12.2750, 109.1967),
        <Order>[northOrder, southOrder],
      );
      expect(fromNorthGps.map((Order o) => o.id), <String>['north', 'south']);
    });

    test('breaks ties at duplicate coordinates by scheduledAt ASC then id ASC', () {
      const origin = LatLng(12.2388, 109.1967);
      final laterOrder = _makeOrder(
        id: 'order-a',
        lat: 12.2500,
        lng: 109.1967,
        scheduledAt: DateTime.utc(2026, 5, 10, 4, 0),
      );
      final earlierOrderB = _makeOrder(
        id: 'order-b',
        lat: 12.2500,
        lng: 109.1967,
        scheduledAt: DateTime.utc(2026, 5, 10, 2, 0),
      );
      final earlierOrderA = _makeOrder(
        id: 'order-a-early',
        lat: 12.2500,
        lng: 109.1967,
        scheduledAt: DateTime.utc(2026, 5, 10, 2, 0),
      );

      final sorted = sortNearestToFarthest(origin, <Order>[
        laterOrder,
        earlierOrderB,
        earlierOrderA,
      ]);

      expect(sorted.map((Order o) => o.id), <String>[
        'order-a-early',
        'order-b',
        'order-a',
      ]);
    });

    test('keeps orders without coordinates at the end sorted by scheduledAt without dropping them', () {
      const origin = LatLng(12.2388, 109.1967);
      final unlocatedLater = _makeOrder(
        id: 'no-coord-late',
        scheduledAt: DateTime.utc(2026, 5, 10, 5, 0),
      );
      final located = _makeOrder(id: 'located', lat: 12.2450, lng: 109.1967);
      final unlocatedEarly = _makeOrder(
        id: 'no-coord-early',
        scheduledAt: DateTime.utc(2026, 5, 10, 2, 0),
      );

      final route = buildNearestNeighborRoute(origin, <Order>[
        unlocatedLater,
        located,
        unlocatedEarly,
      ]);

      expect(route.unlocatedCount, 2);
      expect(route.orderedOrders.map((Order o) => o.id), <String>[
        'located',
        'no-coord-early',
        'no-coord-late',
      ]);
      expect(route.stops[0].legDistanceMeters, isNotNull);
      expect(route.stops[1].legDistanceMeters, isNull);
      expect(route.stops[2].legDistanceMeters, isNull);
    });

    test('treats out-of-range coordinates as unlocated without throwing and does not mutate input list', () {
      const origin = LatLng(12.2388, 109.1967);
      final validOrder = _makeOrder(id: 'valid', lat: 12.2450, lng: 109.1967);
      final corruptOrder = validOrder.copyWith(id: 'corrupt', lat: 95.0, lng: 109.0);
      final input = <Order>[corruptOrder, validOrder];

      final route = buildNearestNeighborRoute(origin, input);

      expect(input.map((Order o) => o.id), <String>['corrupt', 'valid']);
      expect(route.unlocatedCount, 1);
      expect(route.orderedOrders.map((Order o) => o.id), <String>[
        'valid',
        'corrupt',
      ]);
      expect(route.stops[1].legDistanceMeters, isNull);
    });
  });
}
