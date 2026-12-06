import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flower_ship_app/core/firebase/firebase.dart';
import 'package:flower_ship_app/core/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

/// Origin of a suggested address/place in search results.
enum PlaceSuggestionSource { savedPlace, goongAutocomplete }

/// Status of a combined address search or place detail lookup.
enum GeoSearchStatus {
  ok,
  cancelled,
  offlineFallback,
  quotaExceeded,
  apiKeyMissing,
  goongError,
}

/// Unified suggestion item returned by [GoongPlacesService.searchPlaces].
@immutable
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.id,
    required this.source,
    required this.title,
    required this.subtitle,
    this.phone,
    this.note,
    this.location,
    required this.coordSource,
    this.savedPlace,
  });

  factory PlaceSuggestion.fromSavedPlace(SavedPlace place) {
    return PlaceSuggestion(
      id: place.id,
      source: PlaceSuggestionSource.savedPlace,
      title: place.placeName,
      subtitle: place.addressText,
      phone: place.phone,
      note: place.note,
      location: LatLng(place.lat, place.lng),
      coordSource: place.coordSource ?? CoordSource.savedPlace,
      savedPlace: place,
    );
  }

  final String id;
  final PlaceSuggestionSource source;
  final String title;
  final String subtitle;
  final String? phone;
  final String? note;
  final LatLng? location;
  final CoordSource coordSource;
  final SavedPlace? savedPlace;

  bool get isSavedPlace => source == PlaceSuggestionSource.savedPlace;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlaceSuggestion &&
            id == other.id &&
            source == other.source &&
            title == other.title &&
            subtitle == other.subtitle &&
            phone == other.phone &&
            note == other.note &&
            location == other.location &&
            coordSource == other.coordSource &&
            savedPlace == other.savedPlace;
  }

  @override
  int get hashCode => Object.hash(
    id,
    source,
    title,
    subtitle,
    phone,
    note,
    location,
    coordSource,
    savedPlace,
  );

  @override
  String toString() =>
      'PlaceSuggestion(id: $id, source: ${source.name}, title: $title)';
}

/// Resolved place detail with exact coordinates.
@immutable
class PlaceDetail {
  const PlaceDetail({
    required this.placeId,
    required this.name,
    required this.formattedAddress,
    required this.location,
    required this.coordSource,
  });

  final String placeId;
  final String name;
  final String formattedAddress;
  final LatLng location;
  final CoordSource coordSource;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlaceDetail &&
            placeId == other.placeId &&
            name == other.name &&
            formattedAddress == other.formattedAddress &&
            location == other.location &&
            coordSource == other.coordSource;
  }

  @override
  int get hashCode =>
      Object.hash(placeId, name, formattedAddress, location, coordSource);

  @override
  String toString() =>
      'PlaceDetail(placeId: $placeId, name: $name, location: $location)';
}

/// Result returned by [GoongPlacesService.searchPlaces].
@immutable
class PlaceSearchResult {
  PlaceSearchResult({
    required this.query,
    required List<PlaceSuggestion> suggestions,
    required this.status,
    this.warningMessage,
  }) : suggestions = List<PlaceSuggestion>.unmodifiable(suggestions);

  final String query;
  final List<PlaceSuggestion> suggestions;
  final GeoSearchStatus status;
  final String? warningMessage;

  bool get isDegraded =>
      status != GeoSearchStatus.ok && status != GeoSearchStatus.cancelled;
  bool get hasSuggestions => suggestions.isNotEmpty;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlaceSearchResult &&
            query == other.query &&
            listEquals(suggestions, other.suggestions) &&
            status == other.status &&
            warningMessage == other.warningMessage;
  }

  @override
  int get hashCode =>
      Object.hash(query, Object.hashAll(suggestions), status, warningMessage);

  @override
  String toString() =>
      'PlaceSearchResult(query: $query, count: ${suggestions.length}, '
      'status: ${status.name})';
}

/// Result returned by [GoongPlacesService.getPlaceDetail] / `resolveSuggestion`.
@immutable
class PlaceDetailResult {
  const PlaceDetailResult({
    this.detail,
    required this.status,
    this.warningMessage,
  });

