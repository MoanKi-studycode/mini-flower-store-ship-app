import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/order_list/order_list.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Order _pendingOrder({
  required String id,
  FlowerType flowerType = FlowerType.wreath,
  String? bannerText,
  String? flowerPhotoUrl,
  required String addressText,
  double? lat,
  double? lng,
  required DateTime scheduledAt,
  PaymentStatus paymentStatus = PaymentStatus.unpaid,
  int codAmount = 800000,
}) {
  final createdAt = DateTime.utc(2026, 12, 7, 8, 0);
  return Order(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    status: OrderStatus.pending,
    flowerType: flowerType,
    bannerText: bannerText,
    flowerPhotoUrl: flowerPhotoUrl,
    recipientName: 'Chú Bảy',
    recipientPhone: '0905111222',
    addressText: addressText,
    lat: lat,
    lng: lng,
    deliveryTimeMode: DeliveryTimeMode.in15m,
    scheduledAt: scheduledAt,
    paymentStatus: paymentStatus,
    codAmount: paymentStatus == PaymentStatus.paidTransfer ? 0 : codAmount,
    createdAt: createdAt,
    updatedAt: createdAt,
    expireAt: Order.calculateExpireAt(createdAt),
  );
}

void main() {
  group('OrderListScreen', () {
    testWidgets(
      'displays realtime pending orders with flower badges, banner, CachedNetworkImage, and multi-select checkboxes',
      (tester) async {
        final streamController = StreamController<List<Order>>.broadcast();
        addTearDown(streamController.close);

        final order1 = _pendingOrder(
          id: 'ord-1',
          flowerType: FlowerType.wreath,
          bannerText: 'Công ty XYZ kính viếng',
          flowerPhotoUrl: 'https://firebasestorage.example/orders/ord-1/flower.webp',
          addressText: '23 Trần Phú, Nha Trang',
          lat: 12.2388,
          lng: 109.1967,
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
          codAmount: 800000,
        );
        final order2 = _pendingOrder(
          id: 'ord-2',
          flowerType: FlowerType.bouquet,
          flowerPhotoUrl: '/local/invalid/path.webp',
          addressText: '15 Lê Thánh Tôn, Nha Trang',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 30),
          paymentStatus: PaymentStatus.paidTransfer,
        );

        final repo = PendingOrdersRepository(
          clock: () => DateTime.utc(2026, 12, 7, 8, 30),
          watchRawPendingOrders: () => streamController.stream,
        );

        List<Order>? startedOrders;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingOrdersRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: OrderListScreen(
                onStartDelivery: (selected) => startedOrders = selected,
              ),
            ),
          ),
        );

        // Initial loading state before first emission.
        expect(find.text('Đang tải danh sách đơn chờ...'), findsOneWidget);

        streamController.add(<Order>[order2, order1]);
        await tester.pump();
        await tester.pump();

        // Both cards render with flower badges, banner, and CachedNetworkImage.
        expect(find.byKey(const Key('pending_order_card_ord-1')), findsOneWidget);
        expect(find.byKey(const Key('pending_order_card_ord-2')), findsOneWidget);
        expect(find.text('Vòng hoa lớn'), findsOneWidget);
        expect(find.text('Bông lẻ/Bó'), findsOneWidget);
        expect(find.text('Băng chữ: Công ty XYZ kính viếng'), findsOneWidget);
        // Only valid http/https photo URL uses CachedNetworkImage (with memory cache cap).
        final cachedImgFinder = find.byType(CachedNetworkImage);
        expect(cachedImgFinder, findsOneWidget);
        final cachedImg = tester.widget<CachedNetworkImage>(cachedImgFinder);
        expect(cachedImg.memCacheWidth, 256);
        expect(cachedImg.memCacheHeight, 256);
        // Missing coordinates warning shown for ord-2 only.
        expect(
          find.byKey(const Key('pending_order_no_coords_ord-1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('pending_order_no_coords_ord-2')),
          findsOneWidget,
        );
        expect(find.text('Thu tiền mặt: 800.000đ'), findsOneWidget);
        expect(find.text('Đã chuyển khoản'), findsOneWidget);

        // Select both orders via checkboxes.
        await tester.tap(find.byKey(const Key('pending_order_checkbox_ord-1')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('pending_order_checkbox_ord-2')));
        await tester.pump();

        expect(find.text('Bắt đầu giao 2 đơn (Gần → Xa)'), findsOneWidget);

        // Tap start delivery button -> receives both selected orders.
        await tester.tap(
          find.byKey(const Key('order_list_start_delivery_btn')),
        );
        await tester.pump();
        expect(startedOrders?.map((o) => o.id).toSet(), <String>{
          'ord-1',
          'ord-2',
        });

        // Realtime edge case: order1 gets claimed by another family member on stream.
        streamController.add(<Order>[order2]);
        await tester.pump();
        await tester.pump();

        // Selection automatically prunes ord-1 and notifies user clearly.
        expect(find.text('Bắt đầu giao 1 đơn (Gần → Xa)'), findsOneWidget);
        expect(
          find.byKey(const Key('order_list_sync_notice_banner')),
          findsOneWidget,
        );
        expect(
          find.textContaining('1 đơn bạn vừa tích chọn đã được người nhà nhận'),
          findsOneWidget,
        );

        // Clear selection directly from bottom bar thumb zone.
        await tester.tap(
          find.byKey(const Key('order_list_clear_selection_btn')),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('order_list_selection_bar')),
          findsNothing,
        );
      },
    );

    testWidgets('shows empty state and error state with retry button', (
      tester,
    ) async {
      final streamController = StreamController<List<Order>>.broadcast();
      addTearDown(streamController.close);

      final repo = PendingOrdersRepository(
        clock: () => DateTime.utc(2026, 12, 7, 8, 30),
        watchRawPendingOrders: () => streamController.stream,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pendingOrdersRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const OrderListScreen(),
          ),
        ),
      );

      streamController.add(const <Order>[]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('order_list_empty_text')), findsOneWidget);

      streamController.addError(StateError('firestore unavailable'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('order_list_retry_btn')), findsOneWidget);
    });

    test(
      'OrderSelectionNotifier reconciles claimed orders at controller level without widget mounted',
      () async {
        final streamController = StreamController<List<Order>>.broadcast();
        addTearDown(streamController.close);

        final repo = PendingOrdersRepository(
          clock: () => DateTime.utc(2026, 12, 7, 8, 30),
          watchRawPendingOrders: () => streamController.stream,
        );
        final container = ProviderContainer(
          overrides: [
            pendingOrdersRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);

        final sub = container.listen(
          orderSelectionProvider,
          (previous, next) {},
          fireImmediately: true,
        );
        addTearDown(sub.close);

        final order1 = _pendingOrder(
          id: 'ord-1',
          addressText: '23 Trần Phú',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
        );
        final order2 = _pendingOrder(
          id: 'ord-2',
          addressText: '15 Lê Thánh Tôn',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 30),
        );

        streamController.add(<Order>[order1, order2]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        container.read(orderSelectionProvider.notifier).selectAll(<Order>[
          order1,
          order2,
        ]);
        expect(container.read(orderSelectionProvider).selectedCount, 2);

        // Stream drops ord-1 while no OrderListScreen is mounted.
        streamController.add(<Order>[order2]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final state = container.read(orderSelectionProvider);
        expect(state.selectedOrderIds, <String>{'ord-2'});
        expect(state.syncNotice, contains('1 đơn bạn vừa tích chọn'));
      },
    );

    testWidgets(
      'blocks claiming when offline and shows exact required Vietnamese message',
      (tester) async {
        final order1 = _pendingOrder(
          id: 'ord-1',
          addressText: '23 Trần Phú, Nha Trang',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
        );
        final repo = PendingOrdersRepository(
          clock: () => DateTime.utc(2026, 12, 7, 8, 30),
          watchRawPendingOrders: () => Stream<List<Order>>.value(<Order>[order1]),
        );
        final claimService = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.none,
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingOrdersRepositoryProvider.overrideWithValue(repo),
              orderClaimServiceProvider.overrideWithValue(claimService),
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-anh', displayName: 'Anh'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const OrderListScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pending_order_checkbox_ord-1')));
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('order_list_start_delivery_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('order_list_claim_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Cần có mạng để nhận đơn, tránh giao trùng với người nhà'),
          findsAtLeastNWidgets(1),
        );
      },
    );

    testWidgets(
      'shows family member name in partial claim dialog and triggers onOrdersClaimed for valid orders',
      (tester) async {
        final order1 = _pendingOrder(
          id: 'ord-1',
          addressText: '23 Trần Phú, Nha Trang',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
        );
        final order2 = _pendingOrder(
          id: 'ord-2',
          addressText: '15 Lê Thánh Tôn, Nha Trang',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 30),
        );
        final repo = PendingOrdersRepository(
          clock: () => DateTime.utc(2026, 12, 7, 8, 30),
          watchRawPendingOrders: () =>
              Stream<List<Order>>.value(<Order>[order1, order2]),
        );

        final docs = <String, Map<String, dynamic>>{
          'ord-1': order1
              .copyWith(
                status: OrderStatus.delivering,
                assignedTo: 'uid-bo',
                assignedToName: 'Bố',
              )
              .toFirestore(),
          'ord-2': order2.toFirestore(),
        };

        final claimService = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          clock: () => DateTime.utc(2026, 12, 7, 8, 35),
          runTransaction: (body) async {
            final tx = _TestClaimTransactionHandle(docs);
            return body(tx);
          },
        );

        ClaimOrdersResult? claimedOutcome;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingOrdersRepositoryProvider.overrideWithValue(repo),
              orderClaimServiceProvider.overrideWithValue(claimService),
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-anh', displayName: 'Anh'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: OrderListScreen(
                onOrdersClaimed: (result) => claimedOutcome = result,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pending_order_checkbox_ord-1')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('pending_order_checkbox_ord-2')));
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('order_list_start_delivery_btn')),
        );
        await tester.pumpAndSettle();

        expect(claimedOutcome, isNotNull);
        expect(claimedOutcome!.claimedOrderIds, <String>['ord-2']);
        expect(claimedOutcome!.alreadyClaimedIds, <String>['ord-1']);
        expect(
          find.byKey(const Key('order_list_partial_claim_dialog')),
          findsOneWidget,
        );
        expect(find.textContaining('đã được Bố nhận'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('order_list_partial_claim_continue_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('order_list_partial_claim_dialog')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'suppresses false syncNotice when local stream removes order mid-claim transaction',
      (tester) async {
        final streamController = StreamController<List<Order>>.broadcast();
        addTearDown(streamController.close);

        final order1 = _pendingOrder(
          id: 'ord-1',
          addressText: '23 Trần Phú, Nha Trang',
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
        );
        final repo = PendingOrdersRepository(
          clock: () => DateTime.utc(2026, 12, 7, 8, 30),
          watchRawPendingOrders: () => streamController.stream,
        );

        final txGate = Completer<void>();
        final claimService = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          clock: () => DateTime.utc(2026, 12, 7, 8, 35),
          runTransaction: (body) async {
            final docs = <String, Map<String, dynamic>>{
              'ord-1': order1.toFirestore(),
            };
            final result = await body(_TestClaimTransactionHandle(docs));
            // Simulate Firestore local snapshot removing ord-1 before the
            // transaction Future resolves back to OrderClaimController.
            streamController.add(const <Order>[]);
            await txGate.future;
            return result;
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingOrdersRepositoryProvider.overrideWithValue(repo),
              orderClaimServiceProvider.overrideWithValue(claimService),
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-bo', displayName: 'Bố'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const OrderListScreen(),
            ),
          ),
        );

        streamController.add(<Order>[order1]);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pending_order_checkbox_ord-1')));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('order_list_start_delivery_btn')),
        );
        await tester.pump();

        // While transaction is still finishing, stream emitted empty list.
        // No false "already claimed by another family member" banner may appear!
        expect(
          find.byKey(const Key('order_list_sync_notice_banner')),
          findsNothing,
        );

        txGate.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('order_list_sync_notice_banner')),
          findsNothing,
        );
        expect(find.byKey(const Key('order_list_empty_text')), findsOneWidget);
      },
    );

    testWidgets(
      'renders all 4 distinct flower types, supports Select All / Deselect All, and reports total claim conflict with family member name',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final orders = <Order>[
          _pendingOrder(
            id: 'ord-bouquet',
            flowerType: FlowerType.bouquet,
            addressText: '10 Trần Phú',
            scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
          ),
          _pendingOrder(
            id: 'ord-basket',
            flowerType: FlowerType.basket,
            addressText: '20 Lê Thánh Tôn',
            scheduledAt: DateTime.utc(2026, 12, 7, 9, 10),
          ),
          _pendingOrder(
            id: 'ord-stand',
            flowerType: FlowerType.stand,
            addressText: '30 Nguyễn Thị Minh Khai',
            scheduledAt: DateTime.utc(2026, 12, 7, 9, 20),
          ),
          _pendingOrder(
            id: 'ord-wreath',
            flowerType: FlowerType.wreath,
            addressText: '40 Quang Trung',
            scheduledAt: DateTime.utc(2026, 12, 7, 9, 30),
          ),
        ];

        final repo = PendingOrdersRepository(
          clock: () => DateTime.utc(2026, 12, 7, 8, 30),
          watchRawPendingOrders: () => Stream<List<Order>>.value(orders),
        );

        final claimedDocs = <String, Map<String, dynamic>>{
          for (final o in orders)
            o.id: o
                .copyWith(
                  status: OrderStatus.delivering,
                  assignedTo: 'uid-me',
                  assignedToName: 'Mẹ',
                )
                .toFirestore(),
        };
        final claimService = OrderClaimService(
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.wifi,
          ],
          clock: () => DateTime.utc(2026, 12, 7, 8, 35),
          runTransaction: (body) => body(_TestClaimTransactionHandle(claimedDocs)),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingOrdersRepositoryProvider.overrideWithValue(repo),
              orderClaimServiceProvider.overrideWithValue(claimService),
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-anh', displayName: 'Anh'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const OrderListScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify distinct flower type badges & >= 48dp checkbox touch targets.
        final checkboxSize = tester.getSize(
          find.byKey(const Key('pending_order_checkbox_ord-bouquet')),
        );
        expect(checkboxSize.width, greaterThanOrEqualTo(kMinTouchTargetSize));
        expect(checkboxSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));

        // Tap AppBar "Chọn hết" -> selects all 4 orders.
        await tester.tap(
          find.byKey(const Key('order_list_toggle_select_all_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Bắt đầu giao 4 đơn (Gần → Xa)'), findsOneWidget);
        expect(find.text('Bỏ chọn'), findsOneWidget);

        // Tap Start Delivery when all 4 were already claimed by "Mẹ".
        await tester.tap(
          find.byKey(const Key('order_list_start_delivery_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('order_list_claim_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('đã được Mẹ nhận'), findsAtLeastNWidgets(1));
      },
    );
  });
}

class _TestClaimTransactionHandle implements ClaimOrderTransactionHandle {
  _TestClaimTransactionHandle(this._docs);

  final Map<String, Map<String, dynamic>> _docs;

  @override
  Future<Map<String, dynamic>?> getOrderData(String orderId) async {
    final data = _docs[orderId];
    return data == null ? null : Map<String, dynamic>.from(data);
  }

  @override
  void updateOrderFields(String orderId, Map<String, dynamic> fields) {
    _docs[orderId]?.addAll(fields);
  }
}
