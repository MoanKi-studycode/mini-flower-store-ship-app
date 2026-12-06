import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Flower delivery order stored in `orders/{orderId}` (TTL 15 days on `expireAt`).
@immutable
class Order {
  const Order({
    required this.id,
    required this.createdBy,
    required this.createdByName,
    this.updatedBy,
    this.assignedTo,
    this.assignedToName,
    required this.status,
    required this.flowerType,
    this.bannerText,
    this.flowerPhotoUrl,
    this.podPhotoUrl,
    this.recipientName,
    this.recipientPhone,
    required this.addressText,
    this.lat,
    this.lng,
    this.coordSource,
    required this.deliveryTimeMode,
    required this.scheduledAt,
    required this.paymentStatus,
    required this.codAmount,
    this.note,
    this.cancelReason,
    this.lastAlertMessage,
    this.deliveredAt,
    required this.createdAt,
    required this.updatedAt,
    required this.expireAt,
  });

  /// Creates a new `PENDING` order with `expireAt = createdAt + 15 days` (UTC).
  ///
  /// Automatically normalizes `codAmount` to `0` when `paymentStatus` is
  /// [PaymentStatus.paidTransfer] to satisfy `firestore.rules`.
  factory Order.createNew({
    required String id,
    required String createdBy,
    required String createdByName,
    String? assignedTo,
    String? assignedToName,
    required FlowerType flowerType,
    String? bannerText,
    String? flowerPhotoUrl,
    String? recipientName,
    String? recipientPhone,
    required String addressText,
    double? lat,
    double? lng,
    CoordSource? coordSource,
    required DeliveryTimeMode deliveryTimeMode,
    required DateTime scheduledAt,
    required PaymentStatus paymentStatus,
    int codAmount = 0,
    String? note,
    DateTime? createdAt,
  }) {
    if (addressText.trim().isEmpty) {
      throw ArgumentError.value(addressText, 'addressText', 'Cannot be empty.');
    }
    validateOptionalLatLngPair(lat, lng);

    final effectiveCod =
        paymentStatus == PaymentStatus.paidTransfer ? 0 : codAmount;
    validateCodAmount(effectiveCod, paymentStatus);

    final createdUtc = (createdAt ?? DateTime.now()).toUtc();
    return Order(
      id: id,
      createdBy: createdBy,
      createdByName: createdByName,
      updatedBy: createdBy,
      assignedTo: assignedTo,
      assignedToName: assignedToName,
      status: OrderStatus.pending,
      flowerType: flowerType,
      bannerText: bannerText,
      flowerPhotoUrl: flowerPhotoUrl,
      podPhotoUrl: null,
      recipientName: recipientName,
      recipientPhone: recipientPhone,
      addressText: addressText,
      lat: lat,
      lng: lng,
      coordSource: coordSource,
      deliveryTimeMode: deliveryTimeMode,
      scheduledAt: scheduledAt.toUtc(),
      paymentStatus: paymentStatus,
      codAmount: effectiveCod,
      note: note,
      cancelReason: null,
      lastAlertMessage: null,
      deliveredAt: null,
      createdAt: createdUtc,
      updatedAt: createdUtc,
      expireAt: calculateExpireAt(createdUtc),
    );
  }

