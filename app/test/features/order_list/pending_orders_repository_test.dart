import 'dart:async';

import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/features/order_list/data/pending_orders_repository.dart';
import 'package:flutter_test/flutter_test.dart';

Order _makeOrder({
  required String id,
  OrderStatus status = OrderStatus.pending,
  required DateTime scheduledAt,
  required DateTime createdAt,
  DateTime? expireAt,
}) {
  return Order(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    status: status,
    flowerType: FlowerType.bouquet,
    addressText: '23 Trần Phú, Nha Trang',
    deliveryTimeMode: DeliveryTimeMode.in15m,
    scheduledAt: scheduledAt,
    paymentStatus: PaymentStatus.paidTransfer,
    codAmount: 0,
    createdAt: createdAt,
    updatedAt: createdAt,
    expireAt: expireAt ?? Order.calculateExpireAt(createdAt),
  );
}

void main() {
  group('filterAndSortPendingOrders', () {
    test(
      'keeps only non-expired PENDING orders (expireAt > now) sorted by scheduledAt ASC',
      () {
        final now = DateTime.utc(2026, 12, 20, 10, 0);
        final activeCreated = DateTime.utc(2026, 12, 19, 8, 0);
        final oldCreated = DateTime.utc(2026, 12, 1, 8, 0);

        final orders = <Order>[
          _makeOrder(
            id: 'ord-late',
            scheduledAt: DateTime.utc(2026, 12, 20, 14, 0),
            createdAt: activeCreated,
          ),
          _makeOrder(
            id: 'ord-delivering',
            status: OrderStatus.delivering,
            scheduledAt: DateTime.utc(2026, 12, 20, 10, 5),
            createdAt: activeCreated,
          ),
          _makeOrder(
            id: 'ord-expired',
            scheduledAt: DateTime.utc(2026, 12, 20, 10, 10),
            createdAt: oldCreated,
            expireAt: now.subtract(const Duration(minutes: 1)),
          ),
          _makeOrder(
            id: 'ord-exact-boundary',
            scheduledAt: DateTime.utc(2026, 12, 20, 10, 12),
            createdAt: oldCreated,
            expireAt: now,
          ),
          _makeOrder(
            id: 'ord-early-b',
            scheduledAt: DateTime.utc(2026, 12, 20, 11, 0),
            createdAt: activeCreated.add(const Duration(minutes: 5)),
          ),
          _makeOrder(
            id: 'ord-early-a',
            scheduledAt: DateTime.utc(2026, 12, 20, 11, 0),
            createdAt: activeCreated,
          ),
        ];

        final result = filterAndSortPendingOrders(orders, now: now);

        expect(
          result.map((order) => order.id).toList(),
          <String>['ord-early-a', 'ord-early-b', 'ord-late'],
        );
      },
    );

    test('deduplicates orders by id keeping the latest occurrence', () {
      final now = DateTime.utc(2026, 12, 20, 10, 0);
      final created = DateTime.utc(2026, 12, 19, 8, 0);

      final result = filterAndSortPendingOrders(<Order>[
        _makeOrder(
          id: 'ord-dup',
          scheduledAt: DateTime.utc(2026, 12, 20, 14, 0),
          createdAt: created,
        ),
        _makeOrder(
          id: 'ord-dup',
          scheduledAt: DateTime.utc(2026, 12, 20, 11, 0),
          createdAt: created,
        ),
      ], now: now);

      expect(result, hasLength(1));
      expect(result.single.scheduledAt, DateTime.utc(2026, 12, 20, 11, 0));
    });
  });

  group('PendingOrdersRepository', () {
    test('streams realtime filtered and sorted pending orders', () async {
      final controller = StreamController<List<Order>>();
      addTearDown(controller.close);

      final now = DateTime.utc(2026, 12, 20, 10, 0);
      final repo = PendingOrdersRepository(
        clock: () => now,
        watchRawPendingOrders: () => controller.stream,
      );

      final emissions = <List<String>>[];
      final sub = repo.watchPendingOrders().listen(
        (orders) => emissions.add(orders.map((o) => o.id).toList()),
      );
      addTearDown(sub.cancel);

      controller.add(<Order>[
        _makeOrder(
          id: 'ord-2',
          scheduledAt: DateTime.utc(2026, 12, 20, 12, 0),
          createdAt: DateTime.utc(2026, 12, 19, 9, 0),
        ),
        _makeOrder(
          id: 'ord-1',
          scheduledAt: DateTime.utc(2026, 12, 20, 11, 0),
          createdAt: DateTime.utc(2026, 12, 19, 9, 0),
        ),
      ]);

      controller.add(<Order>[
        _makeOrder(
          id: 'ord-2',
          scheduledAt: DateTime.utc(2026, 12, 20, 12, 0),
          createdAt: DateTime.utc(2026, 12, 19, 9, 0),
        ),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(emissions, <List<String>>[
        <String>['ord-1', 'ord-2'],
        <String>['ord-2'],
      ]);
    });
  });
}
