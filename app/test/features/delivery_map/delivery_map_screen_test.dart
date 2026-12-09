import 'dart:async';
import 'dart:io';

import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/core/navigation/gmaps_launcher.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/delivery_map/delivery_map.dart';
import 'package:flower_ship_app/features/order_list/order_list.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

Order _deliveringOrder({
  required String id,
  OrderStatus status = OrderStatus.delivering,
  required String addressText,
  double? lat,
  double? lng,
  FlowerType flowerType = FlowerType.wreath,
  String? bannerText,
  String? lastAlertMessage,
  String? cancelReason,
}) {
  final created = DateTime.utc(2026, 12, 8, 8, 0);
  return Order(
    id: id,
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    assignedTo: 'uid-bo',
    assignedToName: 'Bố',
    status: status,
    flowerType: flowerType,
    bannerText: bannerText,
    recipientName: 'Chú Bảy',
    recipientPhone: '0905111222',
    addressText: addressText,
    lat: lat,
    lng: lng,
    deliveryTimeMode: DeliveryTimeMode.in15m,
    scheduledAt: created.add(const Duration(minutes: 20)),
    paymentStatus: PaymentStatus.unpaid,
    codAmount: 650000,
    lastAlertMessage: lastAlertMessage,
    cancelReason: cancelReason,
    createdAt: created,
    updatedAt: created,
    expireAt: Order.calculateExpireAt(created),
  );
}

