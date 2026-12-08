import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/media/pending_upload_queue.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:latlong2/latlong.dart';

/// Filters and partitions orders assigned to [shipperUid] into:
/// - active `DELIVERING` orders (`expireAt > now`), and
/// - recently `CANCELLED` mid-delivery alert orders (`expireAt > now`, still
///   carrying `assignedTo == shipperUid`).
@immutable
class AssignedDeliverySnapshot {
  AssignedDeliverySnapshot({
    required List<Order> deliveringOrders,
    required List<Order> cancelledAlertOrders,
  }) : deliveringOrders = List<Order>.unmodifiable(deliveringOrders),
       cancelledAlertOrders = List<Order>.unmodifiable(cancelledAlertOrders);

  final List<Order> deliveringOrders;
  final List<Order> cancelledAlertOrders;

  bool get isEmpty => deliveringOrders.isEmpty && cancelledAlertOrders.isEmpty;
}

/// Pure helper filtering non-expired orders assigned to [shipperUid].
AssignedDeliverySnapshot partitionAssignedOrders(
  Iterable<Order> orders, {
  required String shipperUid,
  required DateTime now,
}) {
  final normalizedUid = shipperUid.trim();
  final nowUtc = now.toUtc();
  final deliveringById = <String, Order>{};
  final cancelledById = <String, Order>{};

  for (final order in orders) {
    if ((order.assignedTo ?? '').trim() != normalizedUid) {
      continue;
    }
    if (order.isExpiredAt(nowUtc)) {
      continue;
    }
    if (order.status == OrderStatus.delivering) {
      deliveringById[order.id] = order;
      cancelledById.remove(order.id);
    } else if (order.status == OrderStatus.cancelled) {
      cancelledById[order.id] = order;
      deliveringById.remove(order.id);
    }
  }

  final delivering = deliveringById.values.toList(growable: true)
    ..sort(_compareByScheduledThenId);
  final cancelled = cancelledById.values.toList(growable: true)
    ..sort(_compareByUpdatedDescThenId);

  return AssignedDeliverySnapshot(
    deliveringOrders: delivering,
    cancelledAlertOrders: cancelled,
  );
}

int _compareByScheduledThenId(Order a, Order b) {
  final scheduledCmp = a.scheduledAt.toUtc().compareTo(b.scheduledAt.toUtc());
  if (scheduledCmp != 0) {
    return scheduledCmp;
  }
  return a.id.compareTo(b.id);
}

int _compareByUpdatedDescThenId(Order a, Order b) {
  final updatedCmp = b.updatedAt.toUtc().compareTo(a.updatedAt.toUtc());
  if (updatedCmp != 0) {
    return updatedCmp;
  }
  return a.id.compareTo(b.id);
}

/// Outcome of completing a delivery (offline-safe).
@immutable
class CompleteDeliveryResult {
  const CompleteDeliveryResult({
    required this.orderId,
    required this.deliveredAtUtc,
    required this.podQueued,
    this.savedPlace,
  });

  final String orderId;
  final DateTime deliveredAtUtc;
  final bool podQueued;
  final SavedPlace? savedPlace;
}

/// Injectable raw assigned orders stream for testing without Firestore mocks.
typedef RawAssignedOrdersStreamFactory = Stream<List<Order>> Function(
  String shipperUid,
);

/// Injectable order fields writer for testing.
typedef UpdateDeliveryOrderFieldsCallback =
    Future<void> Function(String orderId, Map<String, dynamic> fields);

/// Injectable `saved_places` writer for testing.
typedef SaveDoorstepPlaceCallback = Future<void> Function(SavedPlace place);

/// Injectable POD enqueue callback for testing without SharedPreferences.
typedef EnqueuePodPhotoCallback =
    Future<void> Function({
      required String orderId,
      required String localFilePath,
      String? contentType,
    });

/// Injectable local POD compressor/persister returning a durable file path
/// (`<= 250KB`) suitable for [PendingUploadQueue].
typedef PreparePodPhotoCallback =
    Future<({String localFilePath, String contentType})> Function({
      required String orderId,
      required File sourceFile,
    });

