import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/features/order_list/data/pending_orders_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Riverpod provider for [PendingOrdersRepository]. Override in tests.
final pendingOrdersRepositoryProvider = Provider<PendingOrdersRepository>((
  ref,
) {
  return PendingOrdersRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
  );
});

/// Realtime stream of active (`expireAt > now`) `PENDING` orders sorted by
/// `scheduledAt ASC`.
///
/// Safely emits an empty list when Firebase is not initialized (e.g., smoke
/// tests) unless [pendingOrdersRepositoryProvider] provides a custom stream.
final pendingOrdersStreamProvider = StreamProvider<List<Order>>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  if (!bootstrap.initialized) {
    try {
      final repo = ref.watch(pendingOrdersRepositoryProvider);
      if (repo.hasCustomStream) {
        return repo.watchPendingOrders();
      }
    } catch (_) {
      // Fall through to safe empty stream in uninitialized tests.
    }
    return Stream<List<Order>>.value(const <Order>[]);
  }

  final repo = ref.watch(pendingOrdersRepositoryProvider);
  return repo.watchPendingOrders();
});

/// Multi-select checkbox state for the pending order list.
@immutable
class OrderSelectionState {
  OrderSelectionState({
    Set<String> selectedOrderIds = const <String>{},
    this.syncNotice,
  }) : selectedOrderIds = Set<String>.unmodifiable(selectedOrderIds);

  final Set<String> selectedOrderIds;

  /// Friendly notice shown when one or more checked orders disappeared from
  /// the realtime stream (e.g., claimed by another family member or cancelled).
  final String? syncNotice;

  int get selectedCount => selectedOrderIds.length;

  bool get hasSelection => selectedOrderIds.isNotEmpty;

  bool isSelected(String orderId) => selectedOrderIds.contains(orderId);

  OrderSelectionState copyWith({
    Set<String>? selectedOrderIds,
    String? syncNotice,
    bool clearSyncNotice = false,
  }) {
    return OrderSelectionState(
      selectedOrderIds: selectedOrderIds ?? this.selectedOrderIds,
      syncNotice: clearSyncNotice ? null : (syncNotice ?? this.syncNotice),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is OrderSelectionState &&
            setEquals(selectedOrderIds, other.selectedOrderIds) &&
            syncNotice == other.syncNotice;
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAllUnordered(selectedOrderIds), syncNotice);
}

/// Manages Checkbox multi-selection on `OrderListScreen` and reconciles
/// selections automatically when realtime snapshots remove claimed orders.
class OrderSelectionNotifier extends Notifier<OrderSelectionState> {
  @override
  OrderSelectionState build() {
    ref.listen<AsyncValue<List<Order>>>(pendingOrdersStreamProvider, (
      previous,
      next,
    ) {
      next.whenData(reconcileWithAvailableOrders);
    });
    return OrderSelectionState();
  }

  /// Toggles selection of a single pending order.
  void toggle(String orderId) {
    final trimmed = orderId.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final next = Set<String>.from(state.selectedOrderIds);
    if (!next.add(trimmed)) {
      next.remove(trimmed);
    }
    state = state.copyWith(selectedOrderIds: next, clearSyncNotice: true);
  }

  /// Selects all currently displayed pending orders.
  void selectAll(Iterable<Order> orders) {
    final ids = orders.map((order) => order.id).toSet();
    state = state.copyWith(selectedOrderIds: ids, clearSyncNotice: true);
  }

  /// Clears all selected checkboxes.
  void clearSelection() {
    if (!state.hasSelection && state.syncNotice == null) {
      return;
    }
    state = OrderSelectionState();
  }

  /// Prunes any checked `orderId` that is no longer present in [availableOrders]
  /// (for instance, claimed by another family member or cancelled on stream).
  ///
  /// Returns the list of order IDs that were pruned.
  List<String> reconcileWithAvailableOrders(List<Order> availableOrders) {
    if (state.selectedOrderIds.isEmpty) {
      return const <String>[];
    }

    final availableIds = availableOrders.map((order) => order.id).toSet();
    final retained = <String>{};
    final removed = <String>[];

    for (final id in state.selectedOrderIds) {
      if (availableIds.contains(id)) {
        retained.add(id);
      } else {
        removed.add(id);
      }
    }

    if (removed.isEmpty) {
      return const <String>[];
    }

    final notice = removed.length == 1
        ? '1 đơn bạn vừa tích chọn đã được người nhà nhận hoặc không còn chờ giao.'
        : '${removed.length} đơn bạn vừa tích chọn đã được người nhà nhận hoặc không còn chờ giao.';

    state = OrderSelectionState(
      selectedOrderIds: retained,
      syncNotice: notice,
    );
    return List<String>.unmodifiable(removed);
  }

  void dismissNotice() {
    if (state.syncNotice != null) {
      state = state.copyWith(clearSyncNotice: true);
    }
  }
}

/// Riverpod notifier provider for pending order multi-select checkboxes.
final orderSelectionProvider =
    NotifierProvider<OrderSelectionNotifier, OrderSelectionState>(
      OrderSelectionNotifier.new,
    );