void main() {
  group('DeliveryMapScreen', () {
    testWidgets(
      'displays numbered Near->Far pins, re-sorts on app resume, shows red edit & cancel alerts, opens Maps, returns to pending, and completes with POD + saved_places',
      (tester) async {
        // Use a taller viewport so map + cards fit comfortably in test layout.
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final streamController = StreamController<List<Order>>.broadcast();
        addTearDown(streamController.close);

        // Start near ord-near (12.2388, 109.1967), far from ord-far (12.2680, 109.1967)
        var currentGps = const LatLng(12.2389, 109.1967);
        final launchedUris = <Uri>[];
        final firestoreUpdates = <(String, Map<String, dynamic>)>[];
        final enqueuedPods = <(String, String)>[];
        SavedPlace? savedDoorstep;

        final repo = DeliveryRepository(
          clock: () => DateTime.utc(2026, 12, 8, 9, 0),
          watchRawAssignedOrders: (_) => streamController.stream,
          updateOrderFields: (orderId, fields) async {
            firestoreUpdates.add((orderId, fields));
          },
          preparePodPhoto: ({required orderId, required sourceFile}) async => (
            localFilePath: sourceFile.path,
            contentType: 'image/webp',
          ),
          enqueuePodPhoto: ({
            required orderId,
            required localFilePath,
            contentType,
          }) async {
            enqueuedPods.add((orderId, localFilePath));
          },
          saveDoorstepPlace: (place) async {
            savedDoorstep = place;
          },
          savedPlaceIdGenerator: () => 'place-verified-1',
        );

        final gmapsLauncher = GmapsLauncher(
          canLaunch: (_) async => true,
          launch: (uri, {mode = LaunchMode.platformDefault}) async {
            launchedUris.add(uri);
            return true;
          },
        );

        final ordNear = _deliveringOrder(
          id: 'ord-near',
          addressText: '23 Trần Phú, Nha Trang',
          lat: 12.2388,
          lng: 109.1967,
          bannerText: 'Công ty ABC kính viếng',
          lastAlertMessage:
              'CHÚ Ý: Đơn 23 Trần Phú vừa được cập nhật băng chữ!',
        );
        final ordFar = _deliveringOrder(
          id: 'ord-far',
          addressText: '120 Phạm Văn Đồng, Nha Trang',
          lat: 12.2680,
          lng: 109.1967,
          flowerType: FlowerType.basket,
        );
        final ordCancelled = _deliveringOrder(
          id: 'ord-cancelled',
          status: OrderStatus.cancelled,
          addressText: '50 Hùng Vương, Nha Trang',
          lat: 12.2420,
          lng: 109.1950,
          cancelReason: 'Khách báo hủy do đổi ngày',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-bo', displayName: 'Bố'),
              ),
              deliveryRepositoryProvider.overrideWithValue(repo),
              shipperLocationFetcherProvider.overrideWithValue(
                () async => currentGps,
              ),
              gmapsLauncherProvider.overrideWithValue(gmapsLauncher),
              podPhotoPickerProvider.overrideWithValue(
                (_) async => File('/tmp/pod_capture.webp'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const DeliveryMapScreen(),
            ),
          ),
        );

        streamController.add(<Order>[ordFar, ordNear, ordCancelled]);
        await tester.pumpAndSettle();

        // 1. Goong Map renders numbered pins 1 (ord-near) and 2 (ord-far).
        expect(find.byKey(const Key('delivery_flutter_map')), findsOneWidget);
        expect(
          find.byKey(const Key('delivery_map_pin_1_ord-near')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('delivery_map_pin_2_ord-far')),
          findsOneWidget,
        );

        // 2. Red alert banner for edited order + cancelled order card are visible.
        expect(
          find.byKey(const Key('delivery_order_red_alert_ord-near')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('delivery_cancelled_card_ord-cancelled')),
          findsOneWidget,
        );
        expect(find.textContaining('Khách báo hủy do đổi ngày'), findsOneWidget);

        // Dismiss cancelled order -> detaches assignedTo and hides card.
        await tester.tap(
          find.byKey(const Key('delivery_cancelled_dismiss_btn_ord-cancelled')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('delivery_cancelled_card_ord-cancelled')),
          findsNothing,
        );
        expect(firestoreUpdates.last.$1, 'ord-cancelled');
        expect(firestoreUpdates.last.$2['assignedTo'], isNull);

        // 3. Move shipper GPS next to ord-far and trigger AppLifecycleState.resumed
        //    -> route automatically recalculates so ord-far becomes pin #1!
        currentGps = const LatLng(12.2679, 109.1967);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('delivery_map_pin_1_ord-far')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('delivery_map_pin_2_ord-near')),
          findsOneWidget,
        );

        // 4. Tap "Chỉ đường" on ord-far -> launches Google Maps navigation URI.
        await tester.tap(
          find.byKey(const Key('delivery_order_directions_btn_ord-far')),
        );
        await tester.pumpAndSettle();
        expect(launchedUris, hasLength(1));
        expect(launchedUris.single.toString(), 'google.navigation:q=12.268,109.1967');

        // 5. Tap "Đã giao xong" on ord-far -> capture POD + save doorstep to saved_places.
        await tester.tap(
          find.byKey(const Key('delivery_order_complete_btn_ord-far')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('complete_delivery_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('pod_camera_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pod_selected_file_badge')), findsOneWidget);

        await tester.tap(find.byKey(const Key('pod_save_doorstep_checkbox')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pod_confirm_complete_btn')));
        await tester.pumpAndSettle();

        expect(enqueuedPods, <(String, String)>[('ord-far', '/tmp/pod_capture.webp')]);
        expect(firestoreUpdates.last.$1, 'ord-far');
        expect(firestoreUpdates.last.$2['status'], 'DELIVERED');
        expect(savedDoorstep, isNotNull);
        expect(savedDoorstep!.coordSource, CoordSource.shipperVerified);
        expect(savedDoorstep!.lat, closeTo(12.2679, 1e-4));

        // 6. Tap "Trả lại danh sách chờ" on ord-near -> confirm dialog -> PENDING + assignedTo=null.
        final returnBtn = find.byKey(
          const Key('delivery_order_return_btn_ord-near'),
        );
        await tester.scrollUntilVisible(
          returnBtn,
          250,
          scrollable: find.descendant(
            of: find.byKey(const Key('delivery_stops_list_view')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(returnBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('delivery_return_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('delivery_return_confirm_btn')));
        await tester.pumpAndSettle();

        expect(firestoreUpdates.last.$1, 'ord-near');
        expect(firestoreUpdates.last.$2['status'], 'PENDING');
        expect(firestoreUpdates.last.$2['assignedTo'], isNull);
      },
    );

    testWidgets(
      'renders empty state, error retry state, GPS-fallback warning, and acknowledges red edit alert',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final streamController = StreamController<List<Order>>.broadcast();
        addTearDown(streamController.close);

        final updates = <(String, Map<String, dynamic>)>[];
        final repo = DeliveryRepository(
          clock: () => DateTime.utc(2026, 12, 8, 9, 0),
          watchRawAssignedOrders: (_) => streamController.stream,
          updateOrderFields: (orderId, fields) async {
            updates.add((orderId, fields));
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-bo', displayName: 'Bố'),
              ),
              deliveryRepositoryProvider.overrideWithValue(repo),
              // Simulate unavailable GPS -> falls back gracefully with warning bar.
              shipperLocationFetcherProvider.overrideWithValue(() async => null),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const DeliveryMapScreen(),
            ),
          ),
        );

        // 1. Empty state when shipper has no active orders.
        streamController.add(const <Order>[]);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('delivery_empty_text')), findsOneWidget);
        expect(
          find.byKey(const Key('delivery_go_order_list_btn')),
          findsOneWidget,
        );

        // 2. Emit order with red edit alert + verify GPS fallback warning & >= 48dp buttons.
        final alertOrder = _deliveringOrder(
          id: 'ord-alert',
          addressText: '88 Lê Lợi, Nha Trang',
          lat: 12.2485,
          lng: 109.1930,
          lastAlertMessage: 'CHÚ Ý: Đổi băng chữ thành Công ty Minh Anh!',
        );
        streamController.add(<Order>[alertOrder]);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('delivery_gps_warning_bar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('delivery_order_red_alert_ord-alert')),
          findsOneWidget,
        );

        final directionsSize = tester.getSize(
          find.byKey(const Key('delivery_order_directions_btn_ord-alert')),
        );
        final completeSize = tester.getSize(
          find.byKey(const Key('delivery_order_complete_btn_ord-alert')),
        );
        expect(directionsSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));
        expect(completeSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));

        // Acknowledge red edit alert -> clears lastAlertMessage.
        await tester.tap(
          find.byKey(const Key('delivery_order_ack_alert_ord-alert')),
        );
        await tester.pumpAndSettle();
        expect(updates.last.$1, 'ord-alert');
        expect(updates.last.$2['lastAlertMessage'], isNull);

        // 3. Stream error renders elder-friendly retry button.
        streamController.addError(StateError('stream offline'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('delivery_retry_btn')), findsOneWidget);
      },
    );

    testWidgets(
      'handles unlocated order gracefully and displays clear error when tapping Directions',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final unlocatedOrder = _deliveringOrder(
          id: 'ord-no-pin',
          addressText: 'Hẻm 15 đường mới chưa có ghim',
          lat: null,
          lng: null,
        );
        final repo = DeliveryRepository(
          clock: () => DateTime.utc(2026, 12, 8, 9, 0),
          watchRawAssignedOrders: (_) =>
              Stream<List<Order>>.value(<Order>[unlocatedOrder]),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentClaimingMemberProvider.overrideWithValue(
                const ClaimingMember(uid: 'uid-bo', displayName: 'Bố'),
              ),
              deliveryRepositoryProvider.overrideWithValue(repo),
              shipperLocationFetcherProvider.overrideWithValue(
                () async => const LatLng(12.2388, 109.1967),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const DeliveryMapScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chưa có ghim bản đồ'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('delivery_order_directions_btn_ord-no-pin')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delivery_error_banner')), findsOneWidget);
        expect(find.textContaining('chưa có tọa độ'), findsOneWidget);
      },
    );
  });
}
