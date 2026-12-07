import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/create_order.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tempDir;
  late File fakePhotoFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('create_order_screen_');
    fakePhotoFile = File('${tempDir.path}/camera_shot.jpg');
    fakePhotoFile.writeAsBytesSync(Uint8List(600 * 1024));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('CreateOrderScreen', () {
    testWidgets(
      'selects flower type, compresses photo <= 250KB, picks time & COD, and saves order with +15d expireAt',
      (tester) async {
        final fixedNow = DateTime.utc(2026, 12, 7, 10, 0);
        Order? persistedOrder;
        String? uploadedPathOrderId;
        int? uploadedBytesLen;

        final compressor = ImageCompressor(
          compressFileAdapter: ({
            required String path,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async => Uint8List(128 * 1024),
        );

        final repo = CreateOrderRepository(
          imageCompressor: compressor,
          generateOrderId: () => 'ord-ui-01',
          clock: () => fixedNow,
          uploadFlowerPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            uploadedPathOrderId = orderId;
            uploadedBytesLen = bytes.length;
            return 'https://storage.example/orders/$orderId/flower.webp';
          },
          saveOrder: (order) async {
            persistedOrder = order;
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentOrderAuthorProvider.overrideWithValue(
                const OrderAuthor(uid: 'uid-tin', displayName: 'Tín'),
              ),
              imageCompressorProvider.overrideWithValue(compressor),
              flowerPhotoPickerProvider.overrideWithValue(
                (_) async => fakePhotoFile,
              ),
              createOrderRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CreateOrderScreen(),
            ),
          ),
        );

        // All 4 flower type chips render.
        for (final type in FlowerType.values) {
          expect(
            find.byKey(Key('flower_type_chip_${type.firestoreValue}')),
            findsOneWidget,
          );
        }

        // Select WREATH (Vòng hoa lớn)
        await tester.tap(find.byKey(const Key('flower_type_chip_WREATH')));
        await tester.pumpAndSettle();

        // Enter banner text
        await tester.enterText(
          find.byKey(const Key('create_order_banner_field')),
          'Gia đình ông A kính viếng',
        );

        // Pick & compress sample photo (flush FakeAsync microtask, then let real
        // dart:io File.exists/length complete inside runAsync).
        await tester.ensureVisible(
          find.byKey(const Key('create_order_camera_button')),
        );
        await tester.tap(find.byKey(const Key('create_order_camera_button')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('create_order_photo_preview_card')),
          findsOneWidget,
        );
        expect(find.textContaining('128 KB'), findsOneWidget);

        // Select +30p delivery preset
        final chip30 = find.byKey(const Key('delivery_time_chip_IN_30M'));
        await tester.ensureVisible(chip30);
        await tester.tap(chip30);
        await tester.pumpAndSettle();

        // Tap quick COD 800.000đ
        final quickCod = find.byKey(const Key('quick_cod_800000'));
        await tester.ensureVisible(quickCod);
        await tester.tap(quickCod);
        await tester.pumpAndSettle();

        // Enter required address
        final addressField = find.byKey(const Key('create_order_address_field'));
        await tester.ensureVisible(addressField);
        await tester.enterText(addressField, '23 Trần Phú, Nha Trang');

        // Submit
        final submitButton = find.byKey(const Key('create_order_submit_button'));
        await tester.ensureVisible(submitButton);
        await tester.tap(submitButton);
        await tester.pumpAndSettle();

        expect(uploadedPathOrderId, 'ord-ui-01');
        expect(uploadedBytesLen, 128 * 1024);
        expect(persistedOrder, isNotNull);
        expect(persistedOrder!.flowerType, FlowerType.wreath);
        expect(persistedOrder!.bannerText, 'Gia đình ông A kính viếng');
        expect(persistedOrder!.deliveryTimeMode, DeliveryTimeMode.in30m);
        expect(persistedOrder!.paymentStatus, PaymentStatus.unpaid);
        expect(persistedOrder!.codAmount, 800000);
        expect(
          persistedOrder!.expireAt,
          fixedNow.add(const Duration(days: 15)),
        );
        expect(find.textContaining('thành công'), findsOneWidget);
      },
    );

    testWidgets(
      'switching to PAID_TRANSFER hides COD input and submits codAmount = 0',
      (tester) async {
        Order? persistedOrder;
        final repo = CreateOrderRepository(
          generateOrderId: () => 'ord-paid-ui',
          saveOrder: (order) async => persistedOrder = order,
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
              home: const CreateOrderScreen(),
            ),
          ),
        );

        final paidBtn = find.byKey(const Key('payment_status_PAID_TRANSFER'));
        await tester.ensureVisible(paidBtn);
        await tester.tap(paidBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('create_order_cod_field')), findsNothing);
        expect(
          find.byKey(const Key('create_order_paid_transfer_note')),
          findsOneWidget,
        );

        final addressField = find.byKey(const Key('create_order_address_field'));
        await tester.ensureVisible(addressField);
        await tester.enterText(addressField, '10 Quang Trung, Nha Trang');

        final submitButton = find.byKey(const Key('create_order_submit_button'));
        await tester.ensureVisible(submitButton);
        await tester.tap(submitButton);
        await tester.pumpAndSettle();

        expect(persistedOrder, isNotNull);
        expect(persistedOrder!.paymentStatus, PaymentStatus.paidTransfer);
        expect(persistedOrder!.codAmount, 0);
      },
    );

    testWidgets('validates required address and COD amount before saving', (
      tester,
    ) async {
      var saveCalled = false;
      final repo = CreateOrderRepository(
        generateOrderId: () => 'ord-invalid',
        saveOrder: (_) async => saveCalled = true,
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
            home: const CreateOrderScreen(),
          ),
        ),
      );

      final submitButton = find.byKey(const Key('create_order_submit_button'));
      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pumpAndSettle();

      expect(saveCalled, isFalse);
      expect(find.text('Vui lòng nhập địa chỉ giao hoa.'), findsOneWidget);
      expect(
        find.text('Vui lòng nhập số tiền thu hộ > 0đ (hoặc chọn Đã CK).'),
        findsOneWidget,
      );
    });

    testWidgets(
      'guards against double-tap on Save button so order is only created once',
      (tester) async {
        final saveCompleter = Completer<void>();
        var saveCount = 0;
        final repo = CreateOrderRepository(
          generateOrderId: () => 'ord-once',
          saveOrder: (_) {
            saveCount++;
            return saveCompleter.future;
          },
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
              home: const CreateOrderScreen(),
            ),
          ),
        );

        final paidBtn = find.byKey(const Key('payment_status_PAID_TRANSFER'));
        await tester.ensureVisible(paidBtn);
        await tester.tap(paidBtn);
        await tester.pumpAndSettle();

        final addressField = find.byKey(const Key('create_order_address_field'));
        await tester.ensureVisible(addressField);
        await tester.enterText(addressField, '88 Hoàng Hoa Thám, Nha Trang');

        final submitButton = find.byKey(const Key('create_order_submit_button'));
        await tester.ensureVisible(submitButton);

        // Two rapid taps before the first save completes.
        await tester.tap(submitButton);
        await tester.tap(submitButton);
        await tester.pump();

        expect(saveCount, 1);
        expect(find.text('Đang lưu đơn hoa...'), findsOneWidget);

        saveCompleter.complete();
        await tester.pumpAndSettle();
        expect(saveCount, 1);
      },
    );
  });
}
