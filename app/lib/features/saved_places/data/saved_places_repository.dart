import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/media/pending_upload_queue.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flutter/foundation.dart';

/// Error categories raised by [SavedPlacesRepository].
enum SavedPlacesErrorCode {
  invalidForm,
  invalidCoordinates,
  saveFailed,
  deleteFailed,
}

/// Domain exception for `saved_places` CRUD operations.
@immutable
class SavedPlacesException implements Exception {
  const SavedPlacesException(this.code, this.message);

  final SavedPlacesErrorCode code;
  final String message;

  @override
  String toString() => 'SavedPlacesException(${code.name}): $message';
}

/// Form input payload for creating or updating a [SavedPlace].
@immutable
class SavedPlaceDraft {
  const SavedPlaceDraft({
    required this.placeName,
    required this.addressText,
    this.phone,
    this.note,
    required this.lat,
    required this.lng,
    this.coordSource = CoordSource.manualPin,
  });

  final String placeName;
  final String addressText;
  final String? phone;
  final String? note;
  final double? lat;
  final double? lng;
  final CoordSource coordSource;
}

/// Normalizes a search query or Vietnamese field text to lowercase ASCII
/// without diacritics (delegating to shared [stripVietnameseDiacritics]).
String normalizeSavedPlaceSearchText(String input) =>
    stripVietnameseDiacritics(input).trim();

/// Strips non-digit characters from a phone string and normalizes `+84` to `0`.
String normalizePhoneDigits(String input) =>
    normalizeVietnamesePhoneDigits(input);

/// Filters [places] by Vietnamese phone number, place name, address, note, or
/// pre-computed `searchKeywords`, sorted newest-updated first.
List<SavedPlace> filterAndSortSavedPlaces(
  Iterable<SavedPlace> places, {
  String query = '',
}) {
  final deduplicated = <String, SavedPlace>{};
  for (final place in places) {
    deduplicated[place.id] = place;
  }

  final normalizedQuery = normalizeSavedPlaceSearchText(query);
  final queryTerms = normalizedQuery
      .split(RegExp(r'[^a-z0-9]+'))
      .where((term) => term.isNotEmpty)
      .toList(growable: false);
  final queryDigits = normalizePhoneDigits(query);

  final matched = deduplicated.values.where((place) {
    if (queryTerms.isEmpty && queryDigits.isEmpty) {
      return true;
    }

    final placeDigits = normalizePhoneDigits(place.phone ?? '');
    if (queryDigits.length >= 3 &&
        placeDigits.isNotEmpty &&
        placeDigits.contains(queryDigits)) {
      return true;
    }

    final haystack = <String>[
      normalizeSavedPlaceSearchText(place.placeName),
      normalizeSavedPlaceSearchText(place.addressText),
      normalizeSavedPlaceSearchText(place.phone ?? ''),
      placeDigits,
      normalizeSavedPlaceSearchText(place.note ?? ''),
      ...place.searchKeywords.map(normalizeSavedPlaceSearchText),
    ].join(' ');

    return queryTerms.every((term) => haystack.contains(term));
  }).toList(growable: true);

  matched.sort((a, b) {
    final updatedCmp = b.updatedAt.toUtc().compareTo(a.updatedAt.toUtc());
    if (updatedCmp != 0) {
      return updatedCmp;
    }
    final nameCmp = normalizeSavedPlaceSearchText(
      a.placeName,
    ).compareTo(normalizeSavedPlaceSearchText(b.placeName));
    if (nameCmp != 0) {
      return nameCmp;
    }
    return a.id.compareTo(b.id);
  });

  return List<SavedPlace>.unmodifiable(matched);
}

/// Injectable raw stream of saved places for testing without Firestore mocks.
typedef RawSavedPlacesStreamFactory = Stream<List<SavedPlace>> Function();

/// Injectable writer for creating/updating a [SavedPlace].
typedef WriteSavedPlaceCallback = Future<void> Function(SavedPlace place);

