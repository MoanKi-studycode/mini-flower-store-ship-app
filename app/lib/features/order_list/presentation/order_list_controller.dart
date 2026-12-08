import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/features/auth/presentation/auth_controller.dart';
import 'package:flower_ship_app/features/order_list/data/claim_orders_service.dart';
import 'package:flower_ship_app/features/order_list/data/pending_orders_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Riverpod provider for [OrderClaimService]. Override in tests.
final orderClaimServiceProvider = Provider<OrderClaimService>((ref) {
  return OrderClaimService(
    firestore: ref.watch(firebaseFirestoreProvider),
  );
});

/// Resolves the currently signed-in family member claiming orders for delivery.
final currentClaimingMemberProvider = Provider<ClaimingMember?>((ref) {
  final loggedInMember = ref.watch(
    loginControllerProvider.select((state) => state.member),
  );
  if (loggedInMember != null) {
    return ClaimingMember.fromFamilyMember(loggedInMember);
  }

  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  if (!bootstrap.initialized) {
    return null;
  }

  final user = ref.watch(firebaseAuthProvider).currentUser;
  if (user == null) {
    return null;
  }
  final name = (user.displayName ?? '').trim();
  return ClaimingMember(
    uid: user.uid,
    displayName: name.isNotEmpty ? name : 'Người nhà',
  );
});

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
      next.whenData((orders) {
        final isSelfClaiming = ref.read(orderClaimControllerProvider).isClaiming;
        reconcileWithAvailableOrders(
          orders,
          suppressNotice: isSelfClaiming,
        );
      });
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
  /// When [suppressNotice] is `true` (e.g., this user's own claim transaction
  /// is currently in-flight and caused Firestore's local snapshot to fire
  /// before the transaction Future resolves), disappeared IDs are pruned
  /// silently so no false "claimed by another member" banner flashes.
  ///
  /// Returns the list of order IDs that were pruned.
  List<String> reconcileWithAvailableOrders(
    List<Order> availableOrders, {
    bool suppressNotice = false,
  }) {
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

    if (suppressNotice) {
      state = OrderSelectionState(
        selectedOrderIds: retained,
        syncNotice: null,
      );
      return List<String>.unmodifiable(removed);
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

  /// Removes specific order IDs from the current selection without showing
  /// a concurrent-claim notice (used after this user finishes claiming).
  void removeOrderIds(Iterable<String> orderIds) {
    final idsToRemove = orderIds.map((id) => id.trim()).toSet();
    if (idsToRemove.isEmpty) {
      return;
    }
    final remaining = state.selectedOrderIds.difference(idsToRemove);
    if (remaining.length == state.selectedOrderIds.length &&
        state.syncNotice == null) {
      return;
    }
    state = state.copyWith(selectedOrderIds: remaining, clearSyncNotice: true);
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

/// UI state for the online-only Firestore claim transaction flow.
@immutable
class OrderClaimState {
  const OrderClaimState({
    this.isClaiming = false,
    this.errorCode,
    this.errorMessage,
    this.lastResult,
  });

  final bool isClaiming;
  final ClaimOrdersErrorCode? errorCode;
  final String? errorMessage;
  final ClaimOrdersResult? lastResult;

  bool get hasError => errorMessage != null && errorMessage!.isNotEmpty;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is OrderClaimState &&
            isClaiming == other.isClaiming &&
            errorCode == other.errorCode &&
            errorMessage == other.errorMessage &&
            lastResult == other.lastResult;
  }

  @override
  int get hashCode =>
      Object.hash(isClaiming, errorCode, errorMessage, lastResult);
}

/// Coordinates tapping "Bắt đầu giao (Gần → Xa)", enforcing network check,
/// double-tap prevention, Firestore transaction claim, and selection cleanup.
class OrderClaimController extends Notifier<OrderClaimState> {
  @override
  OrderClaimState build() => const OrderClaimState();

  /// Attempts to lock [selectedOrders] into `DELIVERING` for the signed-in
  /// family member.
  Future<ClaimOrdersResult?> claimOrders(List<Order> selectedOrders) async {
    if (state.isClaiming) {
      return null;
    }

    final member = ref.read(currentClaimingMemberProvider);
    if (member == null || member.uid.trim().isEmpty) {
      state = const OrderClaimState(
        isClaiming: false,
        errorCode: ClaimOrdersErrorCode.unauthenticated,
        errorMessage: 'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
      return null;
    }

    final orderIds = selectedOrders.map((order) => order.id).toList();
    if (orderIds.isEmpty) {
      state = const OrderClaimState(
        isClaiming: false,
        errorCode: ClaimOrdersErrorCode.emptyOrderSelection,
        errorMessage: 'Vui lòng tích chọn ít nhất 1 đơn hoa để bắt đầu giao.',
      );
      return null;
    }

    state = const OrderClaimState(isClaiming: true);

    try {
      final service = ref.read(orderClaimServiceProvider);
      final result = await service.claimOrdersForDelivery(
        orderIds: orderIds,
        member: member,
      );

      // Clear claimed and conflicted orders out of the checkbox selection.
      final processedIds = <String>[
        ...result.claimedOrderIds,
        ...result.rejectedOrderIds,
      ];
      ref.read(orderSelectionProvider.notifier).removeOrderIds(processedIds);

      if (result.isTotalConflict) {
        state = OrderClaimState(
          isClaiming: false,
          lastResult: result,
          errorMessage: result.buildConflictMessage(
            currentMemberUid: member.uid,
          ),
        );
      } else {
        state = OrderClaimState(
          isClaiming: false,
          lastResult: result,
        );
      }
      return result;
    } on ClaimOrdersException catch (error) {
      state = OrderClaimState(
        isClaiming: false,
        errorCode: error.code,
        errorMessage: error.message,
      );
      return null;
    } catch (_) {
      state = const OrderClaimState(
        isClaiming: false,
        errorCode: ClaimOrdersErrorCode.transactionFailed,
        errorMessage: 'Không thể nhận đơn lúc này. Vui lòng thử lại.',
      );
      return null;
    }
  }

  void clearError() {
    if (state.hasError) {
      state = OrderClaimState(
        isClaiming: state.isClaiming,
        lastResult: state.lastResult,
      );
    }
  }
}

/// Riverpod notifier provider for claiming selected pending orders.
final orderClaimControllerProvider =
    NotifierProvider<OrderClaimController, OrderClaimState>(
      OrderClaimController.new,
    );
