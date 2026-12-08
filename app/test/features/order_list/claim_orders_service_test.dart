import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/features/order_list/data/claim_orders_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockFirebaseFirestore extends Mock implements FirebaseFirestore {}

// ignore: subtype_of_sealed_class
class _MockCollectionReference extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _MockDocumentReference extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _MockDocumentSnapshot extends Mock
    implements DocumentSnapshot<Map<String, dynamic>> {}

class _MockTransaction extends Mock implements Transaction {}

/// In-memory transactional store that enforces Firestore's strict
/// "all reads before all writes" rule and commits updates atomically.
class _InMemoryOrdersTransactionStore {
  _InMemoryOrdersTransactionStore(Map<String, Map<String, dynamic>> initial)
    : docs = <String, Map<String, dynamic>>{
        for (final entry in initial.entries)
          entry.key: Map<String, dynamic>.from(entry.value),
      };

  final Map<String, Map<String, dynamic>> docs;
  int transactionAttempts = 0;

  Future<ClaimOrdersResult> runTransaction(
    Future<ClaimOrdersResult> Function(ClaimOrderTransactionHandle tx) body, {
    void Function(int attempt)? onAttemptStart,
  }) async {
    transactionAttempts += 1;
    onAttemptStart?.call(transactionAttempts);

    final handle = _StrictInMemoryHandle(docs);
    final result = await body(handle);
    handle.commit();
    return result;
  }
}

class _StrictInMemoryHandle implements ClaimOrderTransactionHandle {
  _StrictInMemoryHandle(this._store);

  final Map<String, Map<String, dynamic>> _store;
  final List<(String, Map<String, dynamic>)> _stagedWrites =
      <(String, Map<String, dynamic>)>[];
  bool _hasWritten = false;

  @override
  Future<Map<String, dynamic>?> getOrderData(String orderId) async {
    if (_hasWritten) {
      throw StateError(
        'Firestore transaction violation: read "$orderId" after write.',
      );
    }
    final data = _store[orderId];
    return data == null ? null : Map<String, dynamic>.from(data);
  }

  @override
  void updateOrderFields(String orderId, Map<String, dynamic> fields) {
    _hasWritten = true;
    _stagedWrites.add((orderId, Map<String, dynamic>.from(fields)));
  }

  void commit() {
    for (final write in _stagedWrites) {
      final existing = _store[write.$1];
      if (existing != null) {
        existing.addAll(write.$2);
      }
    }
  }
}

Map<String, dynamic> _orderDoc({
  required String id,
  OrderStatus status = OrderStatus.pending,
  String addressText = '23 Trần Phú, Nha Trang',
  String? assignedTo,
  String? assignedToName,
  DateTime? createdAt,
  DateTime? expireAt,
}) {
  final created = (createdAt ?? DateTime.utc(2026, 12, 8, 8, 0)).toUtc();
  final order = Order(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    assignedTo: assignedTo,
    assignedToName: assignedToName,
    status: status,
    flowerType: FlowerType.wreath,
    addressText: addressText,
    deliveryTimeMode: DeliveryTimeMode.in15m,
    scheduledAt: created.add(const Duration(minutes: 15)),
    paymentStatus: PaymentStatus.unpaid,
    codAmount: 800000,
    createdAt: created,
    updatedAt: created,
    expireAt: expireAt ?? Order.calculateExpireAt(created),
  );
  return order.toFirestore();
}

