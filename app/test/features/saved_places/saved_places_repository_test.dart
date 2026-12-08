import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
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

    test(
      'buildSearchKeywords folds NFD Vietnamese diacritics, preserves compact phone from +84/formatted inputs, and enforces 50-token cap',
      () {
        // NFD decomposed Vietnamese ("Đường Phố Mới" with combining marks).
        const nfdVietnamese = 'Đu\u031b\u0300o\u031bng Pho\u0302\u0301 Mo\u031b\u0301i';
        final longAddress = List<String>.generate(
          60,
          (i) => 'phuong$i',
        ).join(' ');

        final keywords = buildSearchKeywords(
          placeName: nfdVietnamese,
          phone: '+84 905.123.456',
          addressText: longAddress,
        );

        expect(keywords.length, kMaxSearchKeywords);
        // Compact local phone and raw digits are preserved before long address.
        expect(
          keywords,
          containsAll(<String>['0905123456', '84905123456', 'duong', 'pho', 'moi']),
        );
      },
    );

    test(
      'completes create and delete immediately when offline without hanging on server ACK',
      () async {
        var writeDispatched = false;
        var deleteDispatched = false;
        final repo = SavedPlacesRepository(
          idGenerator: () => 'place-offline',
          clock: () => now,
          checkConnectivity: () async => const <ConnectivityResult>[
            ConnectivityResult.none,
          ],
          writeSavedPlace: (_) {
            writeDispatched = true;
            return Completer<void>().future;
          },
          deleteSavedPlace: (_) {
            deleteDispatched = true;
            return Completer<void>().future;
          },
        );

        final created = await repo.createSavedPlace(
          const SavedPlaceDraft(
            placeName: 'Tiệm Bánh Hoa Mai',
            addressText: '12 Quang Trung',
            phone: '0905 444 555',
            lat: 12.24,
            lng: 109.19,
          ),
        );
        await repo.deleteSavedPlace(created.id);

        expect(created.id, 'place-offline');
        expect(writeDispatched, isTrue);
        expect(deleteDispatched, isTrue);
      },
    );
  });
}
