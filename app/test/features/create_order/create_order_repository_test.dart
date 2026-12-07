import 'dart:io';
import 'dart:typed_data';

import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/features/create_order/data/create_order_repository.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('create_order_repo_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('CreateOrderRepository', () {
    test(
      'compresses flower photo <= 250KB WebP, uploads to orders/{id}/flower.webp, and saves expireAt = +15 days',
      () async {
        final rawPhoto = File('${tempDir.path}/raw_wreath.jpg');
        await rawPhoto.writeAsBytes(Uint8List(900 * 1024));

        final fixedNow = DateTime.utc(2026, 12, 7, 8, 0);
        final uploadedRecords = <(String, int, String)>[];
        Order? savedOrder;

        final compressor = ImageCompressor(
          compressFileAdapter: ({
            required String path,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async {
            expect(format, CompressFormat.webp);
            return Uint8List(140 * 1024);
          },
        );

        final repo = CreateOrderRepository(
          imageCompressor: compressor,
          generateOrderId: () => 'ord-2026-001',
          clock: () => fixedNow,
          uploadFlowerPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            uploadedRecords.add((orderId, bytes.length, contentType));
            return 'https://firebasestorage.googleapis.com/orders/$orderId/flower.webp';
          },
          saveOrder: (order) async {
            savedOrder = order;
          },
        );

        final created = await repo.createOrder(
          draft: CreateOrderDraft(
            flowerType: FlowerType.wreath,
            bannerText: '  Công ty XYZ kính viếng  ',
            localFlowerPhoto: rawPhoto,
            recipientName: 'Chú Bảy',
            recipientPhone: '0905999888',
            addressText: '23 Trần Phú, Nha Trang',
            deliveryTimeMode: DeliveryTimeMode.in30m,
            scheduledAt: fixedNow.add(const Duration(minutes: 30)),
            paymentStatus: PaymentStatus.unpaid,
            codAmount: 800000,
            note: 'Gọi trước 5 phút',
          ),
          createdByUid: 'uid-tin',
          createdByName: 'Tín',
        );

        expect(created.id, 'ord-2026-001');
        expect(created.status, OrderStatus.pending);
        expect(created.flowerType, FlowerType.wreath);
        expect(created.bannerText, 'Công ty XYZ kính viếng');
        expect(created.codAmount, 800000);
        expect(created.codAmount, isA<int>());
        expect(
          created.flowerPhotoUrl,
          'https://firebasestorage.googleapis.com/orders/ord-2026-001/flower.webp',
        );
        expect(created.createdAt, fixedNow);
        expect(created.expireAt, fixedNow.add(const Duration(days: 15)));
        expect(created.hasValidExpireAtWindow, isTrue);

        expect(uploadedRecords, <(String, int, String)>[
          ('ord-2026-001', 140 * 1024, 'image/webp'),
        ]);
        expect(savedOrder, created);
      },
    );

    test('forces codAmount to 0 when paymentStatus is PAID_TRANSFER', () async {
      Order? savedOrder;
      final repo = CreateOrderRepository(
        generateOrderId: () => 'ord-paid',
        saveOrder: (order) async => savedOrder = order,
      );

      final created = await repo.createOrder(
        draft: CreateOrderDraft(
          flowerType: FlowerType.bouquet,
          addressText: '12 Lê Thánh Tôn, Nha Trang',
          deliveryTimeMode: DeliveryTimeMode.now,
          scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
          paymentStatus: PaymentStatus.paidTransfer,
          codAmount: 500000,
        ),
        createdByUid: 'uid-tin',
        createdByName: 'Tín',
      );

      expect(created.paymentStatus, PaymentStatus.paidTransfer);
      expect(created.codAmount, 0);
      expect(savedOrder?.codAmount, 0);
    });

    test('throws typed CreateOrderException on invalid inputs or upload failure', () async {
      final repo = CreateOrderRepository(
        generateOrderId: () => 'ord-err',
        uploadFlowerPhoto: ({
          required String orderId,
          required Uint8List bytes,
          required String contentType,
        }) async => throw StateError('storage unavailable'),
        saveOrder: (_) async {},
      );

      await expectLater(
        () => repo.createOrder(
          draft: CreateOrderDraft(
            flowerType: FlowerType.basket,
            addressText: '   ',
            deliveryTimeMode: DeliveryTimeMode.now,
            scheduledAt: DateTime.utc(2026, 12, 7, 9, 0),
            paymentStatus: PaymentStatus.paidTransfer,
          ),
          createdByUid: 'uid-tin',
          createdByName: 'Tín',
        ),
        throwsA(
          isA<CreateOrderException>().having(
            (e) => e.code,
            'code',
            CreateOrderErrorCode.invalidForm,
          ),
        ),
      );

      await expectLater(
        () => repo.createOrder(
          draft: CreateOrderDraft(
            flowerType: FlowerType.stand,
            precompressedPhotoBytes: Uint8List(50 * 1024),
            addressText: '45 Nguyễn Thị Minh Khai',
            deliveryTimeMode: DeliveryTimeMode.in15m,
            scheduledAt: DateTime.utc(2026, 12, 7, 9, 15),
            paymentStatus: PaymentStatus.paidTransfer,
          ),
          createdByUid: 'uid-tin',
          createdByName: 'Tín',
        ),
        throwsA(
          isA<CreateOrderException>().having(
            (e) => e.code,
            'code',
            CreateOrderErrorCode.photoUploadFailed,
          ),
        ),
      );
    });

    test(
      'rolls back uploaded flower photo in Storage when Firestore save fails',
      () async {
        final rolledBackOrderIds = <String>[];
        final repo = CreateOrderRepository(
          generateOrderId: () => 'ord-rollback',
          uploadFlowerPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async => 'https://storage.example/orders/$orderId/flower.webp',
          deleteFlowerPhoto: (orderId) async {
            rolledBackOrderIds.add(orderId);
          },
          saveOrder: (_) async => throw StateError('firestore unavailable'),
        );

        await expectLater(
          () => repo.createOrder(
            draft: CreateOrderDraft(
              flowerType: FlowerType.bouquet,
              precompressedPhotoBytes: Uint8List(40 * 1024),
              addressText: '15 Yersin, Nha Trang',
              deliveryTimeMode: DeliveryTimeMode.now,
              scheduledAt: DateTime.utc(2026, 12, 7, 10, 0),
              paymentStatus: PaymentStatus.paidTransfer,
            ),
            createdByUid: 'uid-tin',
            createdByName: 'Tín',
          ),
          throwsA(
            isA<CreateOrderException>().having(
              (e) => e.code,
              'code',
              CreateOrderErrorCode.saveFailed,
            ),
          ),
        );

        expect(rolledBackOrderIds, <String>['ord-rollback']);
      },
    );
  });
}
