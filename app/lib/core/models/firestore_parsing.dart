import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';

/// Maximum number of `searchKeywords` allowed by `firestore.rules`.
const int kMaxSearchKeywords = 50;

/// Parses a required [String] field from Firestore map data.
String parseRequiredString(
  Map<String, dynamic> data,
  String key, {
  bool allowEmpty = false,
}) {
  final raw = data[key];
  if (raw is! String) {
    throw FormatException('Missing or non-string required field "$key".');
  }
  if (!allowEmpty && raw.trim().isEmpty) {
    throw FormatException('Required string field "$key" cannot be empty.');
  }
  return raw;
}

/// Parses an optional [String] field from Firestore map data.
String? parseOptionalString(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw == null) {
    return null;
  }
  if (raw is! String) {
    throw FormatException('Field "$key" must be a String or null.');
  }
  return raw;
}

/// Parses a required [bool] field from Firestore map data.
bool parseRequiredBool(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw is! bool) {
    throw FormatException('Missing or non-boolean required field "$key".');
  }
  return raw;
}

/// Parses a required [int] field (strictly rejecting [double] values).
///
/// Enforces `AGENTS.md`: VND amounts like `codAmount` must strictly be `int`.
int parseRequiredInt(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw is! int) {
    throw FormatException(
      'Missing or non-int required field "$key" (got ${raw.runtimeType}).',
    );
  }
  return raw;
}

/// Parses a required coordinate or numeric field as finite [double].
double parseRequiredDouble(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw is! num) {
    throw FormatException('Missing or non-numeric required field "$key".');
  }
  final value = raw.toDouble();
  if (!value.isFinite) {
    throw FormatException('Field "$key" must be a finite number.');
  }
  return value;
}

/// Parses an optional coordinate or numeric field as finite [double].
double? parseOptionalDouble(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw == null) {
    return null;
  }
  if (raw is! num) {
    throw FormatException('Field "$key" must be numeric or null.');
  }
  final value = raw.toDouble();
  if (!value.isFinite) {
    throw FormatException('Field "$key" must be a finite number.');
  }
  return value;
}

/// Parses a required timestamp field (`Timestamp`, `DateTime`, or ISO-8601)
/// and normalizes it to UTC.
DateTime parseRequiredDateTime(Map<String, dynamic> data, String key) {
  final parsed = parseOptionalDateTime(data, key);
  if (parsed == null) {
    throw FormatException('Missing required timestamp field "$key".');
  }
  return parsed;
}

/// Parses an optional timestamp field (`Timestamp`, `DateTime`, or ISO-8601)
/// and normalizes it to UTC.
DateTime? parseOptionalDateTime(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw == null) {
    return null;
  }
  if (raw is Timestamp) {
    return raw.toDate().toUtc();
  }
  if (raw is DateTime) {
    return raw.toUtc();
  }
  if (raw is String) {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) {
      return parsed.toUtc();
    }
  }
  throw FormatException('Field "$key" is not a valid Timestamp or DateTime.');
}

/// Parses an optional list of strings from Firestore map data.
List<String> parseStringList(Map<String, dynamic> data, String key) {
  final raw = data[key];
  if (raw == null) {
    return const <String>[];
  }
  if (raw is! List<Object?>) {
    throw FormatException('Field "$key" must be a List<String>.');
  }
  final result = <String>[];
  for (final item in raw) {
    if (item is! String) {
      throw FormatException('Field "$key" must contain only String elements.');
    }
    result.add(item);
  }
  return result;
}

/// Validates latitude `[-90, 90]` and longitude `[-180, 180]`.
void validateLatLng(double lat, double lng) {
  if (!lat.isFinite || lat < -90 || lat > 90) {
    throw RangeError('Latitude must be finite and within [-90, 90], got $lat.');
  }
  if (!lng.isFinite || lng < -180 || lng > 180) {
    throw RangeError(
      'Longitude must be finite and within [-180, 180], got $lng.',
    );
  }
}

/// Validates paired optional coordinates: both null or both valid in range.
void validateOptionalLatLngPair(double? lat, double? lng) {
  if (lat == null && lng == null) {
    return;
  }
  if (lat == null || lng == null) {
    throw ArgumentError('lat and lng must both be provided or both be null.');
  }
  validateLatLng(lat, lng);
}

/// Validates `codAmount` (non-negative `int`, and `0` when `PAID_TRANSFER`).
void validateCodAmount(int codAmount, PaymentStatus paymentStatus) {
  if (codAmount < 0) {
    throw ArgumentError.value(
      codAmount,
      'codAmount',
      'COD amount in VND must be >= 0.',
    );
  }
  if (paymentStatus == PaymentStatus.paidTransfer && codAmount != 0) {
    throw ArgumentError.value(
      codAmount,
      'codAmount',
      'codAmount must be 0 when paymentStatus is PAID_TRANSFER.',
    );
  }
}

String _stripVietnameseDiacritics(String input) {
  const accented =
      'àáạảãâầấậẩẫăằắặẳẵ'
      'èéẹẻẽêềếệểễ'
      'ìíịỉĩ'
      'òóọỏõôồốộổỗơờớợởỡ'
      'ùúụủũưừứựửữ'
      'ỳýỵỷỹ'
      'đ';
  const unaccented =
      'aaaaaaaaaaaaaaaaa'
      'eeeeeeeeeee'
      'iiiii'
      'ooooooooooooooooo'
      'uuuuuuuuuuu'
      'yyyyy'
      'd';

  // Remove NFD combining marks (e.g. pasted from Zalo/iOS) before folding NFC chars.
  final lower = input.toLowerCase().replaceAll(RegExp(r'[\u0300-\u036f]'), '');
  final buffer = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    final char = lower[i];
    final idx = accented.indexOf(char);
    buffer.write(idx >= 0 ? unaccented[idx] : char);
  }
  return buffer.toString();
}

/// Formats an integer VND amount with dot thousands separators (e.g. `800.000đ`).
String formatVndAmount(int amount) {
  final isNegative = amount < 0;
  final digits = amount.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    if (i > 0 && remaining % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }
  return '${isNegative ? '-' : ''}${buffer.toString()}đ';
}

/// Builds deduplicated, ASCII-folded search tokens (max 50) for `saved_places`.
List<String> buildSearchKeywords({
  required String placeName,
  String? phone,
  String? addressText,
}) {
  final tokens = <String>[];
  final seen = <String>{};

  void addTokensFrom(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return;
    }
    final normalized = _stripVietnameseDiacritics(raw);
    final parts = normalized.split(RegExp(r'[^a-z0-9]+'));
    for (final part in parts) {
      if (part.isEmpty || seen.contains(part)) {
        continue;
      }
      if (tokens.length >= kMaxSearchKeywords) {
        return;
      }
      seen.add(part);
      tokens.add(part);
    }
  }

  addTokensFrom(placeName);
  addTokensFrom(phone);
  addTokensFrom(addressText);

  return List<String>.unmodifiable(tokens);
}