void main() {
  const memberBo = ClaimingMember(uid: 'uid-bo', displayName: 'Bố');
  const memberAnh = ClaimingMember(uid: 'uid-anh', displayName: 'Anh');
  final now = DateTime.utc(2026, 12, 8, 9, 0);

  group('OrderClaimService.claimOrdersForDelivery', () {
    test(
      'blocks immediately when offline with NETWORK_REQUIRED_TO_CLAIM and exact message',
      () async {
        var transactionCalled = false;
        final service = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.none,
          ],
          runTransaction: (body) async {
            transactionCalled = true;
            throw StateError('Should never run when offline');
          },
          clock: () => now,
        );

        await expectLater(
          () => service.claimOrdersForDelivery(
            orderIds: const <String>['ord-1'],
            member: memberBo,
          ),
          throwsA(
            isA<ClaimOrdersException>()
                .having((e) => e.code, 'code', ClaimOrdersErrorCode.networkRequired)
                .having(
                  (e) => e.codeString,
                  'codeString',
                  kNetworkRequiredToClaimCode,
                )
                .having(
                  (e) => e.message,
                  'message',
                  'Cần có mạng để nhận đơn, tránh giao trùng với người nhà',
                ),
          ),
        );
        expect(transactionCalled, isFalse);
      },
    );

    test(
      'translates Firestore unavailable error during transaction into NETWORK_REQUIRED_TO_CLAIM',
      () async {
        final service = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.mobile,
          ],
          runTransaction: (body) async {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'unavailable',
              message: 'No upstream network',
            );
          },
          clock: () => now,
        );

        await expectLater(
          () => service.claimOrdersForDelivery(
            orderIds: const <String>['ord-1'],
            member: memberBo,
          ),
          throwsA(
            isA<ClaimOrdersException>()
                .having((e) => e.code, 'code', ClaimOrdersErrorCode.networkRequired)
                .having((e) => e.message, 'message', kNetworkRequiredToClaimMessage),
          ),
        );
      },
    );

    test(
      'reads all orders before writing and locks valid PENDING orders to DELIVERING',
      () async {
        final store = _InMemoryOrdersTransactionStore(<String, Map<String, dynamic>>{
          'ord-1': _orderDoc(id: 'ord-1', addressText: '23 Trần Phú'),
          'ord-2': _orderDoc(id: 'ord-2', addressText: '15 Lê Thánh Tôn'),
        });

        final service = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          runTransaction: store.runTransaction,
          clock: () => now,
        );

        final result = await service.claimOrdersForDelivery(
          orderIds: const <String>['ord-1', 'ord-2', 'ord-1', '  '],
          member: memberBo,
        );

        expect(result.isFullSuccess, isTrue);
        expect(result.claimedOrderIds, <String>['ord-1', 'ord-2']);
        expect(result.conflicts, isEmpty);

        // Verify Firestore document payloads satisfy firestore.rules & schema.
        for (final id in <String>['ord-1', 'ord-2']) {
          expect(store.docs[id]!['status'], 'DELIVERING');
          expect(store.docs[id]!['assignedTo'], 'uid-bo');
          expect(store.docs[id]!['assignedToName'], 'Bố');
          expect(store.docs[id]!['updatedBy'], 'uid-bo');
          expect(
            (store.docs[id]!['updatedAt'] as Timestamp).toDate().toUtc(),
            now,
          );
        }
      },
    );

    test(
      'rejects orders already claimed by another family member and reports their exact name',
      () async {
        final store = _InMemoryOrdersTransactionStore(<String, Map<String, dynamic>>{
          'ord-1': _orderDoc(id: 'ord-1', addressText: '23 Trần Phú'),
          'ord-2': _orderDoc(id: 'ord-2', addressText: '15 Lê Thánh Tôn'),
        });

        final service = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          runTransaction: store.runTransaction,
          clock: () => now,
        );

        // Shipper 1 ("Bố") wins ord-1.
        final firstResult = await service.claimOrdersForDelivery(
          orderIds: const <String>['ord-1'],
          member: memberBo,
        );
        expect(firstResult.isFullSuccess, isTrue);

        // Shipper 2 ("Anh") tries to claim both ord-1 and ord-2.
        final secondResult = await service.claimOrdersForDelivery(
          orderIds: const <String>['ord-1', 'ord-2'],
          member: memberAnh,
        );

        expect(secondResult.isPartialSuccess, isTrue);
        expect(secondResult.claimedOrderIds, <String>['ord-2']);
        expect(secondResult.alreadyClaimedIds, <String>['ord-1']);
        expect(secondResult.conflicts.single.claimedByName, 'Bố');
        expect(secondResult.conflicts.single.claimedByUid, 'uid-bo');

        final message = secondResult.buildConflictMessage(
          currentMemberUid: memberAnh.uid,
        );
        expect(message, contains('Đã nhận 1 đơn'));
        expect(message, contains('23 Trần Phú'));
        expect(message, contains('đã được Bố nhận'));

        // Verify ord-1 stayed assigned to Bố while ord-2 is assigned to Anh.
        expect(store.docs['ord-1']!['assignedTo'], 'uid-bo');
        expect(store.docs['ord-2']!['assignedTo'], 'uid-anh');
      },
    );

    test(
      'distinguishes cancelled, delivered, expired, and missing orders in conflicts',
      () async {
        final expiredCreated = DateTime.utc(2026, 11, 1, 8, 0);
        final store = _InMemoryOrdersTransactionStore(<String, Map<String, dynamic>>{
          'ord-cancelled': _orderDoc(
            id: 'ord-cancelled',
            status: OrderStatus.cancelled,
            addressText: '10 Hùng Vương',
          ),
          'ord-delivered': _orderDoc(
            id: 'ord-delivered',
            status: OrderStatus.delivered,
            addressText: '12 Nguyễn Thiện Thuật',
          ),
          'ord-expired': _orderDoc(
            id: 'ord-expired',
            status: OrderStatus.pending,
            addressText: '99 Quang Trung',
            createdAt: expiredCreated,
            expireAt: Order.calculateExpireAt(expiredCreated),
          ),
        });

        final service = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.mobile,
          ],
          runTransaction: store.runTransaction,
          clock: () => now,
        );

        final result = await service.claimOrdersForDelivery(
          orderIds: const <String>[
            'ord-cancelled',
            'ord-delivered',
            'ord-expired',
            'ord-missing',
          ],
          member: memberBo,
        );

        expect(result.isTotalConflict, isTrue);
        expect(result.claimedOrders, isEmpty);
        expect(result.conflicts.map((c) => c.reason).toList(), <ClaimConflictReason>[
          ClaimConflictReason.cancelled,
          ClaimConflictReason.alreadyDelivered,
          ClaimConflictReason.expired,
          ClaimConflictReason.notFound,
        ]);

        final message = result.buildConflictMessage(currentMemberUid: memberBo.uid);
        expect(message, contains('đã bị hủy'));
        expect(message, contains('đã giao xong'));
        expect(message, contains('đã quá hạn 15 ngày'));
        expect(message, contains('không còn tồn tại'));
      },
    );

    test(
      'remains idempotent across Firestore optimistic-concurrency retries',
      () async {
        final store = _InMemoryOrdersTransactionStore(<String, Map<String, dynamic>>{
          'ord-1': _orderDoc(id: 'ord-1', addressText: '23 Trần Phú'),
          'ord-2': _orderDoc(id: 'ord-2', addressText: '15 Lê Thánh Tôn'),
        });

        var attempts = 0;
        final service = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          runTransaction: (body) async {
            attempts += 1;
            // Attempt 1 runs, then simulates contention before commit:
            // "Mẹ" claims ord-1 on server, forcing Firestore to retry attempt 2.
            final firstHandle = _StrictInMemoryHandle(store.docs);
            await body(firstHandle); // discard uncommitted attempt 1
            store.docs['ord-1']!['status'] = 'DELIVERING';
            store.docs['ord-1']!['assignedTo'] = 'uid-me';
            store.docs['ord-1']!['assignedToName'] = 'Mẹ';

            attempts += 1;
            final retryHandle = _StrictInMemoryHandle(store.docs);
            final retryResult = await body(retryHandle);
            retryHandle.commit();
            return retryResult;
          },
          clock: () => now,
        );

        final result = await service.claimOrdersForDelivery(
          orderIds: const <String>['ord-1', 'ord-2'],
          member: memberAnh,
        );

        expect(attempts, 2);
        expect(result.claimedOrderIds, <String>['ord-2']);
        expect(result.alreadyClaimedIds, <String>['ord-1']);
        expect(result.conflicts.single.claimedByName, 'Mẹ');
      },
    );

    test(
      'executes directly against FirebaseFirestore.runTransaction when no custom runner is set',
      () async {
        final mockFirestore = _MockFirebaseFirestore();
        final mockCollection = _MockCollectionReference();
        final mockDocRef = _MockDocumentReference();
        final mockSnapshot = _MockDocumentSnapshot();
        final mockTx = _MockTransaction();

        when(
          () => mockFirestore.collection(FirestoreCollections.orders),
        ).thenReturn(mockCollection);
        when(() => mockCollection.doc('ord-1')).thenReturn(mockDocRef);
        when(() => mockSnapshot.exists).thenReturn(true);
        when(
          () => mockSnapshot.data(),
        ).thenReturn(_orderDoc(id: 'ord-1', addressText: '23 Trần Phú'));
        when(
          () => mockTx.get<Map<String, dynamic>>(mockDocRef),
        ).thenAnswer((_) async => mockSnapshot);
        when(() => mockTx.update(mockDocRef, any())).thenReturn(mockTx);
        when(
          () => mockFirestore.runTransaction<ClaimOrdersResult>(any()),
        ).thenAnswer((invocation) {
          final handler =
              invocation.positionalArguments.first as TransactionHandler<ClaimOrdersResult>;
          return handler(mockTx);
        });

        final result = await claimOrdersForDelivery(
          orderIds: const <String>['ord-1'],
          member: memberBo,
          firestore: mockFirestore,
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          clock: () => now,
        );

        expect(result.isFullSuccess, isTrue);
        expect(result.claimedOrderIds, <String>['ord-1']);
        verify(
          () => mockFirestore.runTransaction<ClaimOrdersResult>(any()),
        ).called(1);
        verify(
          () => mockTx.update(mockDocRef, <String, dynamic>{
            'status': 'DELIVERING',
            'assignedTo': 'uid-bo',
            'assignedToName': 'Bố',
            'updatedBy': 'uid-bo',
            'updatedAt': Timestamp.fromDate(now),
            'lastAlertMessage': null,
          }),
        ).called(1);
      },
    );

    test(
      'maps transaction timeout and Firestore aborted contention to clear error codes',
      () async {
        final slowService = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          transactionTimeout: const Duration(milliseconds: 30),
          runTransaction: (body) =>
              Completer<ClaimOrdersResult>().future, // hangs forever
          clock: () => now,
        );

        await expectLater(
          () => slowService.claimOrdersForDelivery(
            orderIds: const <String>['ord-1'],
            member: memberBo,
          ),
          throwsA(
            isA<ClaimOrdersException>()
                .having((e) => e.code, 'code', ClaimOrdersErrorCode.networkRequired)
                .having((e) => e.message, 'message', kNetworkRequiredToClaimMessage),
          ),
        );

        final abortedService = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          runTransaction: (body) async {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'aborted',
              message: 'Transaction aborted due to contention',
            );
          },
          clock: () => now,
        );

        await expectLater(
          () => abortedService.claimOrdersForDelivery(
            orderIds: const <String>['ord-1'],
            member: memberBo,
          ),
          throwsA(
            isA<ClaimOrdersException>()
                .having(
                  (e) => e.code,
                  'code',
                  ClaimOrdersErrorCode.contentionAborted,
                )
                .having(
                  (e) => e.message,
                  'message',
                  contains('thao tác cùng lúc'),
                ),
          ),
        );
      },
    );

    test('validates empty selection and unauthenticated member', () async {
      final service = OrderClaimService(
        checkConnectivity: () async => const <ConnectivityResult>[
          ConnectivityResult.wifi,
        ],
      );

      await expectLater(
        () => service.claimOrdersForDelivery(
          orderIds: const <String>[],
          member: memberBo,
        ),
        throwsA(
          isA<ClaimOrdersException>().having(
            (e) => e.code,
            'code',
            ClaimOrdersErrorCode.emptyOrderSelection,
          ),
        ),
      );

      await expectLater(
        () => service.claimOrdersForDelivery(
          orderIds: const <String>['ord-1'],
          member: const ClaimingMember(uid: '   ', displayName: 'Bố'),
        ),
        throwsA(
          isA<ClaimOrdersException>().having(
            (e) => e.code,
            'code',
            ClaimOrdersErrorCode.unauthenticated,
          ),
        ),
      );
    });
  });
}
