import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/create_order.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Order _sampleOrder({
  String id = 'ord-edit-1',
  OrderStatus status = OrderStatus.delivering,
  String? assignedTo = 'uid-bo',
  String? assignedToName = 'Bố',
  String? bannerText = 'Công ty ABC chúc mừng',
  String addressText = '23 Trần Phú, Nha Trang',
  String? note = 'Gọi trước 5 phút',
  String? cancelReason,
}) {
  final createdAt = DateTime.utc(2026, 12, 7, 8, 0);
  return Order(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    updatedBy: 'uid-tin',
    assignedTo: assignedTo,
    assignedToName: assignedToName,
    status: status,
    flowerType: FlowerType.wreath,
    bannerText: bannerText,
    addressText: addressText,
    lat: 12.2388,
    lng: 109.1967,
    coordSource: CoordSource.zaloLink,
    deliveryTimeMode: DeliveryTimeMode.in30m,
    scheduledAt: createdAt.add(const Duration(minutes: 30)),
    paymentStatus: PaymentStatus.unpaid,
    codAmount: 800000,
    note: note,
    cancelReason: cancelReason,
    createdAt: createdAt,
    updatedAt: createdAt,
    expireAt: Order.calculateExpireAt(createdAt),
  );
}

void main() {
  group('CreateOrderRepository Edit & Cancel', () {
    test(
      'updates bannerText, addressText, scheduledAt, note on DELIVERING order and stamps updatedBy/updatedAt',
      () async {
        final existing = _sampleOrder(status: OrderStatus.delivering);
        final updateTime = DateTime.utc(2026, 12, 7, 8, 20);
        final newScheduled = DateTime.utc(2026, 12, 7, 9, 0);
        String? updatedOrderId;
        Map<String, dynamic>? sentFields;

        final repo = CreateOrderRepository(
          clock: () => updateTime,
          fetchOrder: (id) async => id == existing.id ? existing : null,
          updateOrderFields: (id, fields) async {
            updatedOrderId = id;
            sentFields = fields;
          },
        );

        final updated = await repo.updateOrder(
          patch: EditOrderPatch(
            orderId: existing.id,
            bannerText: 'Công ty XYZ kính viếng',
            addressText: '45 Lê Thánh Tôn, Nha Trang',
            scheduledAt: newScheduled,
            note: 'Giao cổng bên hông',
          ),
          updatedByUid: 'uid-tin',
        );

        expect(updatedOrderId, existing.id);
        expect(sentFields, isNotNull);
        expect(sentFields!['bannerText'], 'Công ty XYZ kính viếng');
        expect(sentFields!['addressText'], '45 Lê Thánh Tôn, Nha Trang');
        expect(sentFields!['scheduledAt'], Timestamp.fromDate(newScheduled));
        expect(sentFields!['note'], 'Giao cổng bên hông');
        expect(sentFields!['updatedBy'], 'uid-tin');
        expect(sentFields!['updatedAt'], Timestamp.fromDate(updateTime));

        // Must never mutate immutable fields or clear assignedTo.
        expect(sentFields!.containsKey('createdAt'), isFalse);
        expect(sentFields!.containsKey('createdBy'), isFalse);
        expect(sentFields!.containsKey('expireAt'), isFalse);
        expect(sentFields!.containsKey('assignedTo'), isFalse);

        expect(updated.status, OrderStatus.delivering);
        expect(updated.assignedTo, 'uid-bo');
        expect(updated.bannerText, 'Công ty XYZ kính viếng');
        expect(updated.updatedBy, 'uid-tin');
        expect(updated.updatedAt, updateTime);
      },
    );

    test(
      'cancels DELIVERING order with mandatory cancelReason and stamps updatedBy/updatedAt',
      () async {
        final existing = _sampleOrder(status: OrderStatus.delivering);
        final cancelTime = DateTime.utc(2026, 12, 7, 8, 25);
        Map<String, dynamic>? sentFields;

        final repo = CreateOrderRepository(
          clock: () => cancelTime,
          fetchOrder: (_) async => existing,
          updateOrderFields: (_, fields) async => sentFields = fields,
        );

        final cancelled = await repo.cancelOrder(
          orderId: existing.id,
          cancelReason: '  Khách báo hủy gấp  ',
          updatedByUid: 'uid-tin',
        );

        expect(sentFields, <String, dynamic>{
          'status': 'CANCELLED',
          'cancelReason': 'Khách báo hủy gấp',
          'updatedBy': 'uid-tin',
          'updatedAt': Timestamp.fromDate(cancelTime),
        });
        expect(cancelled.status, OrderStatus.cancelled);
        expect(cancelled.cancelReason, 'Khách báo hủy gấp');
        expect(cancelled.assignedTo, 'uid-bo');
      },
    );

    test('blocks editing or cancelling DELIVERED and CANCELLED orders', () async {
      final delivered = _sampleOrder(status: OrderStatus.delivered);
      final cancelled = _sampleOrder(
        id: 'ord-cancelled',
        status: OrderStatus.cancelled,
        cancelReason: 'Khách đổi ý',
      );
      var updateCalled = false;

      final repo = CreateOrderRepository(
        fetchOrder: (id) async => id == delivered.id ? delivered : cancelled,
        updateOrderFields: (id, fields) async => updateCalled = true,
      );

      await expectLater(
        () => repo.updateOrder(
          patch: EditOrderPatch(
            orderId: delivered.id,
            bannerText: 'Sửa thử',
            addressText: delivered.addressText,
            scheduledAt: delivered.scheduledAt,
            note: delivered.note,
          ),
          updatedByUid: 'uid-tin',
        ),
        throwsA(
          isA<CreateOrderException>().having(
            (e) => e.code,
            'code',
            CreateOrderErrorCode.orderAlreadyDelivered,
          ),
        ),
      );

      await expectLater(
        () => repo.cancelOrder(
          orderId: delivered.id,
          cancelReason: 'Hủy muộn',
          updatedByUid: 'uid-tin',
        ),
        throwsA(
          isA<CreateOrderException>().having(
            (e) => e.code,
            'code',
            CreateOrderErrorCode.orderAlreadyDelivered,
          ),
        ),
      );

      await expectLater(
        () => repo.cancelOrder(
          orderId: cancelled.id,
          cancelReason: 'Hủy lần 2',
          updatedByUid: 'uid-tin',
        ),
        throwsA(
          isA<CreateOrderException>().having(
            (e) => e.code,
            'code',
            CreateOrderErrorCode.orderAlreadyCancelled,
          ),
        ),
      );

      expect(updateCalled, isFalse);
    });

    test('rejects blank cancelReason before hitting Firestore', () async {
      var fetchCalled = false;
      final repo = CreateOrderRepository(
        fetchOrder: (_) async {
          fetchCalled = true;
          return _sampleOrder();
        },
        updateOrderFields: (id, fields) async {},
      );

      await expectLater(
        () => repo.cancelOrder(
          orderId: 'ord-edit-1',
          cancelReason: '   ',
          updatedByUid: 'uid-tin',
        ),
        throwsA(
          isA<CreateOrderException>().having(
            (e) => e.code,
            'code',
            CreateOrderErrorCode.cancelReasonRequired,
          ),
        ),
      );
      expect(fetchCalled, isFalse);
    });
  });

  group('CreateOrderScreen Edit & Cancel UI', () {
    testWidgets(
      'hydrates DELIVERING order, warns about red alert, saves edits, and cancels with mandatory reason',
      (tester) async {
        final existing = _sampleOrder(status: OrderStatus.delivering);
        final updateCalls = <Map<String, dynamic>>[];

        final repo = CreateOrderRepository(
          fetchOrder: (id) async => id == existing.id ? existing : null,
          updateOrderFields: (_, fields) async => updateCalls.add(fields),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentOrderAuthorProvider.overrideWithValue(
                const OrderAuthor(uid: 'uid-tin', displayName: 'Tín'),
              ),
              createOrderRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CreateOrderScreen(orderId: existing.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Shows DELIVERING red alert warning & hydrated fields.
        expect(find.text('Sửa đơn hoa'), findsOneWidget);
        expect(
          find.byKey(const Key('edit_order_delivering_warning')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('create_order_banner_field')),
              )
              .controller
              ?.text,
          'Công ty ABC chúc mừng',
        );

        // Edit bannerText & save -> preserves original scheduledAt when time untouched.
        await tester.enterText(
          find.byKey(const Key('create_order_banner_field')),
          'Gia đình chú Bảy kính viếng',
        );
        final saveBtn = find.byKey(const Key('create_order_submit_button'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(updateCalls, hasLength(1));
        expect(updateCalls.first['bannerText'], 'Gia đình chú Bảy kính viếng');
        expect(
          updateCalls.first['scheduledAt'],
          Timestamp.fromDate(existing.scheduledAt.toUtc()),
        );
        expect(updateCalls.first['updatedBy'], 'uid-tin');

        // Dismiss floating SnackBar and scroll down to the Cancel button.
        ScaffoldMessenger.of(
          tester.element(find.byType(Scaffold)),
        ).hideCurrentSnackBar();
        await tester.pumpAndSettle();

        final cancelBtn = find.byKey(const Key('edit_order_cancel_button'));
        await tester.ensureVisible(cancelBtn);
        await tester.pumpAndSettle();
        await tester.tap(cancelBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('cancel_order_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.text('Vui lòng nhập lý do hủy đơn hoa.'), findsOneWidget);
        expect(updateCalls, hasLength(1));

        await tester.enterText(
          find.byKey(const Key('cancel_order_reason_field')),
          'Khách báo hủy do dời tiệc',
        );
        await tester.tap(find.byKey(const Key('cancel_order_confirm_button')));
        await tester.pumpAndSettle();

        expect(updateCalls, hasLength(2));
        expect(updateCalls.last['status'], 'CANCELLED');
        expect(updateCalls.last['cancelReason'], 'Khách báo hủy do dời tiệc');
        expect(updateCalls.last['updatedBy'], 'uid-tin');

        // After cancellation, terminal lock banner appears and cancel button hides.
        expect(
          find.byKey(const Key('edit_order_terminal_banner')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('edit_order_cancel_button')), findsNothing);
      },
    );

    testWidgets(
      'locks form and hides Cancel button when viewing a DELIVERED order',
      (tester) async {
        final delivered = _sampleOrder(
          id: 'ord-done-1',
          status: OrderStatus.delivered,
        );
        final repo = CreateOrderRepository(
          fetchOrder: (_) async => delivered,
          updateOrderFields: (id, fields) async {},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentOrderAuthorProvider.overrideWithValue(
                const OrderAuthor(uid: 'uid-tin', displayName: 'Tín'),
              ),
              createOrderRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CreateOrderScreen(orderId: delivered.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('edit_order_terminal_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('đã giao xong'), findsOneWidget);
        expect(find.byKey(const Key('edit_order_cancel_button')), findsNothing);

        final submitBtn = tester.widget<FilledButton>(
          find.byKey(const Key('create_order_submit_button')),
        );
        expect(submitBtn.onPressed, isNull);
      },
    );

    test(
      'rejects invalid coordinate pair and locks controller state if order concurrently becomes DELIVERED',
      () async {
        var serverOrder = _sampleOrder(status: OrderStatus.delivering);
        final repo = CreateOrderRepository(
          fetchOrder: (_) async => serverOrder,
          updateOrderFields: (id, fields) async {},
        );

        await expectLater(
          () => repo.updateOrder(
            patch: EditOrderPatch(
              orderId: serverOrder.id,
              bannerText: 'Test',
              addressText: serverOrder.addressText,
              scheduledAt: serverOrder.scheduledAt,
              note: null,
              lat: 12.2388,
              lng: null,
              updateCoordinates: true,
            ),
            updatedByUid: 'uid-tin',
          ),
          throwsA(
            isA<CreateOrderException>().having(
              (e) => e.code,
              'code',
              CreateOrderErrorCode.invalidForm,
            ),
          ),
        );

        final container = ProviderContainer(
          overrides: [
            currentOrderAuthorProvider.overrideWithValue(
              const OrderAuthor(uid: 'uid-tin', displayName: 'Tín'),
            ),
            createOrderRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);

        final controller = container.read(
          createOrderControllerProvider.notifier,
        );
        await controller.loadOrderForEdit(serverOrder.id);
        expect(
          container.read(createOrderControllerProvider).canModifyEditingOrder,
          isTrue,
        );

        // Shipper marks order DELIVERED concurrently on the server.
        serverOrder = serverOrder.copyWith(status: OrderStatus.delivered);

        final result = await controller.submitEditOrder(
          addressText: serverOrder.addressText,
          bannerText: 'Sửa muộn',
          rawCodAmount: '800000',
        );

        expect(result, isNull);
        final nextState = container.read(createOrderControllerProvider);
        expect(nextState.editingOrder?.status, OrderStatus.delivered);
        expect(nextState.canModifyEditingOrder, isFalse);
        expect(nextState.errorMessage, contains('đã giao xong'));

        // Clearing matching edit session prevents state leak back to Create tab.
        controller.clearEditSessionIfMatching(serverOrder.id);
        expect(
          container.read(createOrderControllerProvider).isEditingMode,
          isFalse,
        );
      },
    );
  });
}
