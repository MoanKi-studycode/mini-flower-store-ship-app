import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/media/pending_upload_queue.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flutter/foundation.dart';

/// Machine-readable error code specified in `ARCHITECTURE.md` section 4.2.
const String kNetworkRequiredToClaimCode = 'NETWORK_REQUIRED_TO_CLAIM';

/// Exact user-facing offline error message specified in `AGENTS.md` and `PRD.md`.
const String kNetworkRequiredToClaimMessage =
    'Cần có mạng để nhận đơn, tránh giao trùng với người nhà';

/// Error categories thrown by [OrderClaimService.claimOrdersForDelivery].
enum ClaimOrdersErrorCode {
  networkRequired(kNetworkRequiredToClaimCode),
  unauthenticated('UNAUTHENTICATED'),
  emptyOrderSelection('EMPTY_ORDER_SELECTION'),
  contentionAborted('CONTENTION_ABORTED'),
  transactionFailed('TRANSACTION_FAILED');

  const ClaimOrdersErrorCode(this.code);

  final String code;
}

/// Domain exception raised when claiming orders cannot proceed or fails.
@immutable
class ClaimOrdersException implements Exception {
  const ClaimOrdersException(this.code, this.message);

  final ClaimOrdersErrorCode code;
  final String message;

  String get codeString => code.code;

  @override
  String toString() => 'ClaimOrdersException(${code.code}): $message';
}

/// Family member identity stamped onto `assignedTo`, `assignedToName`, and
/// `updatedBy` when claiming `PENDING` orders for delivery.
@immutable
class ClaimingMember {
  const ClaimingMember({
    required this.uid,
    required this.displayName,
  });

  factory ClaimingMember.fromFamilyMember(FamilyMember member) {
    return ClaimingMember(
      uid: member.uid,
      displayName: member.displayName,
    );
  }

  final String uid;
  final String displayName;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClaimingMember &&
            uid == other.uid &&
            displayName == other.displayName;
  }

  @override
  int get hashCode => Object.hash(uid, displayName);
}

/// Reason why a selected order could not be locked into `DELIVERING`.
enum ClaimConflictReason {
  alreadyClaimed,
  alreadyDelivered,
  cancelled,
  expired,
  notFound,
  malformed,
}

/// Details about a single order rejected inside the Firestore claim transaction.
@immutable
class ClaimOrderConflict {
  const ClaimOrderConflict({
    required this.orderId,
    required this.reason,
    this.addressText,
    this.claimedByUid,
    this.claimedByName,
  });

  final String orderId;
  final ClaimConflictReason reason;
  final String? addressText;
  final String? claimedByUid;
  final String? claimedByName;

  String get displayAddress {
    final trimmed = (addressText ?? '').trim();
    return trimmed.isNotEmpty ? trimmed : 'Đơn #$orderId';
  }

  String get resolvedClaimedByName {
    final trimmed = (claimedByName ?? '').trim();
    return trimmed.isNotEmpty ? trimmed : 'Người nhà';
  }

  /// Elder-friendly Vietnamese explanation for this rejected order.
  String describe({String? currentMemberUid}) {
    return switch (reason) {
      ClaimConflictReason.alreadyClaimed =>
        currentMemberUid != null && claimedByUid == currentMemberUid
            ? 'bạn đã nhận đơn này trước đó'
            : 'đã được $resolvedClaimedByName nhận',
      ClaimConflictReason.alreadyDelivered => 'đã giao xong',
      ClaimConflictReason.cancelled => 'đã bị hủy',
      ClaimConflictReason.expired => 'đã quá hạn 15 ngày',
      ClaimConflictReason.notFound => 'không còn tồn tại',
      ClaimConflictReason.malformed => 'dữ liệu đơn không hợp lệ',
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClaimOrderConflict &&
            orderId == other.orderId &&
            reason == other.reason &&
            addressText == other.addressText &&
            claimedByUid == other.claimedByUid &&
            claimedByName == other.claimedByName;
  }

  @override
  int get hashCode => Object.hash(
    orderId,
    reason,
    addressText,
    claimedByUid,
    claimedByName,
  );
}

/// Outcome returned by [OrderClaimService.claimOrdersForDelivery].
@immutable
class ClaimOrdersResult {
  ClaimOrdersResult({
    required List<Order> claimedOrders,
    required List<ClaimOrderConflict> conflicts,
  }) : claimedOrders = List<Order>.unmodifiable(claimedOrders),
       conflicts = List<ClaimOrderConflict>.unmodifiable(conflicts);

  final List<Order> claimedOrders;
  final List<ClaimOrderConflict> conflicts;

  List<String> get claimedOrderIds => List<String>.unmodifiable(
    claimedOrders.map((order) => order.id),
  );

