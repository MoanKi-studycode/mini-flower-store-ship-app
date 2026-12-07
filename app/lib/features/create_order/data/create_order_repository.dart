import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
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
  orderNotFound,
  orderAlreadyDelivered,
  orderAlreadyCancelled,
  cancelReasonRequired,
}

/// Returns `true` when an order in [status] can still be edited or cancelled.
///
/// Matches `PRD.md` UC-03: sellers may edit or cancel both `PENDING` and
/// `DELIVERING` orders, but terminal states (`DELIVERED`, `CANCELLED`) are locked.
bool canModifyOrderStatus(OrderStatus status) =>
    status == OrderStatus.pending || status == OrderStatus.delivering;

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

/// Patch payload for editing an existing `PENDING` or `DELIVERING` order.
///
/// Updating `bannerText`, `addressText`, or `scheduledAt` while `DELIVERING`
/// triggers the Cloud Function `notifyOrderChangedWhileDelivering` red alert.
@immutable
class EditOrderPatch {
  const EditOrderPatch({
    required this.orderId,
    required this.bannerText,
    required this.addressText,
    required this.scheduledAt,
    required this.note,
    this.deliveryTimeMode,
    this.flowerType,
    this.recipientName,
    this.recipientPhone,
    this.paymentStatus,
    this.codAmount,
    this.lat,
    this.lng,
    this.coordSource,
    this.updateCoordinates = false,
  });

  final String orderId;
  final String? bannerText;
  final String addressText;
  final DateTime scheduledAt;
  final String? note;
  final DeliveryTimeMode? deliveryTimeMode;
  final FlowerType? flowerType;
  final String? recipientName;
  final String? recipientPhone;
  final PaymentStatus? paymentStatus;
  final int? codAmount;
  final double? lat;
  final double? lng;
  final CoordSource? coordSource;
  final bool updateCoordinates;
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

/// Loads an existing [Order] by [orderId] (`null` when not found).
typedef FetchOrderCallback = Future<Order?> Function(String orderId);

/// Applies partial field updates onto `orders/{orderId}` in Firestore.
typedef UpdateOrderFieldsCallback =
    Future<void> Function(String orderId, Map<String, dynamic> fields);

/// Handles compressing & uploading the flower sample photo (`<= 250KB` WebP to
/// `orders/{orderId}/flower.webp`), creating orders with
/// `expireAt = createdAt + 15 days`, and editing/cancelling active orders.
class CreateOrderRepository {
  CreateOrderRepository({
    FirebaseFirestore? firestore,
    FirebaseStorage? storage,
    ImageCompressor? imageCompressor,
    OrderIdGenerator? generateOrderId,
    FlowerPhotoUploader? uploadFlowerPhoto,
    DeleteFlowerPhotoCallback? deleteFlowerPhoto,
    SaveOrderCallback? saveOrder,
    FetchOrderCallback? fetchOrder,
    UpdateOrderFieldsCallback? updateOrderFields,
    DateTime Function()? clock,
  }) : _firestore = firestore,
       _storage = storage,
       _imageCompressor = imageCompressor ?? ImageCompressor(),
       _customGenerateOrderId = generateOrderId,
       _customUploadFlowerPhoto = uploadFlowerPhoto,
       _customDeleteFlowerPhoto = deleteFlowerPhoto,
       _customSaveOrder = saveOrder,
       _customFetchOrder = fetchOrder,
       _customUpdateOrderFields = updateOrderFields,
       _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _firestore;
  final FirebaseStorage? _storage;
  final ImageCompressor _imageCompressor;
  final OrderIdGenerator? _customGenerateOrderId;
  final FlowerPhotoUploader? _customUploadFlowerPhoto;
  final DeleteFlowerPhotoCallback? _customDeleteFlowerPhoto;
  final SaveOrderCallback? _customSaveOrder;
  final FetchOrderCallback? _customFetchOrder;
  final UpdateOrderFieldsCallback? _customUpdateOrderFields;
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

  /// Fetches an existing order by [orderId] (`null` if missing).
  Future<Order?> fetchOrderById(String orderId) async {
    final trimmedId = orderId.trim();
    if (trimmedId.isEmpty) {
      return null;
    }

    final customFetch = _customFetchOrder;
    if (customFetch != null) {
      return customFetch(trimmedId);
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    final doc = await firestore
        .collection(FirestoreCollections.orders)
        .doc(trimmedId)
        .get();
    if (!doc.exists || doc.data() == null) {
      return null;
    }
    return Order.fromFirestore(doc);
  }

  /// Updates an existing `PENDING` or `DELIVERING` order (`bannerText`,
  /// `addressText`, `scheduledAt`, `note`, plus optional form fields) and
  /// stamps `updatedBy` + `updatedAt` so `notifyOrderChangedWhileDelivering`
  /// fires an urgent red alert when the order is currently `DELIVERING`.
  Future<Order> updateOrder({
    required EditOrderPatch patch,
    required String updatedByUid,
  }) async {
    final trimmedUid = updatedByUid.trim();
    if (trimmedUid.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.unauthenticated,
        'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
    }

    final trimmedId = patch.orderId.trim();
    if (trimmedId.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.orderNotFound,
        'Không tìm thấy mã đơn hoa cần sửa.',
      );
    }

    final trimmedAddress = patch.addressText.trim();
    if (trimmedAddress.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.invalidForm,
        'Vui lòng nhập địa chỉ giao hoa.',
      );
    }