  final PlaceDetail? detail;
  final GeoSearchStatus status;
  final String? warningMessage;

  bool get hasDetail => detail != null;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlaceDetailResult &&
            detail == other.detail &&
            status == other.status &&
            warningMessage == other.warningMessage;
  }

  @override
  int get hashCode => Object.hash(detail, status, warningMessage);

  @override
  String toString() =>
      'PlaceDetailResult(hasDetail: $hasDetail, status: ${status.name})';
}

/// Abstraction for querying long-term `saved_places` (Firestore + offline cache).
abstract interface class SavedPlacesSearchDataSource {
  Future<List<SavedPlace>> search(String query, {int limit = 10});
}

/// Firestore implementation of [SavedPlacesSearchDataSource] using `searchKeywords`.
class FirestoreSavedPlacesDataSource implements SavedPlacesSearchDataSource {
  FirestoreSavedPlacesDataSource({required FirebaseFirestore firestore})
    : _firestore = firestore;

  final FirebaseFirestore _firestore;

  static const int _firestoreArrayContainsAnyLimit = 10;

  @override
  Future<List<SavedPlace>> search(String query, {int limit = 10}) async {
    if (limit <= 0) {
      return const <SavedPlace>[];
    }
    final tokens = buildQueryTokens(query);
    if (tokens.isEmpty) {
      return const <SavedPlace>[];
    }

    final snapshot = await _firestore
        .collection(FirestoreCollections.savedPlaces)
        .where(
          'searchKeywords',
          arrayContainsAny: tokens.take(_firestoreArrayContainsAnyLimit).toList(),
        )
        .limit(limit * 2)
        .get();

    final parsed = <SavedPlace>[];
    for (final doc in snapshot.docs) {
      try {
        parsed.add(SavedPlace.fromFirestore(doc));
      } on FormatException {
        // Ignore malformed legacy documents without breaking search.
      } on ArgumentError {
        // Ignore invalid or out-of-range fields in legacy documents.
      }
    }

    return rankSavedPlaces(parsed, query, limit: limit);
  }

  /// Normalizes free-text or phone query into search tokens (matching `saved_places`).
  static List<String> buildQueryTokens(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const <String>[];
    }
    final baseTokens = buildSearchKeywords(placeName: trimmed);
    final digitsOnly = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digitsOnly.length >= 6 && !baseTokens.contains(digitsOnly)) {
      return List<String>.unmodifiable(<String>[digitsOnly, ...baseTokens]);
    }
    return baseTokens;
  }

  /// Ranks [candidates] by exact phone match -> matched token count -> recency.
  static List<SavedPlace> rankSavedPlaces(
    List<SavedPlace> candidates,
    String query, {
    int limit = 10,
  }) {
    if (candidates.isEmpty || limit <= 0) {
      return const <SavedPlace>[];
    }
    final tokens = buildQueryTokens(query);
    final digitsQuery = query.trim().replaceAll(RegExp(r'\D'), '');

    final scored = <_ScoredSavedPlace>[];
    for (final place in candidates) {
      final placePhoneDigits = (place.phone ?? '').replaceAll(RegExp(r'\D'), '');
      final isExactPhone =
          digitsQuery.length >= 6 && placePhoneDigits == digitsQuery;
      var matchedTokens = 0;
      for (final token in tokens) {
        if (place.searchKeywords.contains(token)) {
          matchedTokens += 1;
        }
      }
      scored.add(
        _ScoredSavedPlace(
          place: place,
          isExactPhone: isExactPhone,
          matchedTokens: matchedTokens,
        ),
      );
    }

    scored.sort((_ScoredSavedPlace a, _ScoredSavedPlace b) {
      if (a.isExactPhone != b.isExactPhone) {
        return a.isExactPhone ? -1 : 1;
      }
      final tokenCmp = b.matchedTokens.compareTo(a.matchedTokens);
      if (tokenCmp != 0) {
        return tokenCmp;
      }
      return b.place.updatedAt.compareTo(a.place.updatedAt);
    });

    return scored
        .take(limit)
        .map((_ScoredSavedPlace entry) => entry.place)
        .toList(growable: false);
  }
}