  /// IDs of orders that were already claimed (`status == DELIVERING`) by
  /// another family member (matches `ARCHITECTURE.md` section 4.2).
  List<String> get alreadyClaimedIds => List<String>.unmodifiable(
    conflicts
        .where((c) => c.reason == ClaimConflictReason.alreadyClaimed)
        .map((c) => c.orderId),
  );

  /// All order IDs that could not be claimed in this transaction.
  List<String> get rejectedOrderIds => List<String>.unmodifiable(
    conflicts.map((conflict) => conflict.orderId),
  );

  bool get hasClaimedOrders => claimedOrders.isNotEmpty;

  bool get hasConflicts => conflicts.isNotEmpty;

  bool get isFullSuccess => claimedOrders.isNotEmpty && conflicts.isEmpty;

  bool get isPartialSuccess => claimedOrders.isNotEmpty && conflicts.isNotEmpty;

  bool get isTotalConflict => claimedOrders.isEmpty && conflicts.isNotEmpty;

  /// Builds a clear, elder-friendly Vietnamese message naming the family member
  /// who already claimed any conflicting order(s).
  String buildConflictMessage({String? currentMemberUid}) {
    if (conflicts.isEmpty) {
      return '';
    }

    if (conflicts.length == 1) {
      final conflict = conflicts.single;
      final detail =
          'Đơn "${conflict.displayAddress}" ${conflict.describe(currentMemberUid: currentMemberUid)}.';
      if (hasClaimedOrders) {
        return 'Đã nhận ${claimedOrders.length} đơn. $detail';
      }
      return detail;
    }

    final lines = conflicts
        .map(
          (conflict) =>
              '• ${conflict.displayAddress}: ${conflict.describe(currentMemberUid: currentMemberUid)}',
        )
        .join('\n');

    if (hasClaimedOrders) {
      return 'Đã nhận ${claimedOrders.length} đơn. ${conflicts.length} đơn không nhận được:\n$lines';
    }
    return 'Không thể nhận ${conflicts.length} đơn đã chọn:\n$lines';
  }
}

/// Injectable connectivity lookup matching `connectivity_plus` v7 API.
typedef ClaimConnectivityChecker = Future<List<ConnectivityResult>> Function();

/// Minimal read/write contract inside a Firestore transaction, allowing the
/// exact same read-before-write transaction logic to be unit-tested with
/// simulated concurrent writers as well as with `FirebaseFirestore.runTransaction`.
abstract class ClaimOrderTransactionHandle {
  /// Reads the current raw document data for [orderId], or `null` if missing.
  Future<Map<String, dynamic>?> getOrderData(String orderId);

  /// Stages an atomic field update on `orders/{orderId}`.
  void updateOrderFields(String orderId, Map<String, dynamic> fields);
}

/// Executes [body] inside an atomic transaction (defaults to
/// `FirebaseFirestore.instance.runTransaction`).
typedef ClaimTransactionExecutor =
    Future<ClaimOrdersResult> Function(
      Future<ClaimOrdersResult> Function(ClaimOrderTransactionHandle tx) body,
    );

class _FirestoreClaimTransactionHandle implements ClaimOrderTransactionHandle {
  _FirestoreClaimTransactionHandle({
    required FirebaseFirestore firestore,
    required Transaction transaction,
  }) : _firestore = firestore,
       _transaction = transaction;

  final FirebaseFirestore _firestore;
  final Transaction _transaction;
  final Map<String, DocumentReference<Map<String, dynamic>>> _refs =
      <String, DocumentReference<Map<String, dynamic>>>{};

  DocumentReference<Map<String, dynamic>> _docRef(String orderId) {
    return _refs.putIfAbsent(
      orderId,
      () => _firestore.collection(FirestoreCollections.orders).doc(orderId),
    );
  }

  @override
  Future<Map<String, dynamic>?> getOrderData(String orderId) async {
    final snapshot = await _transaction.get(_docRef(orderId));
    if (!snapshot.exists) {
      return null;
    }
    return snapshot.data();
  }

  @override
  void updateOrderFields(String orderId, Map<String, dynamic> fields) {
    _transaction.update(_docRef(orderId), fields);
  }
}

/// Builds the Firestore field update payload for locking a `PENDING` order into
/// `DELIVERING` while satisfying every invariant in `firestore.rules`.
///
/// Clears any stale `lastAlertMessage` left over from a previously returned
/// delivery attempt so the new shipper starts with a clean delivery card.
Map<String, dynamic> buildClaimOrderUpdateFields({
  required ClaimingMember member,
  required DateTime updatedAtUtc,
}) {
  final resolvedName = member.displayName.trim().isNotEmpty
      ? member.displayName.trim()
      : 'Người nhà';
  return <String, dynamic>{
    'status': OrderStatus.delivering.firestoreValue,
    'assignedTo': member.uid.trim(),
    'assignedToName': resolvedName,
    'updatedBy': member.uid.trim(),
    'updatedAt': Timestamp.fromDate(updatedAtUtc.toUtc()),
    'lastAlertMessage': null,
  };
}

/// Normalizes and deduplicates selected order IDs while preserving display order.
List<String> normalizeOrderIdsForClaim(Iterable<String> orderIds) {
  final seen = <String>{};
  final normalized = <String>[];
  for (final rawId in orderIds) {
    final trimmed = rawId.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      normalized.add(trimmed);
    }
  }
  return List<String>.unmodifiable(normalized);
}

