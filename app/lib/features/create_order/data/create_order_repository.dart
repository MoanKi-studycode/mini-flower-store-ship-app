import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';

/// Error codes thrown by [CreateOrderRepository].
enum CreateOrderErrorCode {
  unauthenticated,
  invalidForm,
  photoCompressionFailed,
  photoUploadFailed,
  saveFailed,
}

/// Domain exception raised when creating or saving a flower order fails.
@immutable
class CreateOrderException implements Exception {
  const CreateOrderException(this.code, this.message);

  final CreateOrderErrorCode code;
  final String message;

  @override
  String toString() => 'CreateOrderException(${code.name}): $message';
}

/// Draft payload captured from the Create Order form before persistence.
@immutable
class CreateOrderDraft {
  const CreateOrderDraft({
    required this.flowerType,
    this.bannerText,
    this.localFlowerPhoto,
    this.precompressedPhotoBytes,
    this.existingFlowerPhotoUrl,
    this.recipientName,
    this.recipientPhone,
    required this.addressText,
    this.lat,
    this.lng,
    this.coordSource,
    required this.deliveryTimeMode,
    required this.scheduledAt,
    required this.paymentStatus,
    this.codAmount = 0,
    this.note,
  });

  final FlowerType flowerType;
  final String? bannerText;
  final File? localFlowerPhoto;
  final Uint8List? precompressedPhotoBytes;
  final String? existingFlowerPhotoUrl;
  final String? recipientName;
  final String? recipientPhone;
  final String addressText;
  final double? lat;
  final double? lng;
  final CoordSource? coordSource;
  final DeliveryTimeMode deliveryTimeMode;
  final DateTime scheduledAt;
  final PaymentStatus paymentStatus;

  /// Strictly integer VND amount (`0` when [PaymentStatus.paidTransfer]).
  final int codAmount;
  final String? note;
}

/// Generates a unique Firestore document ID for a new order.
typedef OrderIdGenerator = String Function();

/// Uploads compressed flower sample photo bytes to `orders/{orderId}/flower.webp`
/// and returns its public download URL.
typedef FlowerPhotoUploader =
    Future<String> Function({
      required String orderId,
      required Uint8List bytes,
      required String contentType,
    });

/// Deletes an uploaded flower sample photo on rollback if Firestore save fails.
typedef DeleteFlowerPhotoCallback = Future<void> Function(String orderId);

/// Persists a newly created [Order] into Firestore `orders/{orderId}`.
typedef SaveOrderCallback = Future<void> Function(Order order);

/// Handles compressing & uploading the flower sample photo (`<= 250KB` WebP to
/// `orders/{orderId}/flower.webp`) and saving the [Order] with
/// `expireAt = createdAt + 15 days`.
class CreateOrderRepository {
  CreateOrderRepository({
    FirebaseFirestore? firestore,
    FirebaseStorage? storage,
    ImageCompressor? imageCompressor,
    OrderIdGenerator? generateOrderId,
    FlowerPhotoUploader? uploadFlowerPhoto,
    DeleteFlowerPhotoCallback? deleteFlowerPhoto,
    SaveOrderCallback? saveOrder,
    DateTime Function()? clock,
  }) : _firestore = firestore,
       _storage = storage,
       _imageCompressor = imageCompressor ?? ImageCompressor(),
       _customGenerateOrderId = generateOrderId,
       _customUploadFlowerPhoto = uploadFlowerPhoto,
       _customDeleteFlowerPhoto = deleteFlowerPhoto,
       _customSaveOrder = saveOrder,
       _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _firestore;
  final FirebaseStorage? _storage;
  final ImageCompressor _imageCompressor;
  final OrderIdGenerator? _customGenerateOrderId;
  final FlowerPhotoUploader? _customUploadFlowerPhoto;
  final DeleteFlowerPhotoCallback? _customDeleteFlowerPhoto;
  final SaveOrderCallback? _customSaveOrder;
  final DateTime Function() _clock;

  /// Creates and saves a new `PENDING` order in `orders/{orderId}` with
  /// `expireAt = createdAt + 15 days` (UTC).
  Future<Order> createOrder({
    required CreateOrderDraft draft,
    required String createdByUid,
    required String createdByName,
  }) async {
    final trimmedUid = createdByUid.trim();
    if (trimmedUid.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.unauthenticated,
        'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
    }

    final trimmedAddress = draft.addressText.trim();
    if (trimmedAddress.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.invalidForm,
        'Vui lòng nhập địa chỉ giao hoa.',
      );
    }

    final effectiveCod = draft.paymentStatus == PaymentStatus.paidTransfer
        ? 0
        : draft.codAmount;
    if (effectiveCod < 0) {
      throw const CreateOrderException(
        CreateOrderErrorCode.invalidForm,
        'Số tiền thu hộ phải lớn hơn hoặc bằng 0.',
      );
    }

    final orderId = _nextOrderId();
    var flowerPhotoUrl = _normalizeOptional(draft.existingFlowerPhotoUrl);
    var uploadedNewPhoto = false;

