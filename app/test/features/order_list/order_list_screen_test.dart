import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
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
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
          codAmount: 800000,
        );
        final order2 = _pendingOrder(
          id: 'ord-2',
          flowerType: FlowerType.bouquet,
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
        expect(find.byType(CachedNetworkImage), findsOneWidget);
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
  });
}
