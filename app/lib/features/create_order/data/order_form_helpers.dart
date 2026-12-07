import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flutter/services.dart';

/// Maximum single-order COD amount in VND (`500.000.000đ`) to catch accidental
/// extra-zero typos and prevent integer overflow on malformed inputs.
const int kMaxCodAmountVnd = 500000000;

/// Canonical hour (local time) used for the `Sáng sớm` (`EARLY_MORNING`) preset.
const int kEarlyMorningHour = 7;

/// Common flower shop COD presets (VND, strictly `int`) for 1-tap entry.
const List<int> kQuickCodAmountsVnd = <int>[
  300000,
  500000,
  800000,
  1000000,
];

/// Canonical Firebase Storage path for the flower sample photo under `orders/`.
///
/// Matches `ARCHITECTURE.md` (`orders/{orderId}/flower.webp`) and the 15-day
/// Storage Lifecycle prefix (`orders/`).
String buildFlowerPhotoStoragePath(String orderId) =>
    'orders/${orderId.trim()}/flower.webp';

/// Computes the target `scheduledAt` timestamp from a [DeliveryTimeMode] preset.
///
/// - `NOW`: [now]
/// - `IN_15M`: `now + 15 minutes`
/// - `IN_30M`: `now + 30 minutes`
/// - `EARLY_MORNING`: next `07:00` local time (today if currently before 07:00,
///   otherwise tomorrow at 07:00)
/// - `CUSTOM`: [customScheduledAt] when provided, otherwise `now + 1 hour`
DateTime resolveScheduledAt({
  required DeliveryTimeMode mode,
  required DateTime now,
  DateTime? customScheduledAt,
}) {
  switch (mode) {
    case DeliveryTimeMode.now:
      return now;
    case DeliveryTimeMode.in15m:
      return now.add(const Duration(minutes: 15));
    case DeliveryTimeMode.in30m:
      return now.add(const Duration(minutes: 30));
    case DeliveryTimeMode.earlyMorning:
      final localNow = now.isUtc ? now.toLocal() : now;
      final todayEarly = DateTime(
        localNow.year,
        localNow.month,
        localNow.day,
        kEarlyMorningHour,
      );
      if (localNow.isBefore(todayEarly)) {
        return todayEarly;
      }
      return DateTime(
        localNow.year,
        localNow.month,
        localNow.day + 1,
        kEarlyMorningHour,
      );
    case DeliveryTimeMode.custom:
      return customScheduledAt ?? now.add(const Duration(hours: 1));
  }
}

/// Parses a user-entered Vietnamese currency string into a strict `int` VND
/// amount (never `double`).
///
/// Accepts formatted inputs like `800.000`, `800,000đ`, `800 000 VND`.
/// Returns `null` when empty, negative, non-numeric, or above [kMaxCodAmountVnd].
int? parseVndInput(String raw) {
  final stripped = raw
      .trim()
      .replaceAll(RegExp(r'(?:vnd|đ|₫)', caseSensitive: false), '')
      .replaceAll(RegExp(r'[\s\.,_]+'), '');
  if (stripped.isEmpty) {
    return null;
  }
  if (!RegExp(r'^\d+$').hasMatch(stripped)) {
    return null;
  }
  final parsed = int.tryParse(stripped);
  if (parsed == null || parsed < 0 || parsed > kMaxCodAmountVnd) {
    return null;
  }
  return parsed;
}

/// Formats an integer VND amount with dot thousands separators without a
/// currency suffix (e.g. `800000` -> `800.000`) for TextField editing.
String formatVndDigits(int amount) {
  final digits = amount.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    if (i > 0 && remaining % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }
  return amount < 0 ? '-${buffer.toString()}' : buffer.toString();
}

/// Formats a [DateTime] concisely in local time (`HH:mm dd/MM`) for elder-friendly UI.
String formatShortScheduledTime(DateTime dateTime) {
  final local = dateTime.isUtc ? dateTime.toLocal() : dateTime;
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  final dd = local.day.toString().padLeft(2, '0');
  final mo = local.month.toString().padLeft(2, '0');
  return '$hh:$mm $dd/$mo';
}

/// [TextInputFormatter] that strips non-digits and inserts dot thousands
/// separators (`800000` -> `800.000`) while preserving cursor position for
/// mid-string edits.
class VndThousandsInputFormatter extends TextInputFormatter {
  const VndThousandsInputFormatter({this.maxValue = kMaxCodAmountVnd});

  final int maxValue;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final rawDigits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (rawDigits.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final parsed = int.tryParse(rawDigits);
    if (parsed == null || parsed > maxValue) {
      return oldValue;
    }

    final formatted = formatVndDigits(parsed);

    // Count how many digits appeared before the user's cursor in newValue,
    // accounting for leading zeros stripped by int.tryParse.
    final clampedCursor = newValue.selection.end.clamp(0, newValue.text.length);
    final rawBeforeCursor = newValue.text
        .substring(0, clampedCursor)
        .replaceAll(RegExp(r'[^0-9]'), '');
    final normalizedDigits = parsed.toString();
    final leadingZerosStripped = rawDigits.length - normalizedDigits.length;
    final targetDigitsBeforeCursor =
        (rawBeforeCursor.length - leadingZerosStripped).clamp(
          0,
          normalizedDigits.length,
        );

    var newCursorOffset = 0;
    var digitsSeen = 0;
    while (newCursorOffset < formatted.length &&
        digitsSeen < targetDigitsBeforeCursor) {
      if (formatted.codeUnitAt(newCursorOffset) >= 48 &&
          formatted.codeUnitAt(newCursorOffset) <= 57) {
        digitsSeen++;
      }
      newCursorOffset++;
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: newCursorOffset),
    );
  }
}
