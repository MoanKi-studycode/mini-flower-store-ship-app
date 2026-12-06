/// Synthetic email domain mapped from family member phone numbers (`AGENTS.md`).
const String kShopLocalEmailDomain = 'shop.local';

final RegExp _stripPhoneNoiseRegex = RegExp(
  r'[\s\.\-\(\)\u200B-\u200D\uFEFF\u00A0]+',
);

/// Strict post-2018 Vietnam phone format:
/// - 10-digit mobile numbers (`03`, `05`, `07`, `08`, `09` + 8 digits)
/// - 11-digit landline numbers (`02` + 9 digits)
final RegExp _validVnPhoneRegex = RegExp(r'^(?:0[35789]\d{8}|02\d{9})$');

/// Normalizes a raw Vietnamese phone number entered by the user.
///
/// Strips spaces, dots, hyphens, parentheses, and invisible characters, and
/// converts `+84`, `+840`, `0084`, or `84` country prefixes into the canonical
/// leading-`0` format (e.g. `+84 (0) 905.111-222` -> `0905111222`).
///
/// Returns `null` when the input does not match a valid VN phone number.
String? normalizeLoginPhone(String rawInput) {
  final cleaned = rawInput.trim().replaceAll(_stripPhoneNoiseRegex, '');
  if (cleaned.isEmpty) {
    return null;
  }

  var candidate = cleaned;
  if (candidate.startsWith('+84')) {
    candidate = candidate.substring(3);
    candidate = candidate.startsWith('0') ? candidate : '0$candidate';
  } else if (candidate.startsWith('0084')) {
    candidate = candidate.substring(4);
    candidate = candidate.startsWith('0') ? candidate : '0$candidate';
  } else if (candidate.startsWith('84') && candidate.length >= 11) {
    candidate = candidate.substring(2);
    candidate = candidate.startsWith('0') ? candidate : '0$candidate';
  }

  if (!_validVnPhoneRegex.hasMatch(candidate)) {
    return null;
  }
  return candidate;
}

/// Maps a raw Vietnamese phone input to the Firebase Auth synthetic email
/// `<normalizedPhone>@shop.local`.
///
/// Returns `null` if [rawPhone] is not a valid Vietnamese phone number.
String? mapPhoneToShopEmail(String rawPhone) {
  final normalized = normalizeLoginPhone(rawPhone);
  if (normalized == null) {
    return null;
  }
  return '$normalized@$kShopLocalEmailDomain';
}
