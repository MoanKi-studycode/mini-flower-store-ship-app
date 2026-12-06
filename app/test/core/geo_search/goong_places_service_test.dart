import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flower_ship_app/core/geo_search/geo_search.dart';
import 'package:flower_ship_app/core/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:mocktail/mocktail.dart';

class _MockSavedPlacesDataSource extends Mock
    implements SavedPlacesSearchDataSource {}

typedef _AdapterHandler = Future<ResponseBody> Function(
  RequestOptions options,
  Stream<Uint8List>? requestStream,
  Future<void>? cancelFuture,
);

class _StubHttpClientAdapter implements HttpClientAdapter {
  _StubHttpClientAdapter(this._handler);

  final _AdapterHandler _handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return _handler(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

Dio _buildStubDio(_StubHttpClientAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: GoongPlacesService.baseUrl));
  dio.httpClientAdapter = adapter;
  return dio;
}

ResponseBody _jsonResponse(Map<String, Object?> jsonMap, [int statusCode = 200]) {
  return ResponseBody.fromString(
    jsonEncode(jsonMap),
    statusCode,
    headers: <String, List<String>>{
      'content-type': <String>['application/json; charset=utf-8'],
    },
  );
}

SavedPlace _sampleSavedPlace({
  String id = 'place-1',
  String phone = '0905123456',
  String placeName = 'Nhà hàng Tiệc cưới ABC',
  String addressText = '23 Trần Phú, Nha Trang',
  double lat = 12.2388,
  double lng = 109.1967,
  List<String>? searchKeywords,
  DateTime? updatedAt,
}) {
  return SavedPlace(
    id: id,
    phone: phone,
    placeName: placeName,
    addressText: addressText,
    lat: lat,
    lng: lng,
    coordSource: CoordSource.savedPlace,
    note: 'Giao cổng phụ',
    searchKeywords:
        searchKeywords ??
        buildSearchKeywords(
          placeName: placeName,
          phone: phone,
          addressText: addressText,
        ),
    updatedAt: updatedAt ?? DateTime.utc(2026, 5, 10, 9, 0),
  );
}

