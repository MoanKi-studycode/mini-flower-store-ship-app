import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveScheduledAt', () {
    test('resolves NOW, IN_15M, IN_30M, and CUSTOM presets accurately', () {
      final now = DateTime(2026, 12, 7, 10, 0);
      expect(
        resolveScheduledAt(mode: DeliveryTimeMode.now, now: now),
        now,
      );
      expect(
        resolveScheduledAt(mode: DeliveryTimeMode.in15m, now: now),
        DateTime(2026, 12, 7, 10, 15),
      );
      expect(
        resolveScheduledAt(mode: DeliveryTimeMode.in30m, now: now),
        DateTime(2026, 12, 7, 10, 30),
      );

      final custom = DateTime(2026, 12, 8, 14, 30);
      expect(
        resolveScheduledAt(
          mode: DeliveryTimeMode.custom,
          now: now,
          customScheduledAt: custom,
        ),
        custom,
      );
    });

    test('resolves EARLY_MORNING to 07:00 today before 7AM and tomorrow after 7AM', () {
      final before7 = DateTime(2026, 12, 7, 5, 45);
      expect(
        resolveScheduledAt(mode: DeliveryTimeMode.earlyMorning, now: before7),
        DateTime(2026, 12, 7, 7, 0),
      );

      final after7 = DateTime(2026, 12, 7, 19, 30);
      expect(
        resolveScheduledAt(mode: DeliveryTimeMode.earlyMorning, now: after7),
        DateTime(2026, 12, 8, 7, 0),
      );
    });
  });

  group('VND currency helpers', () {
    test('parseVndInput parses formatted VND strings into strict int', () {
      expect(parseVndInput('0'), 0);
      expect(parseVndInput('800000'), 800000);
      expect(parseVndInput('800.000'), 800000);
      expect(parseVndInput('800,000đ'), 800000);
      expect(parseVndInput('1 250 000 VND'), 1250000);
    });

    test('parseVndInput rejects empty, negative, non-digits, and overflow', () {
      for (final bad in <String>[
        '',
        '   ',
        '-50000',
        '800k',
        '1000000000',
      ]) {
        expect(parseVndInput(bad), isNull, reason: 'Input: $bad');
      }
    });

    test('formatVndDigits and VndThousandsInputFormatter format thousands cleanly', () {
      expect(formatVndDigits(0), '0');
      expect(formatVndDigits(800000), '800.000');
      expect(formatVndDigits(1250000), '1.250.000');

      const formatter = VndThousandsInputFormatter();
      final result = formatter.formatEditUpdate(
        const TextEditingValue(text: '80.000'),
        const TextEditingValue(
          text: '800000',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      expect(result.text, '800.000');
      expect(result.selection.baseOffset, 7);

      // Mid-string edit: inserting '5' after '8' in '80.000' -> '850.000' with
      // cursor staying right after '85' (offset 2), not jumping to end.
      final midEdit = formatter.formatEditUpdate(
        const TextEditingValue(text: '80.000'),
        const TextEditingValue(
          text: '850.000',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(midEdit.text, '850.000');
      expect(midEdit.selection.baseOffset, 2);

      // Exceeding maxValue preserves old value.
      final capped = formatter.formatEditUpdate(
        const TextEditingValue(text: '500.000.000'),
        const TextEditingValue(
          text: '5000000000',
          selection: TextSelection.collapsed(offset: 10),
        ),
      );
      expect(capped.text, '500.000.000');
    });

    test('buildFlowerPhotoStoragePath and formatShortScheduledTime', () {
      expect(
        buildFlowerPhotoStoragePath('ord-abc'),
        'orders/ord-abc/flower.webp',
      );
      expect(
        formatShortScheduledTime(DateTime(2026, 12, 7, 7, 5)),
        '07:05 07/12',
      );
    });
  });
}