/// Repository for `delivery_map`: streams assigned `DELIVERING` + mid-delivery
/// `CANCELLED` orders, returns orders to `PENDING`, acknowledges alerts, and
/// completes deliveries with offline POD queueing + optional doorstep pinning
/// into `saved_places`.
class DeliveryRepository {
  DeliveryRepository({
    FirebaseFirestore? firestore,
    PendingUploadQueue? pendingUploadQueue,
    ImageCompressor? imageCompressor,
    RawAssignedOrdersStreamFactory? watchRawAssignedOrders,
    UpdateDeliveryOrderFieldsCallback? updateOrderFields,
    SaveDoorstepPlaceCallback? saveDoorstepPlace,
    EnqueuePodPhotoCallback? enqueuePodPhoto,
    PreparePodPhotoCallback? preparePodPhoto,
    String Function()? savedPlaceIdGenerator,
    DateTime Function()? clock,
  }) : _firestore = firestore,
       _pendingUploadQueue = pendingUploadQueue,
       _imageCompressor = imageCompressor ?? ImageCompressor(),
       _customWatchRawAssignedOrders = watchRawAssignedOrders,
       _customUpdateOrderFields = updateOrderFields,
       _customSaveDoorstepPlace = saveDoorstepPlace,
       _customEnqueuePodPhoto = enqueuePodPhoto,
       _customPreparePodPhoto = preparePodPhoto,
       _savedPlaceIdGenerator = savedPlaceIdGenerator,
       _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _firestore;
  final PendingUploadQueue? _pendingUploadQueue;
  final ImageCompressor _imageCompressor;
  final RawAssignedOrdersStreamFactory? _customWatchRawAssignedOrders;
  final UpdateDeliveryOrderFieldsCallback? _customUpdateOrderFields;
  final SaveDoorstepPlaceCallback? _customSaveDoorstepPlace;
  final EnqueuePodPhotoCallback? _customEnqueuePodPhoto;
  final PreparePodPhotoCallback? _customPreparePodPhoto;
  final String Function()? _savedPlaceIdGenerator;
  final DateTime Function() _clock;

  bool get hasCustomStream => _customWatchRawAssignedOrders != null;