    final photoBytes = await _resolveCompressedPhotoBytes(draft);
    if (photoBytes != null) {
      try {
        flowerPhotoUrl = await _uploadPhotoBytes(
          orderId: orderId,
          bytes: photoBytes,
          contentType: 'image/webp',
        );
        uploadedNewPhoto = true;
      } catch (_) {
        throw const CreateOrderException(
          CreateOrderErrorCode.photoUploadFailed,
          'Không thể tải ảnh mẫu hoa lên máy chủ. Vui lòng kiểm tra mạng và thử lại.',
        );
      }
    }

    final createdAtUtc = _clock().toUtc();
    final order = Order.createNew(
      id: orderId,
      createdBy: trimmedUid,
      createdByName: createdByName.trim().isEmpty
          ? 'Người nhà'
          : createdByName.trim(),
      flowerType: draft.flowerType,
      bannerText: _normalizeOptional(draft.bannerText),
      flowerPhotoUrl: flowerPhotoUrl,
      recipientName: _normalizeOptional(draft.recipientName),
      recipientPhone: _normalizeOptional(draft.recipientPhone),
      addressText: trimmedAddress,
      lat: draft.lat,
      lng: draft.lng,
      coordSource: draft.coordSource,
      deliveryTimeMode: draft.deliveryTimeMode,
      scheduledAt: draft.scheduledAt.toUtc(),
      paymentStatus: draft.paymentStatus,
      codAmount: effectiveCod,
      note: _normalizeOptional(draft.note),
      createdAt: createdAtUtc,
    );

    try {
      await _persistOrder(order);
    } catch (_) {
      if (uploadedNewPhoto) {
        await _tryRollbackPhoto(orderId);
      }
      throw const CreateOrderException(
        CreateOrderErrorCode.saveFailed,
        'Không thể lưu đơn hoa lúc này. Vui lòng thử lại.',
      );
    }

    return order;
  }

  Future<Uint8List?> _resolveCompressedPhotoBytes(
    CreateOrderDraft draft,
  ) async {
    final precompressed = draft.precompressedPhotoBytes;
    if (precompressed != null && precompressed.isNotEmpty) {
      if (precompressed.length <= kMaxCompressedImageBytes) {
        return precompressed;
      }
      try {
        final recompressed = await _imageCompressor.compressBytes(
          precompressed,
          maxBytes: kMaxCompressedImageBytes,
          format: CompressFormat.webp,
        );
        return recompressed.bytes;
      } on ImageCompressionException catch (error) {
        throw CreateOrderException(
          CreateOrderErrorCode.photoCompressionFailed,
          'Không thể nén ảnh mẫu hoa xuống dưới 250KB: ${error.message}',
        );
      }
    }

    final localFile = draft.localFlowerPhoto;
    if (localFile == null) {
      return null;
    }

    try {
      final compressed = await _imageCompressor.compressFileToBytes(
        localFile,
        maxBytes: kMaxCompressedImageBytes,
        format: CompressFormat.webp,
      );
      return compressed.bytes;
    } on ImageCompressionException catch (error) {
      throw CreateOrderException(
        CreateOrderErrorCode.photoCompressionFailed,
        'Không thể nén ảnh mẫu hoa xuống dưới 250KB: ${error.message}',
      );
    }
  }

  String _nextOrderId() {
    final customGenerator = _customGenerateOrderId;
    if (customGenerator != null) {
      return customGenerator();
    }
    final firestore = _firestore ?? FirebaseFirestore.instance;
    return firestore.collection(FirestoreCollections.orders).doc().id;
  }

  Future<String> _uploadPhotoBytes({
    required String orderId,
    required Uint8List bytes,
    required String contentType,
  }) async {
    final customUploader = _customUploadFlowerPhoto;
    if (customUploader != null) {
      return customUploader(
        orderId: orderId,
        bytes: bytes,
        contentType: contentType,
      );
    }

    final storage = _storage ?? FirebaseStorage.instance;
    final ref = storage.ref().child(buildFlowerPhotoStoragePath(orderId));
    await ref.putData(bytes, SettableMetadata(contentType: contentType));
    return ref.getDownloadURL();
  }

  Future<void> _tryRollbackPhoto(String orderId) async {
    try {
      final customDelete = _customDeleteFlowerPhoto;
      if (customDelete != null) {
        await customDelete(orderId);
        return;
      }
      if (_customUploadFlowerPhoto != null && _storage == null) {
        return;
      }
      final storage = _storage ?? FirebaseStorage.instance;
      await storage.ref().child(buildFlowerPhotoStoragePath(orderId)).delete();
    } catch (error) {
      debugPrint(
        'CreateOrderRepository: rollback photo delete skipped for $orderId: $error',
      );
    }
  }

  Future<void> _persistOrder(Order order) async {
    final customSave = _customSaveOrder;
    if (customSave != null) {
      await customSave(order);
      return;
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    await firestore
        .collection(FirestoreCollections.orders)
        .doc(order.id)
        .set(order.toFirestore());
  }

  String? _normalizeOptional(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