  factory Order.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    if (data == null) {
      throw StateError('Order document "${doc.id}" has no data.');
    }
    return Order.fromMap(data, id: doc.id);
  }

  factory Order.fromMap(Map<String, dynamic> data, {String? id}) {
    final rawId = parseOptionalString(data, 'id');
    final resolvedId = (rawId != null && rawId.trim().isNotEmpty) ? rawId : id;
    if (resolvedId == null || resolvedId.trim().isEmpty) {
      throw const FormatException('Missing required field "id" on Order.');
    }

    final lat = parseOptionalDouble(data, 'lat');
    final lng = parseOptionalDouble(data, 'lng');
    validateOptionalLatLngPair(lat, lng);

    final rawCoordSource = parseOptionalString(data, 'coordSource');
    final coordSource = rawCoordSource == null
        ? null
        : CoordSource.fromFirestore(rawCoordSource);

    final paymentStatus = PaymentStatus.fromFirestore(data['paymentStatus']);
    final codAmount = parseRequiredInt(data, 'codAmount');
    validateCodAmount(codAmount, paymentStatus);

    return Order(
      id: resolvedId,
      createdBy: parseRequiredString(data, 'createdBy'),
      createdByName:
          parseOptionalString(data, 'createdByName') ?? 'Người nhà',
      updatedBy: parseOptionalString(data, 'updatedBy'),
      assignedTo: parseOptionalString(data, 'assignedTo'),
      assignedToName: parseOptionalString(data, 'assignedToName'),
      status: OrderStatus.fromFirestore(data['status']),
      flowerType: FlowerType.fromFirestore(data['flowerType']),
      bannerText: parseOptionalString(data, 'bannerText'),
      flowerPhotoUrl: parseOptionalString(data, 'flowerPhotoUrl'),
      podPhotoUrl: parseOptionalString(data, 'podPhotoUrl'),
      recipientName: parseOptionalString(data, 'recipientName'),
      recipientPhone: parseOptionalString(data, 'recipientPhone'),
      addressText: parseRequiredString(data, 'addressText'),
      lat: lat,
      lng: lng,
      coordSource: coordSource,
      deliveryTimeMode: DeliveryTimeMode.fromFirestore(data['deliveryTimeMode']),
      scheduledAt: parseRequiredDateTime(data, 'scheduledAt'),
      paymentStatus: paymentStatus,
      codAmount: codAmount,
      note: parseOptionalString(data, 'note'),
      cancelReason: parseOptionalString(data, 'cancelReason'),
      lastAlertMessage: parseOptionalString(data, 'lastAlertMessage'),
      deliveredAt: parseOptionalDateTime(data, 'deliveredAt'),
      createdAt: parseRequiredDateTime(data, 'createdAt'),
      updatedAt: parseRequiredDateTime(data, 'updatedAt'),
      expireAt: parseRequiredDateTime(data, 'expireAt'),
    );
  }

  /// Computes `expireAt = createdAt + 15 days` in UTC for Firestore TTL Policy.
  static DateTime calculateExpireAt(DateTime createdAt) =>
      computeOrderExpireAt(createdAt);

  final String id;
  final String createdBy;
  final String createdByName;
  final String? updatedBy;
  final String? assignedTo;
  final String? assignedToName;
  final OrderStatus status;
  final FlowerType flowerType;
  final String? bannerText;
  final String? flowerPhotoUrl;
  final String? podPhotoUrl;
  final String? recipientName;
  final String? recipientPhone;
  final String addressText;
  final double? lat;
  final double? lng;
  final CoordSource? coordSource;
  final DeliveryTimeMode deliveryTimeMode;
  final DateTime scheduledAt;
  final PaymentStatus paymentStatus;

  /// Cash-on-delivery amount in VND (strictly `int`, never `double`).
  final int codAmount;

  /// Formatted COD string for display (e.g. `800.000đ`).
  String get formattedCodAmount => formatVndAmount(codAmount);

  final String? note;
  final String? cancelReason;
  final String? lastAlertMessage;
  final DateTime? deliveredAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime expireAt;

  bool get hasCoordinates => lat != null && lng != null;

  bool isExpiredAt(DateTime now) => !expireAt.isAfter(now.toUtc());

  /// Checks `expireAt` falls inside the `[14d, 16d]` window in `firestore.rules`.
  bool get hasValidExpireAtWindow {
    final createdUtc = createdAt.toUtc();
    final expireUtc = expireAt.toUtc();
    final minExpire = createdUtc.add(const Duration(days: 14));
    final maxExpire = createdUtc.add(const Duration(days: 16));
    return !expireUtc.isBefore(minExpire) && !expireUtc.isAfter(maxExpire);
  }

  /// Validates invariants matching `firestore.rules` and serializes for Firestore.
  Map<String, dynamic> toFirestore() {
    if (addressText.trim().isEmpty) {
      throw ArgumentError.value(addressText, 'addressText', 'Cannot be empty.');
    }
    validateOptionalLatLngPair(lat, lng);
    validateCodAmount(codAmount, paymentStatus);
    if (!hasValidExpireAtWindow) {
      throw ArgumentError.value(
        expireAt,
        'expireAt',
        'expireAt must be within 14 to 16 days after createdAt.',
      );
    }

    return <String, dynamic>{
      'id': id,
      'createdBy': createdBy,
      'createdByName': createdByName,
      'updatedBy': updatedBy,
      'assignedTo': assignedTo,
      'assignedToName': assignedToName,
      'status': status.firestoreValue,
      'flowerType': flowerType.firestoreValue,
      'bannerText': bannerText,
      'flowerPhotoUrl': flowerPhotoUrl,
      'podPhotoUrl': podPhotoUrl,
      'recipientName': recipientName,
      'recipientPhone': recipientPhone,
      'addressText': addressText,
      'lat': lat,
      'lng': lng,
      'coordSource': coordSource?.firestoreValue,
      'deliveryTimeMode': deliveryTimeMode.firestoreValue,
      'scheduledAt': Timestamp.fromDate(scheduledAt.toUtc()),
      'paymentStatus': paymentStatus.firestoreValue,
      'codAmount': codAmount,
      'note': note,
      'cancelReason': cancelReason,
      'lastAlertMessage': lastAlertMessage,
      'deliveredAt':
          deliveredAt == null ? null : Timestamp.fromDate(deliveredAt!.toUtc()),
      'createdAt': Timestamp.fromDate(createdAt.toUtc()),
      'updatedAt': Timestamp.fromDate(updatedAt.toUtc()),
      'expireAt': Timestamp.fromDate(expireAt.toUtc()),
    };
  }

  Order copyWith({
    String? id,
    String? createdBy,
    String? createdByName,
    Object? updatedBy = _unset,
    Object? assignedTo = _unset,
    Object? assignedToName = _unset,
    OrderStatus? status,
    FlowerType? flowerType,
    Object? bannerText = _unset,
    Object? flowerPhotoUrl = _unset,
    Object? podPhotoUrl = _unset,
    Object? recipientName = _unset,
    Object? recipientPhone = _unset,
    String? addressText,
    Object? lat = _unset,
    Object? lng = _unset,
    Object? coordSource = _unset,
    DeliveryTimeMode? deliveryTimeMode,
    DateTime? scheduledAt,
    PaymentStatus? paymentStatus,
    int? codAmount,
    Object? note = _unset,
    Object? cancelReason = _unset,
    Object? lastAlertMessage = _unset,
    Object? deliveredAt = _unset,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? expireAt,
  }) {
    final nextPaymentStatus = paymentStatus ?? this.paymentStatus;
    final nextCodAmount = codAmount ??
        (nextPaymentStatus == PaymentStatus.paidTransfer ? 0 : this.codAmount);

    return Order(
      id: id ?? this.id,
      createdBy: createdBy ?? this.createdBy,
      createdByName: createdByName ?? this.createdByName,
      updatedBy: identical(updatedBy, _unset)
          ? this.updatedBy
          : updatedBy as String?,
      assignedTo: identical(assignedTo, _unset)
          ? this.assignedTo
          : assignedTo as String?,
      assignedToName: identical(assignedToName, _unset)
          ? this.assignedToName
          : assignedToName as String?,
      status: status ?? this.status,
      flowerType: flowerType ?? this.flowerType,
      bannerText: identical(bannerText, _unset)
          ? this.bannerText
          : bannerText as String?,
      flowerPhotoUrl: identical(flowerPhotoUrl, _unset)
          ? this.flowerPhotoUrl
          : flowerPhotoUrl as String?,
      podPhotoUrl: identical(podPhotoUrl, _unset)
          ? this.podPhotoUrl
          : podPhotoUrl as String?,
      recipientName: identical(recipientName, _unset)
          ? this.recipientName
          : recipientName as String?,
      recipientPhone: identical(recipientPhone, _unset)
          ? this.recipientPhone
          : recipientPhone as String?,
      addressText: addressText ?? this.addressText,
      lat: identical(lat, _unset) ? this.lat : lat as double?,
      lng: identical(lng, _unset) ? this.lng : lng as double?,
      coordSource: identical(coordSource, _unset)
          ? this.coordSource
          : coordSource as CoordSource?,
      deliveryTimeMode: deliveryTimeMode ?? this.deliveryTimeMode,
      scheduledAt: scheduledAt ?? this.scheduledAt,
      paymentStatus: nextPaymentStatus,
      codAmount: nextCodAmount,
      note: identical(note, _unset) ? this.note : note as String?,
      cancelReason: identical(cancelReason, _unset)
          ? this.cancelReason
          : cancelReason as String?,
      lastAlertMessage: identical(lastAlertMessage, _unset)
          ? this.lastAlertMessage
          : lastAlertMessage as String?,
      deliveredAt: identical(deliveredAt, _unset)
          ? this.deliveredAt
          : deliveredAt as DateTime?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      expireAt: expireAt ?? this.expireAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Order &&
            id == other.id &&
            createdBy == other.createdBy &&
            createdByName == other.createdByName &&
            updatedBy == other.updatedBy &&
            assignedTo == other.assignedTo &&
            assignedToName == other.assignedToName &&
            status == other.status &&
            flowerType == other.flowerType &&
            bannerText == other.bannerText &&
            flowerPhotoUrl == other.flowerPhotoUrl &&
            podPhotoUrl == other.podPhotoUrl &&
            recipientName == other.recipientName &&
            recipientPhone == other.recipientPhone &&
            addressText == other.addressText &&
            lat == other.lat &&
            lng == other.lng &&
            coordSource == other.coordSource &&
            deliveryTimeMode == other.deliveryTimeMode &&
            scheduledAt.toUtc() == other.scheduledAt.toUtc() &&
            paymentStatus == other.paymentStatus &&
            codAmount == other.codAmount &&
            note == other.note &&
            cancelReason == other.cancelReason &&
            lastAlertMessage == other.lastAlertMessage &&
            deliveredAt?.toUtc() == other.deliveredAt?.toUtc() &&
            createdAt.toUtc() == other.createdAt.toUtc() &&
            updatedAt.toUtc() == other.updatedAt.toUtc() &&
            expireAt.toUtc() == other.expireAt.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
    id,
    createdBy,
    createdByName,
    updatedBy,
    assignedTo,
    assignedToName,
    status,
    flowerType,
    bannerText,
    flowerPhotoUrl,
    podPhotoUrl,
    recipientName,
    recipientPhone,
    addressText,
    lat,
    lng,
    coordSource,
    deliveryTimeMode,
    scheduledAt.toUtc(),
    paymentStatus,
    codAmount,
    note,
    cancelReason,
    lastAlertMessage,
    deliveredAt?.toUtc(),
    createdAt.toUtc(),
    updatedAt.toUtc(),
    expireAt.toUtc(),
  ]);

  @override
  String toString() =>
      'Order(id: $id, status: ${status.firestoreValue}, '
      'flowerType: ${flowerType.firestoreValue}, codAmount: $codAmount)';
}