  /// Streams active `DELIVERING` orders and unacknowledged mid-delivery
  /// `CANCELLED` orders assigned to [shipperUid], using the deployed composite
  /// index (`assignedTo ASC` + `status ASC` + `scheduledAt ASC`).
  Stream<AssignedDeliverySnapshot> watchAssignedOrders(String shipperUid) {
    final normalizedUid = shipperUid.trim();
    if (normalizedUid.isEmpty) {
      return Stream<AssignedDeliverySnapshot>.value(
        AssignedDeliverySnapshot(
          deliveringOrders: const <Order>[],
          cancelledAlertOrders: const <Order>[],
        ),
      );
    }

    final customFactory = _customWatchRawAssignedOrders;
    if (customFactory != null) {
      return customFactory(normalizedUid).map(
        (orders) => partitionAssignedOrders(
          orders,
          shipperUid: normalizedUid,
          now: _clock(),
        ),
      );
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    final deliveringStream = _watchByStatus(
      firestore: firestore,
      shipperUid: normalizedUid,
      status: OrderStatus.delivering,
    );
    final cancelledStream = _watchByStatus(
      firestore: firestore,
      shipperUid: normalizedUid,
      status: OrderStatus.cancelled,
    );

    return _combineLatestOrderStreams(
      deliveringStream: deliveringStream,
      cancelledStream: cancelledStream,
      shipperUid: normalizedUid,
    );
  }

  Stream<List<Order>> _watchByStatus({
    required FirebaseFirestore firestore,
    required String shipperUid,
    required OrderStatus status,
  }) {
    return firestore
        .collection(FirestoreCollections.orders)
        .where('assignedTo', isEqualTo: shipperUid)
        .where('status', isEqualTo: status.firestoreValue)
        .orderBy('scheduledAt', descending: false)
        .snapshots()
        .map((snapshot) {
          final parsed = <Order>[];
          for (final doc in snapshot.docs) {
            try {
              parsed.add(Order.fromFirestore(doc));
            } catch (error) {
              debugPrint(
                'DeliveryRepository: skipping malformed order ${doc.id}: $error',
              );
            }
          }
          return parsed;
        });
  }

  Stream<AssignedDeliverySnapshot> _combineLatestOrderStreams({
    required Stream<List<Order>> deliveringStream,
    required Stream<List<Order>> cancelledStream,
    required String shipperUid,
  }) {
    late StreamController<AssignedDeliverySnapshot> controller;
    StreamSubscription<List<Order>>? deliveringSub;
    StreamSubscription<List<Order>>? cancelledSub;
    var latestDelivering = const <Order>[];
    var latestCancelled = const <Order>[];
    var hasDelivering = false;

    void emitCombined() {
      if (!hasDelivering || controller.isClosed) {
        return;
      }
      controller.add(
        partitionAssignedOrders(
          <Order>[...latestDelivering, ...latestCancelled],
          shipperUid: shipperUid,
          now: _clock(),
        ),
      );
    }

    controller = StreamController<AssignedDeliverySnapshot>(
      onListen: () {
        deliveringSub = deliveringStream.listen(
          (orders) {
            latestDelivering = orders;
            hasDelivering = true;
            emitCombined();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          },
        );
        cancelledSub = cancelledStream.listen(
          (orders) {
            latestCancelled = orders;
            emitCombined();
          },
          onError: (Object _) {
            // Cancelled alert query is secondary; never break active route.
          },
        );
      },
      onCancel: () async {
        await deliveringSub?.cancel();
        await cancelledSub?.cancel();
        if (!controller.isClosed) {
          await controller.close();
        }
      },
    );

    return controller.stream;
  }

  /// Returns an order to `PENDING` (`assignedTo = null`, `assignedToName = null`)
  /// when the shipper accidentally claimed it or has an urgent interruption.
  ///
  /// Works offline via Firestore Offline Persistence.
  Future<void> returnOrderToPending({
    required Order order,
    required String shipperUid,
  }) async {
    final trimmedUid = shipperUid.trim();
    if (trimmedUid.isEmpty) {
      throw StateError('Phiên đăng nhập không hợp lệ.');
    }
    final nowUtc = _clock().toUtc();
    await _updateOrderFields(order.id, <String, dynamic>{
      'status': OrderStatus.pending.firestoreValue,
      'assignedTo': null,
      'assignedToName': null,
      'lastAlertMessage': null,
      'updatedBy': trimmedUid,
      'updatedAt': Timestamp.fromDate(nowUtc),
    });
  }

  /// Clears `lastAlertMessage` after the shipper reads a mid-delivery edit alert.
  Future<void> acknowledgeOrderAlert({
    required Order order,
    required String shipperUid,
  }) async {
    final trimmedUid = shipperUid.trim();
    if (trimmedUid.isEmpty) {
      throw StateError('Phiên đăng nhập không hợp lệ.');
    }
    final nowUtc = _clock().toUtc();
    await _updateOrderFields(order.id, <String, dynamic>{
      'lastAlertMessage': null,
      'updatedBy': trimmedUid,
      'updatedAt': Timestamp.fromDate(nowUtc),
    });
  }

  /// Detaches a cancelled order from this shipper's route once acknowledged.
  Future<void> dismissCancelledOrder({
    required Order order,
    required String shipperUid,
  }) async {
    final trimmedUid = shipperUid.trim();
    if (trimmedUid.isEmpty) {
      throw StateError('Phiên đăng nhập không hợp lệ.');
    }
    final nowUtc = _clock().toUtc();
    await _updateOrderFields(order.id, <String, dynamic>{
      'assignedTo': null,
      'assignedToName': null,
      'updatedBy': trimmedUid,
      'updatedAt': Timestamp.fromDate(nowUtc),
    });
  }

  /// Marks [order] as `DELIVERED`, queues optional POD photo (`<= 250KB`) in
  /// [PendingUploadQueue] for offline-safe upload, and optionally saves the
  /// doorstep GPS coordinates into `saved_places` (`SHIPPER_VERIFIED`).
  Future<CompleteDeliveryResult> completeDelivery({
    required Order order,
    required String shipperUid,
    File? podPhotoFile,
    bool saveDoorstepToSavedPlaces = false,
    LatLng? currentGps,
    String? customPlaceName,
  }) async {
    final trimmedUid = shipperUid.trim();
    if (trimmedUid.isEmpty) {
      throw StateError('Phiên đăng nhập không hợp lệ.');
    }

    final nowUtc = _clock().toUtc();

    // 1. Enqueue POD photo into offline-resilient PendingUploadQueue FIRST so
    //    even if the app closes right after marking DELIVERED, the POD is safe.
    var podQueued = false;
    if (podPhotoFile != null) {
      final prepared = await _preparePodPhoto(
        orderId: order.id,
        sourceFile: podPhotoFile,
      );
      await _enqueuePodPhoto(
        orderId: order.id,
        localFilePath: prepared.localFilePath,
        contentType: prepared.contentType,
      );
      podQueued = true;
    }

    // 2. Mark order as DELIVERED (queued automatically by Firestore offline cache).
    await _updateOrderFields(order.id, <String, dynamic>{
      'status': OrderStatus.delivered.firestoreValue,
      'deliveredAt': Timestamp.fromDate(nowUtc),
      'lastAlertMessage': null,
      'updatedBy': trimmedUid,
      'updatedAt': Timestamp.fromDate(nowUtc),
    });

    // 3. Optionally save verified doorstep coordinates into `saved_places` (No TTL).
    SavedPlace? savedPlace;
    if (saveDoorstepToSavedPlaces) {
      final doorstepCoord = _resolveDoorstepCoordinate(
        currentGps: currentGps,
        order: order,
      );
      if (doorstepCoord != null) {
        final placeId = _generateSavedPlaceId();
        final resolvedName = _resolvePlaceName(
          customPlaceName: customPlaceName,
          order: order,
        );
        final place = SavedPlace.create(
          id: placeId,
          phone: _trimOrNull(order.recipientPhone),
          placeName: resolvedName,
          addressText: order.addressText.trim(),
          lat: doorstepCoord.latitude,
          lng: doorstepCoord.longitude,
          coordSource: CoordSource.shipperVerified,
          note: _trimOrNull(order.note),
          updatedAt: nowUtc,
        );
        await _saveDoorstepPlace(place);
        savedPlace = place;
      }
    }

    return CompleteDeliveryResult(
      orderId: order.id,
      deliveredAtUtc: nowUtc,
      podQueued: podQueued,
      savedPlace: savedPlace,
    );
  }

  Future<({String localFilePath, String contentType})> _preparePodPhoto({
    required String orderId,
    required File sourceFile,
  }) async {
    final customPrepare = _customPreparePodPhoto;
    if (customPrepare != null) {
      return customPrepare(orderId: orderId, sourceFile: sourceFile);
    }

    // Copy/compress to a durable POD file in system temp so camera cache
    // cleanup cannot wipe it before upload finishes when back online.
    final rawBytes = await sourceFile.readAsBytes();
    Uint8List bytesToStore = rawBytes;
    var contentType = inferImageContentType(sourceFile.path);

    if (rawBytes.length > kMaxCompressedImageBytes) {
      final compressed = await _imageCompressor.compressBytes(
        rawBytes,
        maxBytes: kMaxCompressedImageBytes,
        format: CompressFormat.webp,
      );
      bytesToStore = compressed.bytes;
      contentType = compressed.mimeType;
    }

    final ext = contentType == 'image/jpeg'
        ? 'jpg'
        : contentType == 'image/png'
            ? 'png'
            : 'webp';
    final sanitizedId = orderId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final podDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}flower_ship_pod_queue',
    );
    if (!await podDir.exists()) {
      await podDir.create(recursive: true);
    }
    final targetFile = File(
      '${podDir.path}${Platform.pathSeparator}pod_${sanitizedId}_${_clock().millisecondsSinceEpoch}.$ext',
    );
    await targetFile.writeAsBytes(bytesToStore, flush: true);
    return (localFilePath: targetFile.path, contentType: contentType);
  }

  Future<void> _enqueuePodPhoto({
    required String orderId,
    required String localFilePath,
    required String contentType,
  }) async {
    final customEnqueue = _customEnqueuePodPhoto;
    if (customEnqueue != null) {
      await customEnqueue(
        orderId: orderId,
        localFilePath: localFilePath,
        contentType: contentType,
      );
      return;
    }

    final queue = _pendingUploadQueue;
    if (queue == null) {
      return;
    }
    await queue.enqueue(
      orderId: orderId,
      localFilePath: localFilePath,
      contentType: contentType,
    );
    // Fire-and-forget immediate upload attempt; if offline, queue auto-retries
    // when connectivity_plus reports network restoration.
    unawaited(queue.processQueue());
  }

  Future<void> _updateOrderFields(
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

  Future<void> _saveDoorstepPlace(SavedPlace place) async {
    final customSave = _customSaveDoorstepPlace;
    if (customSave != null) {
      await customSave(place);
      return;
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    await firestore
        .collection(FirestoreCollections.savedPlaces)
        .doc(place.id)
        .set(place.toFirestore());
  }

  String _generateSavedPlaceId() {
    final customGen = _savedPlaceIdGenerator;
    if (customGen != null) {
      return customGen();
    }
    final firestore = _firestore ?? FirebaseFirestore.instance;
    return firestore.collection(FirestoreCollections.savedPlaces).doc().id;
  }

  LatLng? _resolveDoorstepCoordinate({
    required LatLng? currentGps,
    required Order order,
  }) {
    if (currentGps != null &&
        currentGps.latitude.isFinite &&
        currentGps.longitude.isFinite) {
      return currentGps;
    }
    if (order.hasCoordinates) {
      return LatLng(order.lat!, order.lng!);
    }
    return null;
  }

  String _resolvePlaceName({
    required String? customPlaceName,
    required Order order,
  }) {
    final custom = _trimOrNull(customPlaceName);
    if (custom != null) {
      return custom;
    }
    final recipient = _trimOrNull(order.recipientName);
    if (recipient != null) {
      return recipient;
    }
    return order.addressText.trim();
  }

  String? _trimOrNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