    if (patch.updateCoordinates) {
      try {
        validateOptionalLatLngPair(patch.lat, patch.lng);
      } catch (_) {
        throw const CreateOrderException(
          CreateOrderErrorCode.invalidForm,
          'Tọa độ giao hàng không hợp lệ.',
        );
      }
    }

    final normalizedBanner = _normalizeOptional(patch.bannerText);
    final normalizedNote = _normalizeOptional(patch.note);
    final scheduledUtc = patch.scheduledAt.toUtc();
    final updatedAtUtc = _clock().toUtc();

    Order buildUpdatedOrder(Order existing) {
      _assertOrderCanBeModified(existing, actionLabel: 'sửa');

      final nextPaymentStatus = patch.paymentStatus ?? existing.paymentStatus;
      final nextCodAmount = nextPaymentStatus == PaymentStatus.paidTransfer
          ? 0
          : (patch.codAmount ?? existing.codAmount);
      if (nextCodAmount < 0) {
        throw const CreateOrderException(
          CreateOrderErrorCode.invalidForm,
          'Số tiền thu hộ phải lớn hơn hoặc bằng 0.',
        );
      }

      return existing.copyWith(
        flowerType: patch.flowerType ?? existing.flowerType,
        bannerText: normalizedBanner,
        addressText: trimmedAddress,
        deliveryTimeMode: patch.deliveryTimeMode ?? existing.deliveryTimeMode,
        scheduledAt: scheduledUtc,
        note: normalizedNote,
        recipientName: patch.recipientName != null
            ? _normalizeOptional(patch.recipientName)
            : existing.recipientName,
        recipientPhone: patch.recipientPhone != null
            ? _normalizeOptional(patch.recipientPhone)
            : existing.recipientPhone,
        paymentStatus: nextPaymentStatus,
        codAmount: nextCodAmount,
        lat: patch.updateCoordinates ? patch.lat : existing.lat,
        lng: patch.updateCoordinates ? patch.lng : existing.lng,
        coordSource: patch.updateCoordinates
            ? patch.coordSource
            : existing.coordSource,
        updatedBy: trimmedUid,
        updatedAt: updatedAtUtc,
      );
    }

    Map<String, dynamic> buildUpdatePayload(Order updated) {
      return <String, dynamic>{
        'bannerText': updated.bannerText,
        'addressText': updated.addressText,
        'scheduledAt': Timestamp.fromDate(updated.scheduledAt.toUtc()),
        'note': updated.note,
        'updatedBy': trimmedUid,
        'updatedAt': Timestamp.fromDate(updatedAtUtc),
        if (patch.deliveryTimeMode != null)
          'deliveryTimeMode': updated.deliveryTimeMode.firestoreValue,
        if (patch.flowerType != null)
          'flowerType': updated.flowerType.firestoreValue,
        if (patch.recipientName != null) 'recipientName': updated.recipientName,
        if (patch.recipientPhone != null)
          'recipientPhone': updated.recipientPhone,
        if (patch.paymentStatus != null ||
            patch.codAmount != null) ...<String, dynamic>{
          'paymentStatus': updated.paymentStatus.firestoreValue,
          'codAmount': updated.codAmount,
        },
        if (patch.updateCoordinates) ...<String, dynamic>{
          'lat': updated.lat,
          'lng': updated.lng,
          'coordSource': updated.coordSource?.firestoreValue,
        },
      };
    }

    if (_usesDirectFirestoreMutation) {
      return _runTransactionalOrderMutation(
        orderId: trimmedId,
        actionErrorMessage: 'Không thể cập nhật đơn hoa lúc này. Vui lòng thử lại.',
        mutate: (existing) {
          final updated = buildUpdatedOrder(existing);
          return (updated, buildUpdatePayload(updated));
        },
      );
    }

    final existing = await fetchOrderById(trimmedId);
    if (existing == null) {
      throw const CreateOrderException(
        CreateOrderErrorCode.orderNotFound,
        'Đơn hoa không tồn tại hoặc đã bị xóa.',
      );
    }

    final updated = buildUpdatedOrder(existing);
    final fields = buildUpdatePayload(updated);

    try {
      await _applyOrderFieldsUpdate(existing.id, fields);
    } catch (_) {
      throw const CreateOrderException(
        CreateOrderErrorCode.saveFailed,
        'Không thể cập nhật đơn hoa lúc này. Vui lòng thử lại.',
      );
    }

    return updated;
  }

