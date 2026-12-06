import 'package:flower_ship_app/features/auth/data/phone_auth_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeLoginPhone & mapPhoneToShopEmail', () {
    test('normalizes standard VN mobile numbers and maps to @shop.local', () {
      expect(normalizeLoginPhone('0905111222'), '0905111222');
      expect(mapPhoneToShopEmail('0905111222'), '0905111222@shop.local');
      expect(mapPhoneToShopEmail('0389123456'), '0389123456@shop.local');
      expect(mapPhoneToShopEmail('0702345678'), '0702345678@shop.local');
      expect(mapPhoneToShopEmail('0868999000'), '0868999000@shop.local');
    });

    test('strips whitespace, dots, hyphens, parentheses, and invisible chars', () {
      expect(
        mapPhoneToShopEmail('  0905 111 222  '),
        '0905111222@shop.local',
      );
      expect(
        mapPhoneToShopEmail('0905.111-222'),
        '0905111222@shop.local',
      );
      expect(
        mapPhoneToShopEmail('(0905)\u200B 111.222'),
        '0905111222@shop.local',
      );
    });

    test('converts +84, +84(0), 0084, and 84 country prefixes to leading 0', () {
      expect(mapPhoneToShopEmail('+84905111222'), '0905111222@shop.local');
      expect(
        mapPhoneToShopEmail('+84 905 111 222'),
        '0905111222@shop.local',
      );
      expect(
        mapPhoneToShopEmail('+84 (0) 905 111 222'),
        '0905111222@shop.local',
      );
      expect(
        mapPhoneToShopEmail('0084 905.111.222'),
        '0905111222@shop.local',
      );
      expect(mapPhoneToShopEmail('84905111222'), '0905111222@shop.local');
      expect(
        mapPhoneToShopEmail('84 905.111.222'),
        '0905111222@shop.local',
      );
    });

    test('supports 11-digit Vietnam landline numbers', () {
      expect(mapPhoneToShopEmail('02583812345'), '02583812345@shop.local');
      expect(mapPhoneToShopEmail('+84 258 381 2345'), '02583812345@shop.local');
    });

    test('returns null for empty, malformed, or non-VN phone numbers', () {
      for (final invalid in <String>[
        '',
        '   ',
        '0905111',
        '09051112229',
        '0258381234',
        '0905111222333',
        'abc0905111222',
        '0123456789',
        '+14155552671',
        '0905@shop.local',
      ]) {
        expect(normalizeLoginPhone(invalid), isNull, reason: 'Input: $invalid');
        expect(mapPhoneToShopEmail(invalid), isNull, reason: 'Input: $invalid');
      }
    });
  });
}