/// Injectable deleter for removing a saved place by ID.
typedef DeleteSavedPlaceCallback = Future<void> Function(String placeId);

/// Injectable connectivity checker for offline-safe Firestore writes.
typedef SavedPlacesConnectivityChecker =
    Future<List<ConnectivityResult>> Function();

/// Manages long-term CRUD operations on Cloud Firestore collection `saved_places`
/// (explicitly exempt from the 15-day TTL policy).
class SavedPlacesRepository {
  SavedPlacesRepository({
    FirebaseFirestore? firestore,
    SavedPlacesConnectivityChecker? checkConnectivity,
    Duration serverAckTimeout = const Duration(seconds: 4),
    RawSavedPlacesStreamFactory? watchRawSavedPlaces,
    WriteSavedPlaceCallback? writeSavedPlace,
    DeleteSavedPlaceCallback? deleteSavedPlace,
    String Function()? idGenerator,
    DateTime Function()? clock,
  }) : _firestore = firestore,
       _customCheckConnectivity = checkConnectivity,
       _serverAckTimeout = serverAckTimeout,
       _customWatchRawSavedPlaces = watchRawSavedPlaces,
       _customWriteSavedPlace = writeSavedPlace,
       _customDeleteSavedPlace = deleteSavedPlace,
       _idGenerator = idGenerator,
       _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _firestore;
  final SavedPlacesConnectivityChecker? _customCheckConnectivity;
  final Duration _serverAckTimeout;
  final RawSavedPlacesStreamFactory? _customWatchRawSavedPlaces;
  final WriteSavedPlaceCallback? _customWriteSavedPlace;
  final DeleteSavedPlaceCallback? _customDeleteSavedPlace;
  final String Function()? _idGenerator;
  final DateTime Function() _clock;

  bool get hasCustomStream => _customWatchRawSavedPlaces != null;

