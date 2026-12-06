import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Family member profile stored in `family_members/{uid}` (no TTL).
@immutable
class FamilyMember {
  const FamilyMember({
    required this.uid,
    required this.displayName,
    required this.phone,
    this.fcmToken,
    required this.isActive,
    required this.createdAt,
    this.updatedAt,
  });

  factory FamilyMember.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    if (data == null) {
      throw StateError('FamilyMember document "${doc.id}" has no data.');
    }
    return FamilyMember.fromMap(data, uid: doc.id);
  }

  factory FamilyMember.fromMap(Map<String, dynamic> data, {String? uid}) {
    final rawUid = parseOptionalString(data, 'uid');
    final resolvedUid =
        (rawUid != null && rawUid.trim().isNotEmpty) ? rawUid : uid;
    if (resolvedUid == null || resolvedUid.trim().isEmpty) {
      throw const FormatException('Missing required field "uid" on FamilyMember.');
    }

    return FamilyMember(
      uid: resolvedUid,
      displayName: parseRequiredString(data, 'displayName'),
      phone: parseRequiredString(data, 'phone'),
      fcmToken: parseOptionalString(data, 'fcmToken'),
      isActive: parseRequiredBool(data, 'isActive'),
      createdAt: parseRequiredDateTime(data, 'createdAt'),
      updatedAt: parseOptionalDateTime(data, 'updatedAt'),
    );
  }

  final String uid;
  final String displayName;
  final String phone;
  final String? fcmToken;
  final bool isActive;
  final DateTime createdAt;
  final DateTime? updatedAt;

  /// Serializes all fields to the Firestore schema defined in `ARCHITECTURE.md`.
  Map<String, dynamic> toFirestore() {
    return <String, dynamic>{
      'uid': uid,
      'displayName': displayName,
      'phone': phone,
      'fcmToken': fcmToken,
      'isActive': isActive,
      'createdAt': Timestamp.fromDate(createdAt.toUtc()),
      if (updatedAt != null) 'updatedAt': Timestamp.fromDate(updatedAt!.toUtc()),
    };
  }

  /// Update payload allowed by `firestore.rules` for self-refreshing FCM token.
  static Map<String, dynamic> toFcmTokenUpdatePayload({
    required String? fcmToken,
    required DateTime updatedAt,
  }) {
    return <String, dynamic>{
      'fcmToken': fcmToken,
      'updatedAt': Timestamp.fromDate(updatedAt.toUtc()),
    };
  }

  FamilyMember copyWith({
    String? uid,
    String? displayName,
    String? phone,
    Object? fcmToken = _unset,
    bool? isActive,
    DateTime? createdAt,
    Object? updatedAt = _unset,
  }) {
    return FamilyMember(
      uid: uid ?? this.uid,
      displayName: displayName ?? this.displayName,
      phone: phone ?? this.phone,
      fcmToken:
          identical(fcmToken, _unset) ? this.fcmToken : fcmToken as String?,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: identical(updatedAt, _unset)
          ? this.updatedAt
          : updatedAt as DateTime?,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FamilyMember &&
            uid == other.uid &&
            displayName == other.displayName &&
            phone == other.phone &&
            fcmToken == other.fcmToken &&
            isActive == other.isActive &&
            createdAt.toUtc() == other.createdAt.toUtc() &&
            updatedAt?.toUtc() == other.updatedAt?.toUtc();
  }

  @override
  int get hashCode => Object.hash(
    uid,
    displayName,
    phone,
    fcmToken,
    isActive,
    createdAt.toUtc(),
    updatedAt?.toUtc(),
  );

  /// Masks raw `fcmToken` to avoid leaking device push tokens in logs.
  @override
  String toString() =>
      'FamilyMember(uid: $uid, displayName: $displayName, phone: $phone, '
      'isActive: $isActive, hasFcmToken: ${fcmToken != null && fcmToken!.isNotEmpty})';
}