void main() {
  group('GoongPlacesService.searchPlaces', () {
    test('returns saved_places first followed by Goong Autocomplete predictions', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      final saved = _sampleSavedPlace();
      when(() => mockSaved.search('Trần Phú', limit: 5))
          .thenAnswer((_) async => <SavedPlace>[saved]);

      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        expect(options.path, GoongPlacesService.autocompletePath);
        expect(options.queryParameters['api_key'], 'goong-test-key');
        expect(options.queryParameters['input'], 'Trần Phú');
        expect(options.queryParameters['location'], '12.2388,109.1967');
        expect(options.queryParameters['radius'], 30);
        expect(options.queryParameters['sessiontoken'], 'sess-1');

        return _jsonResponse(<String, Object?>{
          'status': 'OK',
          'predictions': <Map<String, Object?>>[
            <String, Object?>{
              'place_id': 'goong-place-1',
              'description': '45 Trần Phú, Lộc Thọ, Nha Trang',
              'structured_formatting': <String, Object?>{
                'main_text': '45 Trần Phú',
                'secondary_text': 'Lộc Thọ, Nha Trang',
              },
            },
          ],
        });
      });

      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final result = await service.searchPlaces(
        '  Trần Phú  ',
        biasLocation: const LatLng(12.2388, 109.1967),
        radiusKm: 30,
        sessionToken: 'sess-1',
      );

      expect(result.status, GeoSearchStatus.ok);
      expect(result.isDegraded, isFalse);
      expect(result.suggestions, hasLength(2));
      expect(result.suggestions[0].isSavedPlace, isTrue);
      expect(result.suggestions[0].title, 'Nhà hàng Tiệc cưới ABC');
      expect(result.suggestions[0].location, const LatLng(12.2388, 109.1967));
      expect(result.suggestions[1].isSavedPlace, isFalse);
      expect(result.suggestions[1].id, 'goong-place-1');
      expect(result.suggestions[1].title, '45 Trần Phú');
      expect(result.suggestions[1].subtitle, 'Lộc Thọ, Nha Trang');
    });

    test('falls back cleanly to saved_places when offline or timed out', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      final saved = _sampleSavedPlace();
      when(() => mockSaved.search('Trần Phú', limit: 5))
          .thenAnswer((_) async => <SavedPlace>[saved]);

      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });

      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final result = await service.searchPlaces('Trần Phú');

      expect(result.status, GeoSearchStatus.offlineFallback);
      expect(result.isDegraded, isTrue);
      expect(result.suggestions, hasLength(1));
      expect(result.suggestions.first.isSavedPlace, isTrue);
      expect(result.warningMessage, isNotEmpty);
    });

    test('handles Goong quota exceeded (HTTP 429 & OVER_QUERY_LIMIT) safely', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      when(() => mockSaved.search('Lê Thánh Tôn', limit: 5))
          .thenAnswer((_) async => <SavedPlace>[_sampleSavedPlace()]);

      final http429Adapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{}, 429),
      );
      final service429 = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(http429Adapter),
      );
      final res429 = await service429.searchPlaces('Lê Thánh Tôn');
      expect(res429.status, GeoSearchStatus.quotaExceeded);
      expect(res429.suggestions, hasLength(1));
      expect(res429.warningMessage, isNotEmpty);

      final overLimitAdapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{
          'status': 'OVER_QUERY_LIMIT',
        }),
      );
      final serviceOverLimit = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(overLimitAdapter),
      );
      final resOverLimit = await serviceOverLimit.searchPlaces('Lê Thánh Tôn');
      expect(resOverLimit.status, GeoSearchStatus.quotaExceeded);
      expect(resOverLimit.suggestions, hasLength(1));
    });

    test('skips Goong HTTP call when GOONG_API_KEY is missing and returns saved_places', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      when(() => mockSaved.search('Trần Phú', limit: 5))
          .thenAnswer((_) async => <SavedPlace>[_sampleSavedPlace()]);

      final adapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{}),
      );
      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: ''),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final result = await service.searchPlaces('Trần Phú');

      expect(result.status, GeoSearchStatus.apiKeyMissing);
      expect(result.suggestions, hasLength(1));
      expect(adapter.requests, isEmpty);
    });

    test('returns empty result on blank query and ok status on ZERO_RESULTS', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      final adapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{
          'status': 'ZERO_RESULTS',
          'predictions': <Object?>[],
        }),
      );
      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final emptyResult = await service.searchPlaces('   ');
      expect(emptyResult.suggestions, isEmpty);
      expect(emptyResult.status, GeoSearchStatus.ok);
      verifyNever(() => mockSaved.search(any(), limit: any(named: 'limit')));
      expect(adapter.requests, isEmpty);

      when(() => mockSaved.search('Không có', limit: 5))
          .thenAnswer((_) async => const <SavedPlace>[]);
      final zeroResult = await service.searchPlaces('Không có');
      expect(zeroResult.status, GeoSearchStatus.ok);
      expect(zeroResult.suggestions, isEmpty);
    });

    test('skips Goong API for pure phone-number queries to preserve daily quota', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      when(() => mockSaved.search('0905.123.456', limit: 5))
          .thenAnswer((_) async => <SavedPlace>[_sampleSavedPlace()]);

      final adapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{}),
      );
      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final result = await service.searchPlaces('0905.123.456');
      expect(result.status, GeoSearchStatus.ok);
      expect(result.suggestions, hasLength(1));
      expect(result.suggestions.first.isSavedPlace, isTrue);
      expect(adapter.requests, isEmpty);
    });

    test('deduplicates Goong predictions matching saved_places and maps CancelToken cleanly', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      when(() => mockSaved.search('Trần Phú', limit: 5))
          .thenAnswer((_) async => <SavedPlace>[_sampleSavedPlace()]);

      final dedupAdapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{
          'status': 'OK',
          'predictions': <Map<String, Object?>>[
            <String, Object?>{
              'place_id': 'dup-id',
              'description': '23 Trần Phú, Nha Trang',
              'structured_formatting': <String, Object?>{
                'main_text': '23 Trần Phú',
                'secondary_text': 'Nha Trang',
              },
            },
            <String, Object?>{
              'place_id': 'unique-id',
              'description': '99 Trần Phú, Nha Trang',
              'structured_formatting': <String, Object?>{
                'main_text': '99 Trần Phú',
                'secondary_text': 'Nha Trang',
              },
            },
          ],
        }),
      );

      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(dedupAdapter),
      );

      final deduped = await service.searchPlaces('Trần Phú');
      expect(deduped.suggestions.map((PlaceSuggestion s) => s.id), <String>[
        'place-1',
        'unique-id',
      ]);

      final cancelAdapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
        );
      });
      final cancelService = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(cancelAdapter),
      );
      final cancelled = await cancelService.searchPlaces('Trần Phú');
      expect(cancelled.status, GeoSearchStatus.cancelled);
      expect(cancelled.isDegraded, isFalse);
      expect(cancelled.warningMessage, isNull);
    });
  });

  group('GoongPlacesService.resolveSuggestion & getPlaceDetail', () {
    test('resolves savedPlace suggestion immediately with zero HTTP calls', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      final adapter = _StubHttpClientAdapter(
        (_, __, ___) async => _jsonResponse(<String, Object?>{}),
      );
      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final suggestion = PlaceSuggestion.fromSavedPlace(_sampleSavedPlace());
      final detailResult = await service.resolveSuggestion(suggestion);

      expect(detailResult.status, GeoSearchStatus.ok);
      expect(detailResult.hasDetail, isTrue);
      expect(detailResult.detail?.location, const LatLng(12.2388, 109.1967));
      expect(detailResult.detail?.coordSource, CoordSource.savedPlace);
      expect(adapter.requests, isEmpty);
    });

    test('fetches Goong /Place/Detail coordinates and rejects invalid geometry safely', () async {
      final mockSaved = _MockSavedPlacesDataSource();
      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        expect(options.path, GoongPlacesService.detailPath);
        if (options.queryParameters['place_id'] == 'valid-id') {
          return _jsonResponse(<String, Object?>{
            'status': 'OK',
            'result': <String, Object?>{
              'place_id': 'valid-id',
              'name': 'Chợ Đầm Nha Trang',
              'formatted_address': 'Phan Bội Châu, Xương Huân, Nha Trang',
              'geometry': <String, Object?>{
                'location': <String, Object?>{'lat': 12.2554, 'lng': 109.1912},
              },
            },
          });
        }
        return _jsonResponse(<String, Object?>{
          'status': 'OK',
          'result': <String, Object?>{
            'place_id': 'bad-coords',
            'geometry': <String, Object?>{
              'location': <String, Object?>{'lat': 95.0, 'lng': 109.0},
            },
          },
        });
      });

      final service = GoongPlacesService(
        appEnv: const AppEnv.forTesting(goongApiKey: 'goong-test-key'),
        savedPlacesDataSource: mockSaved,
        dio: _buildStubDio(adapter),
      );

      final valid = await service.getPlaceDetail('valid-id', sessionToken: 's1');
      expect(valid.status, GeoSearchStatus.ok);
      expect(valid.detail?.name, 'Chợ Đầm Nha Trang');
      expect(valid.detail?.location, const LatLng(12.2554, 109.1912));
      expect(valid.detail?.coordSource, CoordSource.mapSearch);

      final invalid = await service.getPlaceDetail('bad-coords');
      expect(invalid.hasDetail, isFalse);
      expect(invalid.status, GeoSearchStatus.goongError);
      expect(invalid.warningMessage, isNotEmpty);
    });
  });

  group('FirestoreSavedPlacesDataSource ranking & providers', () {
    test('ranks exact phone match above multi-keyword match and recency', () {
      final olderMultiMatch = _sampleSavedPlace(
        id: 'multi',
        phone: '0905000001',
        placeName: 'Nhà hàng Trần Phú',
        addressText: '23 Trần Phú',
        updatedAt: DateTime.utc(2026, 5, 1),
      );
      final exactPhonePlace = _sampleSavedPlace(
        id: 'phone-match',
        phone: '0905123456',
        placeName: 'Khách sạn Biển',
        addressText: '10 Phạm Văn Đồng',
        updatedAt: DateTime.utc(2026, 4, 1),
      );
      final newerSingleMatch = _sampleSavedPlace(
        id: 'single',
        phone: '0905000002',
        placeName: 'Quán Trần',
        addressText: '1 Quang Trung',
        updatedAt: DateTime.utc(2026, 5, 15),
      );

      final byPhone = FirestoreSavedPlacesDataSource.rankSavedPlaces(
        <SavedPlace>[olderMultiMatch, exactPhonePlace, newerSingleMatch],
        '0905.123.456',
      );
      expect(byPhone.first.id, 'phone-match');

      final byKeywords = FirestoreSavedPlacesDataSource.rankSavedPlaces(
        <SavedPlace>[newerSingleMatch, olderMultiMatch],
        'Trần Phú',
      );
      expect(byKeywords.map((SavedPlace p) => p.id), <String>['multi', 'single']);
    });

    test('goongPlacesServiceProvider resolves cleanly with overrides', () {
      final mockSaved = _MockSavedPlacesDataSource();
      final container = ProviderContainer(
        overrides: [
          appEnvProvider.overrideWithValue(
            const AppEnv.forTesting(goongApiKey: 'test-key'),
          ),
          savedPlacesSearchDataSourceProvider.overrideWithValue(mockSaved),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(goongPlacesServiceProvider), isA<GoongPlacesService>());
    });
  });
}