  /// Realtime stream of all saved places sorted by `updatedAt DESC`.
  Stream<List<SavedPlace>> watchSavedPlaces() {
    final customFactory = _customWatchRawSavedPlaces;
    if (customFactory != null) {
      return customFactory().map((places) => filterAndSortSavedPlaces(places));
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    return firestore
        .collection(FirestoreCollections.savedPlaces)
        .orderBy('updatedAt', descending: true)
        .snapshots()
        .map((snapshot) {
          final parsed = <SavedPlace>[];
          for (final doc in snapshot.docs) {
            try {
              parsed.add(SavedPlace.fromFirestore(doc));
            } catch (error) {
              debugPrint(
                'SavedPlacesRepository: skipping malformed place ${doc.id}: $error',
              );
            }
          }
          return filterAndSortSavedPlaces(parsed);
        });
  }

  /// Creates and persists a new [SavedPlace] with auto-generated `searchKeywords`.
  Future<SavedPlace> createSavedPlace(SavedPlaceDraft draft) async {
    _validateDraft(draft);
    final validated = _buildValidatedPlace(
      id: _generateId(),
      draft: draft,
    );
    try {
      await _persistPlace(validated);
    } catch (_) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.saveFailed,
        'Không thể lưu địa điểm mới. Vui lòng thử lại.',
      );
    }
    return validated;
  }

  /// Updates an existing [SavedPlace] and refreshes its `searchKeywords` & `updatedAt`.
  Future<SavedPlace> updateSavedPlace({
    required SavedPlace existing,
    required SavedPlaceDraft draft,
  }) async {
    _validateDraft(draft);
    final validated = _buildValidatedPlace(
      id: existing.id,
      draft: draft,
    );
    try {
      await _persistPlace(validated);
    } catch (_) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.saveFailed,
        'Không thể cập nhật địa điểm. Vui lòng thử lại.',
      );
    }
    return validated;
  }

  /// Permanently deletes `saved_places/{placeId}` from Firestore.
  Future<void> deleteSavedPlace(String placeId) async {
    final trimmed = placeId.trim();
    if (trimmed.isEmpty) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.deleteFailed,
        'Mã địa điểm cần xóa không hợp lệ.',
      );
    }
    try {
      final customDelete = _customDeleteSavedPlace;
      if (customDelete != null) {
        await _awaitOfflineSafeWrite(customDelete(trimmed));
        return;
      }
      final firestore = _firestore ?? FirebaseFirestore.instance;
      await _awaitOfflineSafeWrite(
        firestore
            .collection(FirestoreCollections.savedPlaces)
            .doc(trimmed)
            .delete(),
      );
    } catch (_) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.deleteFailed,
        'Không thể xóa địa điểm lúc này. Vui lòng thử lại.',
      );
    }
  }

  void _validateDraft(SavedPlaceDraft draft) {
    if (draft.placeName.trim().isEmpty) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.invalidForm,
        'Vui lòng nhập tên địa điểm hoặc tên khách quen.',
      );
    }
    if (draft.addressText.trim().isEmpty) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.invalidForm,
        'Vui lòng nhập địa chỉ chi tiết.',
      );
    }
    final lat = draft.lat;
    final lng = draft.lng;
    if (lat == null ||
        lng == null ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      throw const SavedPlacesException(
        SavedPlacesErrorCode.invalidCoordinates,
        'Vui lòng chọn hoặc chấm ghim tọa độ hợp lệ trên bản đồ.',
      );
    }
  }

  SavedPlace _buildValidatedPlace({
    required String id,
    required SavedPlaceDraft draft,
  }) {
    _validateDraft(draft);
    final placeName = draft.placeName.trim();
    final addressText = draft.addressText.trim();
    final lat = draft.lat!;
    final lng = draft.lng!;

    final rawPhone = draft.phone?.trim();
    final phone = (rawPhone == null || rawPhone.isEmpty) ? null : rawPhone;
    final rawNote = draft.note?.trim();
    final note = (rawNote == null || rawNote.isEmpty) ? null : rawNote;

    return SavedPlace.create(
      id: id,
      phone: phone,
      placeName: placeName,
      addressText: addressText,
      lat: lat,
      lng: lng,
      coordSource: draft.coordSource,
      note: note,
      updatedAt: _clock().toUtc(),
    );
  }

  Future<void> _persistPlace(SavedPlace place) async {
    final customWrite = _customWriteSavedPlace;
    if (customWrite != null) {
      await _awaitOfflineSafeWrite(customWrite(place));
      return;
    }
    final firestore = _firestore ?? FirebaseFirestore.instance;
    await _awaitOfflineSafeWrite(
      firestore
          .collection(FirestoreCollections.savedPlaces)
          .doc(place.id)
          .set(place.toFirestore()),
    );
  }

  /// Avoids hanging UI waiting for Firestore server ACK when offline.
  Future<void> _awaitOfflineSafeWrite(Future<void> writeFuture) async {
    final online = await _isCurrentlyOnline();
    if (!online) {
      unawaited(writeFuture.catchError((Object _) {}));
      return;
    }
    await writeFuture.timeout(_serverAckTimeout, onTimeout: () {});
  }

  Future<bool> _isCurrentlyOnline() async {
    final customCheck = _customCheckConnectivity;
    if (customCheck != null) {
      try {
        return hasNetworkConnection(await customCheck());
      } catch (_) {
        return true;
      }
    }
    if (_customWriteSavedPlace != null || _customDeleteSavedPlace != null) {
      return true;
    }
    try {
      return hasNetworkConnection(await Connectivity().checkConnectivity());
    } catch (_) {
      return true;
    }
  }

  String _generateId() {
    final customGen = _idGenerator;
    if (customGen != null) {
      return customGen();
    }
    final firestore = _firestore ?? FirebaseFirestore.instance;
    return firestore.collection(FirestoreCollections.savedPlaces).doc().id;
  }
}