  /// Cancels an existing `PENDING` or `DELIVERING` order with a mandatory
  /// [cancelReason], updating `status = 'CANCELLED'`, `cancelReason`,
  /// `updatedBy`, and `updatedAt` (keeping `assignedTo` intact so Cloud
  /// Function `notifyOrderChangedWhileDelivering` alerts the assigned shipper).
  Future<Order> cancelOrder({
    required String orderId,
    required String cancelReason,
    required String updatedByUid,
  }) async {
    final trimmedUid = updatedByUid.trim();
    if (trimmedUid.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.unauthenticated,
        'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
    }

    final trimmedId = orderId.trim();
    if (trimmedId.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.orderNotFound,
        'Không tìm thấy mã đơn hoa cần hủy.',
      );
    }

    final trimmedReason = cancelReason.trim();
    if (trimmedReason.isEmpty) {
      throw const CreateOrderException(
        CreateOrderErrorCode.cancelReasonRequired,
        'Vui lòng nhập lý do hủy đơn hoa.',
      );
    }

    final updatedAtUtc = _clock().toUtc();
    final fields = <String, dynamic>{
      'status': OrderStatus.cancelled.firestoreValue,
      'cancelReason': trimmedReason,
      'updatedBy': trimmedUid,
      'updatedAt': Timestamp.fromDate(updatedAtUtc),
    };

    if (_usesDirectFirestoreMutation) {
      return _runTransactionalOrderMutation(
        orderId: trimmedId,
        actionErrorMessage: 'Không thể hủy đơn hoa lúc này. Vui lòng thử lại.',
        mutate: (existing) {
          _assertOrderCanBeModified(existing, actionLabel: 'hủy');
          final cancelled = existing.copyWith(
            status: OrderStatus.cancelled,
            cancelReason: trimmedReason,
            updatedBy: trimmedUid,
            updatedAt: updatedAtUtc,
          );
          return (cancelled, fields);
        },
      );
    }

    final existing = await fetchOrderById(trimmedId);
    if (existing == null) {
      throw const CreateOrderException(
        CreateOrderErrorCode.orderNotFound,
        'Đơn hoa không tồn tại hoặc đã bị xóa.',
      );
    }

    _assertOrderCanBeModified(existing, actionLabel: 'hủy');

    try {
      await _applyOrderFieldsUpdate(existing.id, fields);
    } catch (_) {
      throw const CreateOrderException(
        CreateOrderErrorCode.saveFailed,
        'Không thể hủy đơn hoa lúc này. Vui lòng thử lại.',
      );
    }

    return existing.copyWith(
      status: OrderStatus.cancelled,
      cancelReason: trimmedReason,
      updatedBy: trimmedUid,
      updatedAt: updatedAtUtc,
    );
  }

  bool get _usesDirectFirestoreMutation =>
      _customFetchOrder == null && _customUpdateOrderFields == null;

  /// Runs read + status guard + update inside a Firestore transaction so an
  /// order that concurrently became `DELIVERED` can never be overwritten.
  Future<Order> _runTransactionalOrderMutation({
    required String orderId,
    required String actionErrorMessage,
    required (Order, Map<String, dynamic>) Function(Order existing) mutate,
  }) async {
    final firestore = _firestore ?? FirebaseFirestore.instance;
    final docRef = firestore
        .collection(FirestoreCollections.orders)
        .doc(orderId);

    try {
      return await firestore.runTransaction<Order>((transaction) async {
        final snap = await transaction.get(docRef);
        if (!snap.exists || snap.data() == null) {
          throw const CreateOrderException(
            CreateOrderErrorCode.orderNotFound,
            'Đơn hoa không tồn tại hoặc đã bị xóa.',
          );
        }
        final existing = Order.fromFirestore(snap);
        final (nextOrder, fields) = mutate(existing);
        transaction.update(docRef, fields);
        return nextOrder;
      });
    } on CreateOrderException {
      rethrow;
    } catch (_) {
      throw CreateOrderException(
        CreateOrderErrorCode.saveFailed,
        actionErrorMessage,
      );
    }
  }

  void _assertOrderCanBeModified(
    Order existing, {
    required String actionLabel,
  }) {
    if (existing.status == OrderStatus.delivered) {
      throw CreateOrderException(
        CreateOrderErrorCode.orderAlreadyDelivered,
        'Đơn hoa đã giao xong, không thể $actionLabel.',
      );
    }
    if (existing.status == OrderStatus.cancelled) {
      throw CreateOrderException(
        CreateOrderErrorCode.orderAlreadyCancelled,
        'Đơn hoa đã bị hủy trước đó, không thể $actionLabel.',
      );
    }
  }

  Future<void> _applyOrderFieldsUpdate(
    String orderId,
    Map<String, dynamic> fields,
  ) async {
    final customUpdate = _customUpdateOrderFields;
    if (customUpdate != null) {
      await customUpdate(orderId, fields);
      return;
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    await firestore
        .collection(FirestoreCollections.orders)
        .doc(orderId)
        .update(fields);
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