class _ScoredSavedPlace {
  const _ScoredSavedPlace({
    required this.place,
    required this.isExactPhone,
    required this.matchedTokens,
  });

  final SavedPlace place;
  final bool isExactPhone;
  final int matchedTokens;
}

/// Combined address lookup service: prioritizes `saved_places` (Firestore) first,
/// then queries Goong Place Autocomplete / Place Detail with safe offline & quota fallback.
class GoongPlacesService {
  GoongPlacesService({
    required AppEnv appEnv,
    required SavedPlacesSearchDataSource savedPlacesDataSource,
    Dio? dio,
    Duration timeout = defaultTimeout,
  }) : _appEnv = appEnv,
       _savedPlacesDataSource = savedPlacesDataSource,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: baseUrl,
               connectTimeout: timeout,
               sendTimeout: timeout,
               receiveTimeout: timeout,
             ),
           );

  static const String baseUrl = 'https://rsapi.goong.io';
  static const String autocompletePath = '/Place/AutoComplete';
  static const String detailPath = '/Place/Detail';
  static const Duration defaultTimeout = Duration(milliseconds: 5000);

  final AppEnv _appEnv;
  final SavedPlacesSearchDataSource _savedPlacesDataSource;
  final Dio _dio;

  /// Searches `saved_places` first and merges Goong Place Autocomplete predictions.
  ///
  /// Never throws on network loss, timeout, missing API key, or quota exhaustion.
  Future<PlaceSearchResult> searchPlaces(
    String query, {
    LatLng? biasLocation,
    int radiusKm = 50,
    String? sessionToken,
    int savedLimit = 5,
    int goongLimit = 10,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return PlaceSearchResult(
        query: trimmed,
        suggestions: const <PlaceSuggestion>[],
        status: GeoSearchStatus.ok,
      );
    }

    final savedFuture = _searchSavedPlacesSafe(trimmed, limit: savedLimit);

    // Avoid burning Goong quota when searching solely by phone number or 1 char.
    if (_isPhoneOnlyQuery(trimmed) || trimmed.length < 2) {
      final savedSuggestions = await savedFuture;
      return PlaceSearchResult(
        query: trimmed,
        suggestions: savedSuggestions,
        status: GeoSearchStatus.ok,
      );
    }

    if (!_appEnv.hasGoongApiKey) {
      final savedSuggestions = await savedFuture;
      return PlaceSearchResult(
        query: trimmed,
        suggestions: savedSuggestions,
        status: GeoSearchStatus.apiKeyMissing,
        warningMessage:
            'Chưa cấu hình GOONG_API_KEY, chỉ hiển thị từ Kho địa điểm quen.',
      );
    }

    final goongFuture = _fetchGoongAutocomplete(
      trimmed,
      biasLocation: biasLocation,
      radiusKm: radiusKm,
      sessionToken: sessionToken,
      limit: goongLimit,
      cancelToken: cancelToken,
    );

    final savedSuggestions = await savedFuture;
    final goongOutcome = await goongFuture;
    final filteredGoong = _deduplicateGoongSuggestions(
      savedSuggestions,
      goongOutcome.suggestions,
    );

    return PlaceSearchResult(
      query: trimmed,
      suggestions: <PlaceSuggestion>[
        ...savedSuggestions,
        ...filteredGoong,
      ],
      status: goongOutcome.status,
      warningMessage: goongOutcome.warningMessage,
    );
  }

  /// Resolves exact coordinates for a [PlaceSuggestion].
  ///
  /// Returns immediately with zero HTTP calls for `saved_places` suggestions.
  Future<PlaceDetailResult> resolveSuggestion(
    PlaceSuggestion suggestion, {
    String? sessionToken,
    CancelToken? cancelToken,
  }) async {
    final savedLocation = suggestion.location;
    if (suggestion.isSavedPlace && savedLocation != null) {
      return PlaceDetailResult(
        detail: PlaceDetail(
          placeId: suggestion.id,
          name: suggestion.title,
          formattedAddress: suggestion.subtitle,
          location: savedLocation,
          coordSource: suggestion.coordSource,
        ),
        status: GeoSearchStatus.ok,
      );
    }

    return getPlaceDetail(
      suggestion.id,
      sessionToken: sessionToken,
      cancelToken: cancelToken,
    );
  }

  /// Fetches coordinates for a Goong `place_id` via `/Place/Detail`.
  Future<PlaceDetailResult> getPlaceDetail(
    String placeId, {
    String? sessionToken,
    CancelToken? cancelToken,
  }) async {
    final trimmedId = placeId.trim();
    if (trimmedId.isEmpty) {
      return const PlaceDetailResult(
        status: GeoSearchStatus.goongError,
        warningMessage: 'Thiếu mã địa điểm Goong.',
      );
    }

    if (!_appEnv.hasGoongApiKey) {
      return const PlaceDetailResult(
        status: GeoSearchStatus.apiKeyMissing,
        warningMessage:
            'Chưa cấu hình GOONG_API_KEY, vui lòng chấm ghim tay trên bản đồ.',
      );
    }

    try {
      final queryParams = <String, Object?>{
        'api_key': _appEnv.goongApiKey,
        'place_id': trimmedId,
        if (sessionToken != null && sessionToken.trim().isNotEmpty)
          'sessiontoken': sessionToken.trim(),
      };

      final response = await _dio.get<Object?>(
        _resolveEndpoint(detailPath),
        queryParameters: queryParams,
        cancelToken: cancelToken,
      );

      final data = _asStringKeyedMap(response.data);
      if (data == null) {
        return const PlaceDetailResult(
          status: GeoSearchStatus.goongError,
          warningMessage:
              'Không đọc được tọa độ từ Goong, vui lòng chấm ghim tay.',
        );
      }

      final quotaOrError = _checkGoongPayloadStatus(data);
      if (quotaOrError != null) {
        return PlaceDetailResult(
          status: quotaOrError.status,
          warningMessage: quotaOrError.warningMessage,
        );
      }

      final resultMap = _asStringKeyedMap(data['result']);
      final geometryMap = _asStringKeyedMap(resultMap?['geometry']);
      final locationMap = _asStringKeyedMap(geometryMap?['location']);
      final lat = _asFiniteDouble(locationMap?['lat']);
      final lng = _asFiniteDouble(locationMap?['lng']);

      if (resultMap == null ||
          lat == null ||
          lng == null ||
          lat < -90 ||
          lat > 90 ||
          lng < -180 ||
          lng > 180) {
        return const PlaceDetailResult(
          status: GeoSearchStatus.goongError,
          warningMessage:
              'Địa điểm Goong chưa có tọa độ hợp lệ, vui lòng chấm ghim tay.',
        );
      }

      final formattedAddress = _asNonEmptyString(resultMap['formatted_address']);
      final name = _asNonEmptyString(resultMap['name']) ?? formattedAddress;

      return PlaceDetailResult(
        detail: PlaceDetail(
          placeId: _asNonEmptyString(resultMap['place_id']) ?? trimmedId,
          name: name ?? 'Địa điểm đã chọn',
          formattedAddress: formattedAddress ?? name ?? '',
          location: LatLng(lat, lng),
          coordSource: CoordSource.mapSearch,
        ),
        status: GeoSearchStatus.ok,
      );
    } on DioException catch (error) {
      final mapped = _mapDioError(error);
      return PlaceDetailResult(
        status: mapped.status,
        warningMessage: mapped.warningMessage,
      );
    } catch (_) {
      return const PlaceDetailResult(
        status: GeoSearchStatus.goongError,
        warningMessage:
            'Không thể lấy chi tiết địa điểm từ Goong, vui lòng chấm ghim tay.',
      );
    }
  }

  Future<List<PlaceSuggestion>> _searchSavedPlacesSafe(
    String query, {
    required int limit,
  }) async {
    try {
      final places = await _savedPlacesDataSource.search(query, limit: limit);
      return places
          .map(PlaceSuggestion.fromSavedPlace)
          .toList(growable: false);
    } catch (error) {
      debugPrint('GoongPlacesService: saved_places lookup failed: $error');
      return const <PlaceSuggestion>[];
    }
  }

  Future<_GoongAutocompleteOutcome> _fetchGoongAutocomplete(
    String query, {
    LatLng? biasLocation,
    required int radiusKm,
    String? sessionToken,
    required int limit,
    CancelToken? cancelToken,
  }) async {
    try {
      final queryParams = <String, Object?>{
        'api_key': _appEnv.goongApiKey,
        'input': query,
        'limit': limit,
        if (biasLocation != null)
          'location': '${biasLocation.latitude},${biasLocation.longitude}',
        if (biasLocation != null) 'radius': radiusKm,
        if (sessionToken != null && sessionToken.trim().isNotEmpty)
          'sessiontoken': sessionToken.trim(),
      };

      final response = await _dio.get<Object?>(
        _resolveEndpoint(autocompletePath),
        queryParameters: queryParams,
        cancelToken: cancelToken,
      );

      final data = _asStringKeyedMap(response.data);
      if (data == null) {
        return const _GoongAutocompleteOutcome(
          status: GeoSearchStatus.goongError,
          warningMessage:
              'Phản hồi Goong không hợp lệ, chỉ hiển thị Kho địa điểm quen.',
        );
      }

      final payloadStatus = _asNonEmptyString(data['status'])?.toUpperCase();
      if (payloadStatus == 'ZERO_RESULTS') {
        return const _GoongAutocompleteOutcome(status: GeoSearchStatus.ok);
      }

      final quotaOrError = _checkGoongPayloadStatus(data);
      if (quotaOrError != null) {
        return quotaOrError;
      }

      final rawPredictions = data['predictions'];
      if (rawPredictions is! List<Object?>) {
        return const _GoongAutocompleteOutcome(status: GeoSearchStatus.ok);
      }

      final suggestions = <PlaceSuggestion>[];
      for (final item in rawPredictions) {
        final map = _asStringKeyedMap(item);
        if (map == null) {
          continue;
        }
        final placeId = _asNonEmptyString(map['place_id']);
        final description = _asNonEmptyString(map['description']);
        if (placeId == null || description == null) {
          continue;
        }
        final formatting = _asStringKeyedMap(map['structured_formatting']);
        final mainText = _asNonEmptyString(formatting?['main_text']);
        final secondaryText = _asNonEmptyString(formatting?['secondary_text']);

        suggestions.add(
          PlaceSuggestion(
            id: placeId,
            source: PlaceSuggestionSource.goongAutocomplete,
            title: mainText ?? description,
            subtitle: secondaryText ?? description,
            coordSource: CoordSource.mapSearch,
          ),
        );
      }

      return _GoongAutocompleteOutcome(
        suggestions: suggestions,
        status: GeoSearchStatus.ok,
      );
    } on DioException catch (error) {
      final mapped = _mapDioError(error);
      return _GoongAutocompleteOutcome(
        status: mapped.status,
        warningMessage: mapped.warningMessage,
      );
    } catch (_) {
      return const _GoongAutocompleteOutcome(
        status: GeoSearchStatus.goongError,
        warningMessage:
            'Không thể tìm kiếm Goong lúc này, chỉ hiển thị Kho địa điểm quen.',
      );
    }
  }

  String _resolveEndpoint(String path) {
    final configuredBase = _dio.options.baseUrl;
    if (configuredBase.isEmpty) {
      return '$baseUrl$path';
    }
    return path;
  }

  static _GoongAutocompleteOutcome? _checkGoongPayloadStatus(
    Map<String, Object?> data,
  ) {
    final status = _asNonEmptyString(data['status'])?.toUpperCase();
    if (status == null || status == 'OK') {
      return null;
    }
    if (status == 'OVER_QUERY_LIMIT') {
      return const _GoongAutocompleteOutcome(
        status: GeoSearchStatus.quotaExceeded,
        warningMessage:
            'Goong Map đã chạm giới hạn lượt tìm kiếm hôm nay, hãy chọn từ Kho địa điểm quen hoặc chấm ghim tay.',
      );
    }
    if (status == 'REQUEST_DENIED' || status == 'INVALID_REQUEST') {
      return const _GoongAutocompleteOutcome(
        status: GeoSearchStatus.goongError,
        warningMessage:
            'Goong Map từ chối yêu cầu tìm kiếm, vui lòng chọn từ Kho địa điểm quen hoặc chấm ghim tay.',
      );
    }
    return const _GoongAutocompleteOutcome(
      status: GeoSearchStatus.goongError,
      warningMessage:
          'Goong Map tạm thời không khả dụng, chỉ hiển thị Kho địa điểm quen.',
    );
  }

  static ({GeoSearchStatus status, String? warningMessage}) _mapDioError(
    DioException error,
  ) {
    if (error.type == DioExceptionType.cancel || CancelToken.isCancel(error)) {
      return (status: GeoSearchStatus.cancelled, warningMessage: null);
    }

    final httpCode = error.response?.statusCode;
    if (httpCode == 429 || httpCode == 403) {
      return (
        status: GeoSearchStatus.quotaExceeded,
        warningMessage:
            'Goong Map đã hết hạn mức truy vấn hôm nay, vui lòng dùng Kho địa điểm quen hoặc chấm ghim tay.',
      );
    }

    if (error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return (
        status: GeoSearchStatus.offlineFallback,
        warningMessage:
            'Đang mất mạng hoặc kết nối chậm — chỉ hiển thị từ Kho địa điểm quen.',
      );
    }

    return (
      status: GeoSearchStatus.goongError,
      warningMessage:
          'Lỗi kết nối Goong Map, vui lòng dùng Kho địa điểm quen hoặc chấm ghim tay.',
    );
  }

  static bool _isPhoneOnlyQuery(String query) {
    if (!RegExp(r'^[\d\s.+\-()]+$').hasMatch(query)) {
      return false;
    }
    return query.replaceAll(RegExp(r'\D'), '').length >= 4;
  }

  static List<PlaceSuggestion> _deduplicateGoongSuggestions(
    List<PlaceSuggestion> saved,
    List<PlaceSuggestion> goong,
  ) {
    if (saved.isEmpty || goong.isEmpty) {
      return goong;
    }
    final savedSignatures = saved
        .map((PlaceSuggestion s) => _normalizeKey(s.subtitle))
        .where((String key) => key.isNotEmpty)
        .toSet();

    return goong.where((PlaceSuggestion candidate) {
      final combined = _normalizeKey('${candidate.title} ${candidate.subtitle}');
      final titleOnly = _normalizeKey(candidate.title);
      return !savedSignatures.contains(combined) &&
          !savedSignatures.contains(titleOnly);
    }).toList(growable: false);
  }

  static String _normalizeKey(String text) =>
      buildSearchKeywords(placeName: text).join(' ');

  static Map<String, Object?>? _asStringKeyedMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return null;
    }
    final result = <String, Object?>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is String) {
        result[key] = entry.value;
      }
    }
    return result;
  }

  static String? _asNonEmptyString(Object? raw) {
    if (raw is! String) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static double? _asFiniteDouble(Object? raw) {
    if (raw is! num) {
      return null;
    }
    final value = raw.toDouble();
    return value.isFinite ? value : null;
  }
}

class _GoongAutocompleteOutcome {
  const _GoongAutocompleteOutcome({
    this.suggestions = const <PlaceSuggestion>[],
    required this.status,
    this.warningMessage,
  });

  final List<PlaceSuggestion> suggestions;
  final GeoSearchStatus status;
  final String? warningMessage;
}

/// Riverpod provider for [SavedPlacesSearchDataSource].
final savedPlacesSearchDataSourceProvider =
    Provider<SavedPlacesSearchDataSource>(
      (ref) => FirestoreSavedPlacesDataSource(
        firestore: ref.watch(firebaseFirestoreProvider),
      ),
    );

/// Riverpod provider for [GoongPlacesService].
final goongPlacesServiceProvider = Provider<GoongPlacesService>(
  (ref) => GoongPlacesService(
    appEnv: ref.watch(appEnvProvider),
    savedPlacesDataSource: ref.watch(savedPlacesSearchDataSourceProvider),
  ),
);
