import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// ignore: subtype_of_sealed_class
class _MockDocumentSnapshot extends Mock
    implements DocumentSnapshot<Map<String, dynamic>> {}

void main() {
  group('FamilyMember', () {
    final createdAt = DateTime.utc(2026, 5, 1, 7, 0);
    final updatedAt = DateTime.utc(2026, 5, 10, 8, 30);

    test('round-trips toFirestore and fromFirestore cleanly', () {
      final member = FamilyMember(
        uid: 'uid-bo',
        displayName: 'Bố',
        phone: '0905111222',
        fcmToken: 'secret-fcm-token-abc',
        isActive: true,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

      final firestoreMap = member.toFirestore();
      expect(firestoreMap['createdAt'], isA<Timestamp>());
      expect(firestoreMap['updatedAt'], isA<Timestamp>());

      final mockDoc = _MockDocumentSnapshot();
      when(() => mockDoc.id).thenReturn('uid-bo');
      when(() => mockDoc.data()).thenReturn(firestoreMap);

      final decoded = FamilyMember.fromFirestore(mockDoc);
      expect(decoded, equals(member));
      expect(decoded.hashCode, equals(member.hashCode));
    });

    test('falls back to doc.id when uid field is omitted and masks fcmToken in toString', () {
      final mockDoc = _MockDocumentSnapshot();
      when(() => mockDoc.id).thenReturn('uid-anh');
      when(() => mockDoc.data()).thenReturn(<String, dynamic>{
        'displayName': 'Anh',
        'phone': '0905333444',
        'fcmToken': 'very-secret-device-token',
        'isActive': true,
        'createdAt': Timestamp.fromDate(createdAt),
      });

      final member = FamilyMember.fromFirestore(mockDoc);
      expect(member.uid, 'uid-anh');
      expect(member.updatedAt, isNull);
      expect(member.toString(), isNot(contains('very-secret-device-token')));
      expect(member.toString(), contains('hasFcmToken: true'));

      final cleared = member.copyWith(fcmToken: null);
      expect(cleared.fcmToken, isNull);
      expect(cleared.toString(), contains('hasFcmToken: false'));
    });

    test('toFcmTokenUpdatePayload emits only fcmToken and updatedAt keys', () {
      final payload = FamilyMember.toFcmTokenUpdatePayload(
        fcmToken: 'new-token',
        updatedAt: updatedAt,
      );
      expect(payload.keys, unorderedEquals(<String>['fcmToken', 'updatedAt']));
      expect(payload['fcmToken'], 'new-token');
      expect(payload['updatedAt'], Timestamp.fromDate(updatedAt));
    });

    test('rejects non-boolean isActive (e.g. string "true")', () {
      expect(
        () => FamilyMember.fromMap(<String, dynamic>{
          'uid': 'uid-bo',
          'displayName': 'Bố',
          'phone': '0905111222',
          'isActive': 'true',
          'createdAt': Timestamp.fromDate(createdAt),
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('SavedPlace', () {
    final updatedAt = DateTime.utc(2026, 5, 10, 9, 0);

    test('round-trips toFirestore and fromFirestore including int coordinates', () {
      final place = SavedPlace(
        id: 'place-uuid',
        phone: '0905123456',
        placeName: 'Nhà hàng Tiệc cưới ABC',
        addressText: '23 Trần Phú, Nha Trang',
        lat: 12.2388,
        lng: 109.1967,
        coordSource: CoordSource.zaloLink,
        note: 'Giao cổng phụ bên hông',
        searchKeywords: const <String>['nha', 'hang', 'abc', '0905123456'],
        updatedAt: updatedAt,
      );

      final firestoreMap = place.toFirestore();
      expect(firestoreMap['coordSource'], 'ZALO_LINK');
      expect(firestoreMap['updatedAt'], isA<Timestamp>());

      final mockDoc = _MockDocumentSnapshot();
      when(() => mockDoc.id).thenReturn('place-uuid');
      when(() => mockDoc.data()).thenReturn(firestoreMap);

      final decoded = SavedPlace.fromFirestore(mockDoc);
      expect(decoded, equals(place));
      expect(decoded.hashCode, equals(place.hashCode));
      expect(
        () => decoded.searchKeywords.add('extra'),
        throwsUnsupportedError,
      );

      // Integer coordinates stored by Firestore deserialize cleanly to double.
      final fromIntCoords = SavedPlace.fromMap(<String, dynamic>{
        'placeName': 'Chợ Đầm',
        'addressText': 'Nha Trang',
        'lat': 12,
        'lng': 109,
        'updatedAt': Timestamp.fromDate(updatedAt),
      }, id: 'place-int');
      expect(fromIntCoords.lat, 12.0);
      expect(fromIntCoords.lng, 109.0);
    });

    test('validates lat/lng bounds and max 50 searchKeywords', () {
      final outOfRangePlace = SavedPlace(
        id: 'bad-coord',
        placeName: 'Sai tọa độ',
        addressText: 'Nha Trang',
        lat: 91.0,
        lng: 109.0,
        updatedAt: updatedAt,
      );
      expect(outOfRangePlace.toFirestore, throwsRangeError);

      final tooManyKeywords = SavedPlace(
        id: 'many-kw',
        placeName: 'Nhiều từ khóa',
        addressText: 'Nha Trang',
        lat: 12.2,
        lng: 109.1,
        searchKeywords: List<String>.generate(51, (i) => 'kw$i'),
        updatedAt: updatedAt,
      );
      expect(tooManyKeywords.toFirestore, throwsRangeError);
    });

    test('copyWith clears nullable fields when passed null', () {
      final place = SavedPlace(
        id: 'place-1',
        phone: '0905123456',
        placeName: 'Nhà hàng ABC',
        addressText: '23 Trần Phú',
        lat: 12.2388,
        lng: 109.1967,
        coordSource: CoordSource.savedPlace,
        note: 'Gọi trước',
        updatedAt: updatedAt,
      );

      final cleared = place.copyWith(phone: null, coordSource: null, note: null);
      expect(cleared.phone, isNull);
      expect(cleared.coordSource, isNull);
      expect(cleared.note, isNull);
    });

    test('SavedPlace.create auto-builds searchKeywords and normalizes updatedAt to UTC', () {
      final place = SavedPlace.create(
        id: 'place-auto',
        phone: '0905123456',
        placeName: 'Nhà hàng Biển Đông',
        addressText: '23 Trần Phú',
        lat: 12.2388,
        lng: 109.1967,
        coordSource: CoordSource.shipperVerified,
        updatedAt: DateTime(2026, 5, 10, 16, 0),
      );

      expect(place.updatedAt.isUtc, isTrue);
      expect(place.searchKeywords, containsAll(<String>['nha', 'hang', 'bien', 'dong', '0905123456', 'tran', 'phu']));
    });
  });
}
