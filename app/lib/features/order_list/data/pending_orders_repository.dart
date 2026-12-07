import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flutter/foundation.dart';

/// Filters to non-expired `PENDING` orders (`expireAt > now`) and sorts them
/// deterministically by `scheduledAt ASC`, then `createdAt ASC`, then `id ASC`.
///
/// Mirrors `ARCHITECTURE.md` section 3: hides expired orders immediately in the
/// client while waiting up to 24h for background Firestore TTL deletion.
List<Order> filterAndSortPendingOrders(
  Iterable<Order> orders, {
  required DateTime now,
}) {
  final nowUtc = now.toUtc();
  final deduplicatedById = <String, Order>{};
  for (final order in orders) {
    if (order.status == OrderStatus.pending && !order.isExpiredAt(nowUtc)) {
      deduplicatedById[order.id] = order;
    }
  }
  final active = deduplicatedById.values.toList(growable: true);

  active.sort((a, b) {
    final scheduledCmp = a.scheduledAt.toUtc().compareTo(b.scheduledAt.toUtc());
    if (scheduledCmp != 0) {
      return scheduledCmp;
    }
    final createdCmp = a.createdAt.toUtc().compareTo(b.createdAt.toUtc());
    if (createdCmp != 0) {
      return createdCmp;
    }
    return a.id.compareTo(b.id);
  });

  return List<Order>.unmodifiable(active);
}

/// Injectable raw pending orders stream for testing without Firestore SDK mocks.
typedef RawPendingOrdersStreamFactory = Stream<List<Order>> Function();

/// Streams realtime `PENDING` orders from Cloud Firestore using the deployed
/// composite index (`status ASC` + `scheduledAt ASC` in `firestore.indexes.json`)
/// and filters out expired documents (`expireAt <= now`).
class PendingOrdersRepository {
  PendingOrdersRepository({
    FirebaseFirestore? firestore,
    RawPendingOrdersStreamFactory? watchRawPendingOrders,
    DateTime Function()? clock,
  }) : _firestore = firestore,
       _customWatchRawPendingOrders = watchRawPendingOrders,
       _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _firestore;
  final RawPendingOrdersStreamFactory? _customWatchRawPendingOrders;
  final DateTime Function() _clock;

  bool get hasCustomStream => _customWatchRawPendingOrders != null;

  /// Realtime stream of active (non-expired) `PENDING` orders sorted by
  /// `scheduledAt ASC`.
  Stream<List<Order>> watchPendingOrders() {
    final customFactory = _customWatchRawPendingOrders;
    if (customFactory != null) {
      return customFactory().map(
        (orders) => filterAndSortPendingOrders(orders, now: _clock()),
      );
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    return firestore
        .collection(FirestoreCollections.orders)
        .where('status', isEqualTo: OrderStatus.pending.firestoreValue)
        .orderBy('scheduledAt', descending: false)
        .snapshots()
        .map((snapshot) {
          final parsed = <Order>[];
          for (final doc in snapshot.docs) {
            try {
              parsed.add(Order.fromFirestore(doc));
            } catch (error) {
              debugPrint(
                'PendingOrdersRepository: skipping malformed order ${doc.id}: $error',
              );
            }
          }
          return filterAndSortPendingOrders(parsed, now: _clock());
        });
  }
}
