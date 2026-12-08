import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/features/saved_places/saved_places.dart';
import 'package:flutter_test/flutter_test.dart';

SavedPlace _place({
  required String id,
  required String placeName,
  required String addressText,
  String? phone,
  String? note,
  required DateTime updatedAt,
}) {
  return SavedPlace.create(
    id: id,
    placeName: placeName,
    addressText: addressText,
    phone: phone,
    note: note,
    lat: 12.2388,
    lng: 109.1967,
    coordSource: CoordSource.shipperVerified,
    updatedAt: updatedAt,
  );
}

void main() {
  final now = DateTime.utc(2026, 12, 8, 12, 0);

  group('filterAndSortSavedPlaces', () {
    test(
      'matches Vietnamese diacritic-insensitive names, formatted/+84 phones, and sorts newest first',
      () {
        final places = <SavedPlace>[
          _place(
            id: 'p-older',
            placeName: 'Nhà hàng Tiệc cưới Ánh Dương',
            addressText: '23 Trần Phú, Nha Trang',
            phone: '+84 905 123 456',
            note: 'Giao cổng phụ',
            updatedAt: now.subtract(const Duration(days: 2)),
          ),
          _place(
            id: 'p-newer',
            placeName: 'Chùa Long Sơn',
            addressText: '22 Đường 23/10, Nha Trang',
            phone: '0914 888 999',
            updatedAt: now,
          ),
        ];

        // Default order: newest updated first.
        expect(
          filterAndSortSavedPlaces(places).map((p) => p.id).toList(),
          <String>['p-newer', 'p-older'],
        );

        // Accentless Vietnamese query matches accented placeName.
        expect(
          filterAndSortSavedPlaces(places, query: 'tiec cuoi anh duong')
              .map((p) => p.id)
              .toList(),
          <String>['p-older'],
        );

        // Local 0905 phone matches stored +84 905 123 456.
        expect(
          filterAndSortSavedPlaces(places, query: '0905123456')
              .map((p) => p.id)
              .toList(),
          <String>['p-older'],
        );

        // Note keyword match.
        expect(
          filterAndSortSavedPlaces(places, query: 'cong phu')
              .map((p) => p.id)
              .toList(),
          <String>['p-older'],
        );
      },
    );
  });

  group('SavedPlacesRepository CRUD', () {
    test(
      'createSavedPlace builds searchKeywords, omits expireAt (no TTL), and persists',
      () async {
        SavedPlace? written;
        final repo = SavedPlacesRepository(
          idGenerator: () => 'place-100',
          clock: () => now,
          writeSavedPlace: (place) async => written = place,
        );

        final created = await repo.createSavedPlace(
          const SavedPlaceDraft(
            placeName: 'Nhà tang lễ Bệnh viện Tỉnh',
            addressText: '19 Yersin, Nha Trang',
            phone: '0905 777 888',
            note: 'Vào cổng cấp cứu rẽ trái',
            lat: 12.2480,
            lng: 109.1910,
            coordSource: CoordSource.manualPin,
          ),
        );

        expect(created.id, 'place-100');
        expect(written, created);
        expect(
          created.searchKeywords,
          containsAll(<String>['nha', 'tang', 'le', 'benh', 'vien', 'tinh']),
        );
        final firestoreMap = created.toFirestore();
        expect(firestoreMap.containsKey('expireAt'), isFalse);
      },
    );

    test(
      'updateSavedPlace keeps ID and refreshes searchKeywords & updatedAt',
      () async {
        SavedPlace? written;
        final existing = _place(
          id: 'place-42',
          placeName: 'Quán Cũ',
          addressText: '10 Hùng Vương',
          phone: '0905000111',
          updatedAt: now.subtract(const Duration(days: 5)),
        );
        final repo = SavedPlacesRepository(
          clock: () => now,
          writeSavedPlace: (place) async => written = place,
        );

        final updated = await repo.updateSavedPlace(
          existing: existing,
          draft: const SavedPlaceDraft(
            placeName: 'Khách sạn Biển Đẹp',
            addressText: '10 Hùng Vương, Nha Trang',
            phone: '0905999888',
            lat: 12.2390,
            lng: 109.1960,
            coordSource: CoordSource.mapSearch,
          ),
        );

        expect(updated.id, 'place-42');
        expect(written, updated);
        expect(updated.updatedAt, now);
        expect(
          updated.searchKeywords,
          containsAll(<String>['khach', 'san', 'bien', 'dep', '0905999888']),
        );
      },
    );

    test('deleteSavedPlace deletes by id and validates blank inputs', () async {
      String? deletedId;
      final repo = SavedPlacesRepository(
        deleteSavedPlace: (id) async => deletedId = id,
      );

      await repo.deleteSavedPlace('place-42');
      expect(deletedId, 'place-42');

      await expectLater(
        () => repo.deleteSavedPlace('   '),
        throwsA(
          isA<SavedPlacesException>().having(
            (e) => e.code,
            'code',
            SavedPlacesErrorCode.deleteFailed,
          ),
        ),
      );

      await expectLater(
        () => repo.createSavedPlace(
          const SavedPlaceDraft(
            placeName: '   ',
            addressText: '23 Trần Phú',
            lat: 12.2388,
            lng: 109.1967,
          ),
        ),
        throwsA(
          isA<SavedPlacesException>().having(
            (e) => e.code,
            'code',
            SavedPlacesErrorCode.invalidForm,
          ),
        ),
      );

      await expectLater(
        () => repo.createSavedPlace(
          const SavedPlaceDraft(
            placeName: 'Khách sạn A',
            addressText: '23 Trần Phú',
            lat: null,
            lng: null,
          ),
        ),
        throwsA(
          isA<SavedPlacesException>().having(
            (e) => e.code,
            'code',
            SavedPlacesErrorCode.invalidCoordinates,
          ),
        ),
      );
    });
  });
}
