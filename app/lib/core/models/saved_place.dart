import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Saved customer/venue coordinate stored in `saved_places/{placeId}` (no TTL).
@immutable
class SavedPlace {
  SavedPlace({
    required this.id,
    this.phone,
    required this.placeName,
    required this.addressText,
    required this.lat,
    required this.lng,
    this.coordSource,
    this.note,
    List<String> searchKeywords = const <String>[],
    required this.updatedAt,
  }) : searchKeywords = List<String>.unmodifiable(searchKeywords);

  /// Creates a [SavedPlace] with auto-generated `searchKeywords` and UTC `updatedAt`.
  factory SavedPlace.create({
    required String id,
    String? phone,
    required String placeName,
    required String addressText,
    required double lat,
    required double lng,
    CoordSource? coordSource,
    String? note,
    DateTime? updatedAt,
  }) {
    validateLatLng(lat, lng);
    return SavedPlace(
      id: id,
      phone: phone,
      placeName: placeName,
      addressText: addressText,
      lat: lat,
      lng: lng,
      coordSource: coordSource,
      note: note,
      searchKeywords: buildSearchKeywords(
        placeName: placeName,
        phone: phone,
        addressText: addressText,
      ),
      updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
    );
  }

  factory SavedPlace.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    if (data == null) {
      throw StateError('SavedPlace document "${doc.id}" has no data.');
    }
    return SavedPlace.fromMap(data, id: doc.id);
  }

  factory SavedPlace.fromMap(Map<String, dynamic> data, {String? id}) {
    final rawId = parseOptionalString(data, 'id');
    final resolvedId = (rawId != null && rawId.trim().isNotEmpty) ? rawId : id;
    if (resolvedId == null || resolvedId.trim().isEmpty) {
      throw const FormatException('Missing required field "id" on SavedPlace.');
    }

    final lat = parseRequiredDouble(data, 'lat');
    final lng = parseRequiredDouble(data, 'lng');
    validateLatLng(lat, lng);

    final rawCoordSource = parseOptionalString(data, 'coordSource');
    final coordSource = rawCoordSource == null
        ? null
        : CoordSource.fromFirestore(rawCoordSource);

    return SavedPlace(
      id: resolvedId,
      phone: parseOptionalString(data, 'phone'),
      placeName: parseRequiredString(data, 'placeName'),
      addressText: parseRequiredString(data, 'addressText'),
      lat: lat,
      lng: lng,
      coordSource: coordSource,
      note: parseOptionalString(data, 'note'),
      searchKeywords: parseStringList(data, 'searchKeywords'),
      updatedAt: parseRequiredDateTime(data, 'updatedAt'),
    );
  }

  final String id;
  final String? phone;
  final String placeName;
  final String addressText;
  final double lat;
  final double lng;
  final CoordSource? coordSource;
  final String? note;
  final List<String> searchKeywords;
  final DateTime updatedAt;

  /// Validates invariants matching `firestore.rules` and serializes for Firestore.
  Map<String, dynamic> toFirestore() {
    if (placeName.trim().isEmpty) {
      throw ArgumentError.value(placeName, 'placeName', 'Cannot be empty.');
    }
    if (addressText.trim().isEmpty) {
      throw ArgumentError.value(addressText, 'addressText', 'Cannot be empty.');
    }
    validateLatLng(lat, lng);
    if (searchKeywords.length > kMaxSearchKeywords) {
      throw RangeError(
        'searchKeywords cannot exceed $kMaxSearchKeywords items '
        '(got ${searchKeywords.length}).',
      );
    }

    return <String, dynamic>{
      'id': id,
      'phone': phone,
      'placeName': placeName,
      'addressText': addressText,
      'lat': lat,
      'lng': lng,
      'coordSource': coordSource?.firestoreValue,
      'note': note,
      'searchKeywords': List<String>.from(searchKeywords),
      'updatedAt': Timestamp.fromDate(updatedAt.toUtc()),
    };
  }

  SavedPlace copyWith({
    String? id,
    Object? phone = _unset,
    String? placeName,
    String? addressText,
    double? lat,
    double? lng,
    Object? coordSource = _unset,
    Object? note = _unset,
    List<String>? searchKeywords,
    DateTime? updatedAt,
  }) {
    return SavedPlace(
      id: id ?? this.id,
      phone: identical(phone, _unset) ? this.phone : phone as String?,
      placeName: placeName ?? this.placeName,
      addressText: addressText ?? this.addressText,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      coordSource: identical(coordSource, _unset)
          ? this.coordSource
          : coordSource as CoordSource?,
      note: identical(note, _unset) ? this.note : note as String?,
      searchKeywords: searchKeywords ?? this.searchKeywords,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SavedPlace &&
            id == other.id &&
            phone == other.phone &&
            placeName == other.placeName &&
            addressText == other.addressText &&
            lat == other.lat &&
            lng == other.lng &&
            coordSource == other.coordSource &&
            note == other.note &&
            listEquals(searchKeywords, other.searchKeywords) &&
            updatedAt.toUtc() == other.updatedAt.toUtc();
  }

  @override
  int get hashCode => Object.hash(
    id,
    phone,
    placeName,
    addressText,
    lat,
    lng,
    coordSource,
    note,
    Object.hashAll(searchKeywords),
    updatedAt.toUtc(),
  );

  @override
  String toString() =>
      'SavedPlace(id: $id, placeName: $placeName, lat: $lat, lng: $lng)';
}