/// Coordinates online-only Firestore Transactions to lock selected `PENDING`
/// orders into `DELIVERING` without double-claiming among family members.
class OrderClaimService {
  OrderClaimService({
    FirebaseFirestore? firestore,
    ClaimConnectivityChecker? checkConnectivity,
    ClaimTransactionExecutor? runTransaction,
    DateTime Function()? clock,
    Duration transactionTimeout = const Duration(seconds: 12),
  }) : _firestore = firestore,
       _checkConnectivity =
           checkConnectivity ?? (() => Connectivity().checkConnectivity()),
       _customRunTransaction = runTransaction,
       _clock = clock ?? DateTime.now,
       _transactionTimeout = transactionTimeout;

  final FirebaseFirestore? _firestore;
  final ClaimConnectivityChecker _checkConnectivity;
  final ClaimTransactionExecutor? _customRunTransaction;
  final DateTime Function() _clock;
  final Duration _transactionTimeout;

  /// Claims [orderIds] for [member] using a Firestore Transaction.
  ///
  /// 1. Validates inputs and checks active network connectivity first. If
  ///    offline, throws [ClaimOrdersException] with code
  ///    `NETWORK_REQUIRED_TO_CLAIM` and message:
  ///    `"Cần có mạng để nhận đơn, tránh giao trùng với người nhà"`.
  /// 2. Runs `FirebaseFirestore.runTransaction()` (all reads strictly before
  ///    all writes): rejects orders whose `status != 'PENDING'` or that are
  ///    expired (`expireAt <= now`), returning conflicts with the claiming
  ///    family member's name, and transitions valid orders to `DELIVERING`.
  Future<ClaimOrdersResult> claimOrdersForDelivery({
    required List<String> orderIds,
    required ClaimingMember member,
  }) async {
    final normalizedUid = member.uid.trim();
    if (normalizedUid.isEmpty) {
      throw const ClaimOrdersException(
        ClaimOrdersErrorCode.unauthenticated,
        'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
    }

    final normalizedIds = normalizeOrderIdsForClaim(orderIds);
    if (normalizedIds.isEmpty) {
      throw const ClaimOrdersException(
        ClaimOrdersErrorCode.emptyOrderSelection,
        'Vui lòng tích chọn ít nhất 1 đơn hoa để bắt đầu giao.',
      );
    }

    final normalizedMember = ClaimingMember(
      uid: normalizedUid,
      displayName: member.displayName.trim().isNotEmpty
          ? member.displayName.trim()
          : 'Người nhà',
    );

    // Mandatory online guard before starting Firestore Transaction.
    final connectivityResults = await _safeCheckConnectivity();
    if (!hasNetworkConnection(connectivityResults)) {
      throw const ClaimOrdersException(
        ClaimOrdersErrorCode.networkRequired,
        kNetworkRequiredToClaimMessage,
      );
    }

    try {
      return await _executeTransaction((tx) async {
        // Fresh timestamp & collections per attempt because Firestore retries
        // the transaction body automatically on concurrent server writes.
        final nowUtc = _clock().toUtc();
        final updateFields = buildClaimOrderUpdateFields(
          member: normalizedMember,
          updatedAtUtc: nowUtc,
        );

        // Phase 1: ALL READS FIRST (Firestore transaction requirement).
        final snapshots = <(String, Map<String, dynamic>?)>[];
        for (final orderId in normalizedIds) {
          final data = await tx.getOrderData(orderId);
          snapshots.add((orderId, data));
        }

        // Phase 2: Classify snapshots into valid claims vs conflicts.
        final claimedOrders = <Order>[];
        final conflicts = <ClaimOrderConflict>[];
        final idsToUpdate = <String>[];

        for (final entry in snapshots) {
          final orderId = entry.$1;
          final rawData = entry.$2;
          if (rawData == null) {
            conflicts.add(
              ClaimOrderConflict(
                orderId: orderId,
                reason: ClaimConflictReason.notFound,
              ),
            );
            continue;
          }

          final Order order;
          try {
            order = Order.fromMap(rawData, id: orderId);
          } catch (_) {
            final fallbackAddress = rawData['addressText'] is String
                ? (rawData['addressText'] as String).trim()
                : null;
            conflicts.add(
              ClaimOrderConflict(
                orderId: orderId,
                reason: ClaimConflictReason.malformed,
                addressText: fallbackAddress,
              ),
            );
            continue;
          }

          if (order.status != OrderStatus.pending) {
            final reason = switch (order.status) {
              OrderStatus.delivering => ClaimConflictReason.alreadyClaimed,
              OrderStatus.delivered => ClaimConflictReason.alreadyDelivered,
              OrderStatus.cancelled => ClaimConflictReason.cancelled,
              OrderStatus.pending => ClaimConflictReason.alreadyClaimed,
            };
            conflicts.add(
              ClaimOrderConflict(
                orderId: order.id,
                reason: reason,
                addressText: order.addressText,
                claimedByUid: order.assignedTo,
                claimedByName: order.assignedToName,
              ),
            );
            continue;
          }

          if (order.isExpiredAt(nowUtc)) {
            conflicts.add(
              ClaimOrderConflict(
                orderId: order.id,
                reason: ClaimConflictReason.expired,
                addressText: order.addressText,
              ),
            );
            continue;
          }

          idsToUpdate.add(order.id);
          claimedOrders.add(
            order.copyWith(
              status: OrderStatus.delivering,
              assignedTo: normalizedMember.uid,
              assignedToName: normalizedMember.displayName,
              updatedBy: normalizedMember.uid,
              updatedAt: nowUtc,
              lastAlertMessage: null,
            ),
          );
        }

        // Phase 3: ALL WRITES AFTER ALL READS.
        for (final orderId in idsToUpdate) {
          tx.updateOrderFields(orderId, updateFields);
        }

        return ClaimOrdersResult(
          claimedOrders: claimedOrders,
          conflicts: conflicts,
        );
      }).timeout(_transactionTimeout);
    } on ClaimOrdersException {
      rethrow;
    } on TimeoutException {
      throw const ClaimOrdersException(
        ClaimOrdersErrorCode.networkRequired,
        kNetworkRequiredToClaimMessage,
      );
    } on FirebaseException catch (error) {
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        throw const ClaimOrdersException(
          ClaimOrdersErrorCode.networkRequired,
          kNetworkRequiredToClaimMessage,
        );
      }
      if (error.code == 'aborted') {
        throw const ClaimOrdersException(
          ClaimOrdersErrorCode.contentionAborted,
          'Có người nhà khác đang thao tác cùng lúc. Vui lòng bấm thử lại.',
        );
      }
      if (error.code == 'permission-denied' ||
          error.code == 'unauthenticated') {
        throw const ClaimOrdersException(
          ClaimOrdersErrorCode.unauthenticated,
          'Tài khoản không có quyền nhận đơn. Vui lòng kiểm tra đăng nhập.',
        );
      }
      throw const ClaimOrdersException(
        ClaimOrdersErrorCode.transactionFailed,
        'Không thể nhận đơn lúc này. Vui lòng kiểm tra mạng và thử lại.',
      );
    } catch (_) {
      throw const ClaimOrdersException(
        ClaimOrdersErrorCode.transactionFailed,
        'Không thể nhận đơn lúc này. Vui lòng kiểm tra mạng và thử lại.',
      );
    }
  }

