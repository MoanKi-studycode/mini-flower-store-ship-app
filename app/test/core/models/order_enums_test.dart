import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Domain Enums', () {
    test('OrderStatus round-trips all values and rejects invalid inputs', () {
      for (final status in OrderStatus.values) {
        expect(OrderStatus.fromFirestore(status.firestoreValue), status);
        expect(OrderStatus.tryFromFirestore(status.firestoreValue), status);
      }
      expect(OrderStatus.tryFromFirestore('UNKNOWN'), isNull);
      expect(OrderStatus.tryFromFirestore(123), isNull);
      expect(
        () => OrderStatus.fromFirestore('INVALID'),
        throwsA(isA<FormatException>()),
      );
    });

    test('FlowerType round-trips all 4 types with Vietnamese labels', () {
      expect(FlowerType.bouquet.firestoreValue, 'BOUQUET');
      expect(FlowerType.basket.firestoreValue, 'BASKET');
      expect(FlowerType.stand.firestoreValue, 'STAND');
      expect(FlowerType.wreath.firestoreValue, 'WREATH');

      for (final type in FlowerType.values) {
        expect(FlowerType.fromFirestore(type.firestoreValue), type);
        expect(type.label, isNotEmpty);
      }
      expect(FlowerType.tryFromFirestore(null), isNull);
      expect(
        () => FlowerType.fromFirestore('TREE'),
        throwsA(isA<FormatException>()),
      );
    });

    test('CoordSource round-trips all 5 values and rejects invalid inputs', () {
      expect(CoordSource.values.map((e) => e.firestoreValue), [
        'ZALO_LINK',
        'MAP_SEARCH',
        'SAVED_PLACE',
        'SHIPPER_VERIFIED',
        'MANUAL_PIN',
      ]);
      for (final source in CoordSource.values) {
        expect(CoordSource.fromFirestore(source.firestoreValue), source);
      }
      expect(CoordSource.tryFromFirestore('GPS'), isNull);
      expect(
        () => CoordSource.fromFirestore('GPS'),
        throwsA(isA<FormatException>()),
      );
    });

    test('DeliveryTimeMode round-trips all 5 presets and rejects invalid inputs', () {
      expect(DeliveryTimeMode.values.map((e) => e.firestoreValue), [
        'NOW',
        'IN_15M',
        'IN_30M',
        'EARLY_MORNING',
        'CUSTOM',
      ]);
      for (final mode in DeliveryTimeMode.values) {
        expect(DeliveryTimeMode.fromFirestore(mode.firestoreValue), mode);
        expect(mode.label, isNotEmpty);
      }
      expect(DeliveryTimeMode.tryFromFirestore('TOMORROW'), isNull);
      expect(
        () => DeliveryTimeMode.fromFirestore('TOMORROW'),
        throwsA(isA<FormatException>()),
      );
    });

    test('PaymentStatus round-trips PAID_TRANSFER and UNPAID', () {
      expect(PaymentStatus.paidTransfer.firestoreValue, 'PAID_TRANSFER');
      expect(PaymentStatus.unpaid.firestoreValue, 'UNPAID');
      for (final status in PaymentStatus.values) {
        expect(PaymentStatus.fromFirestore(status.firestoreValue), status);
      }
      expect(PaymentStatus.tryFromFirestore('CASH'), isNull);
      expect(
        () => PaymentStatus.fromFirestore('CASH'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Firestore parsing helpers', () {
    test('parseRequiredInt strictly enforces int and rejects double for VND amounts', () {
      expect(parseRequiredInt(<String, dynamic>{'codAmount': 800000}, 'codAmount'), 800000);
      expect(parseRequiredInt(<String, dynamic>{'codAmount': 0}, 'codAmount'), 0);

      expect(
        () => parseRequiredInt(<String, dynamic>{'codAmount': 800000.0}, 'codAmount'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseRequiredInt(<String, dynamic>{'codAmount': 800000.5}, 'codAmount'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseRequiredInt(<String, dynamic>{'codAmount': '800000'}, 'codAmount'),
        throwsA(isA<FormatException>()),
      );
    });

    test('parseRequiredDateTime parses Timestamp, DateTime, and ISO strings in UTC', () {
      final utc = DateTime.utc(2026, 5, 10, 9, 30);
      final ts = Timestamp.fromDate(utc);

      expect(parseRequiredDateTime(<String, dynamic>{'t': ts}, 't'), utc);
      expect(parseRequiredDateTime(<String, dynamic>{'t': utc}, 't'), utc);
      expect(
        parseRequiredDateTime(<String, dynamic>{'t': '2026-05-10T09:30:00Z'}, 't'),
        utc,
      );
      expect(
        () => parseRequiredDateTime(<String, dynamic>{}, 't'),
        throwsA(isA<FormatException>()),
      );
    });

    test('validateCodAmount rejects negative COD or non-zero COD when PAID_TRANSFER', () {
      expect(
        () => validateCodAmount(-1000, PaymentStatus.unpaid),
        throwsArgumentError,
      );
      expect(
        () => validateCodAmount(500000, PaymentStatus.paidTransfer),
        throwsArgumentError,
      );
      validateCodAmount(0, PaymentStatus.paidTransfer);
      validateCodAmount(800000, PaymentStatus.unpaid);
    });

    test('buildSearchKeywords folds Vietnamese diacritics, deduplicates, and caps at 50', () {
      final keywords = buildSearchKeywords(
        placeName: 'Nhà hàng Tiệc cưới ABC',
        phone: '0905123456',
        addressText: '23 Đường Trần Phú, Nha Trang',
      );
      expect(keywords, [
        'nha',
        'hang',
        'tiec',
        'cuoi',
        'abc',
        '0905123456',
        '23',
        'duong',
        'tran',
        'phu',
        'trang',
      ]);

      final manyWords = List<String>.generate(80, (i) => 'word$i').join(' ');
      final capped = buildSearchKeywords(placeName: manyWords);
      expect(capped.length, kMaxSearchKeywords);

      // Handles decomposed Unicode (NFD combining marks) pasted from Zalo/iOS.
      const nfdInput = 'Nha\u0300 ha\u0300ng Đưo\u031b\u0300ng Tra\u0302\u0300n';
      expect(buildSearchKeywords(placeName: nfdInput), [
        'nha',
        'hang',
        'duong',
        'tran',
      ]);
    });

    test('formatVndAmount formats integer VND amounts with dot separators', () {
      expect(formatVndAmount(0), '0đ');
      expect(formatVndAmount(500), '500đ');
      expect(formatVndAmount(800000), '800.000đ');
      expect(formatVndAmount(1250000), '1.250.000đ');
    });
  });
}