  Future<List<ConnectivityResult>> _safeCheckConnectivity() async {
    try {
      return await _checkConnectivity();
    } catch (_) {
      return const <ConnectivityResult>[ConnectivityResult.none];
    }
  }

  Future<ClaimOrdersResult> _executeTransaction(
    Future<ClaimOrdersResult> Function(ClaimOrderTransactionHandle tx) body,
  ) {
    final customRunner = _customRunTransaction;
    if (customRunner != null) {
      return customRunner(body);
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    return firestore.runTransaction<ClaimOrdersResult>((transaction) {
      final handle = _FirestoreClaimTransactionHandle(
        firestore: firestore,
        transaction: transaction,
      );
      return body(handle);
    });
  }
}

/// Top-level convenience entrypoint matching `ARCHITECTURE.md` section 4.2.
Future<ClaimOrdersResult> claimOrdersForDelivery({
  required List<String> orderIds,
  required ClaimingMember member,
  FirebaseFirestore? firestore,
  ClaimConnectivityChecker? checkConnectivity,
  ClaimTransactionExecutor? runTransaction,
  DateTime Function()? clock,
}) {
  final service = OrderClaimService(
    firestore: firestore,
    checkConnectivity: checkConnectivity,
    runTransaction: runTransaction,
    clock: clock,
  );
  return service.claimOrdersForDelivery(orderIds: orderIds, member: member);
}
