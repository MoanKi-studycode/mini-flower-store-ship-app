/// Synthetic email domain mapped from family member phone numbers (`AGENTS.md`).
const String kShopLocalEmailDomain = 'shop.local';

final RegExp _stripPhoneNoiseRegex = RegExp(
  r'[\s\.\-\(\)\u200B-\u200D\uFEFF\u00A0]+',
);
final RegExp _validVnPhoneRegex = RegExp(r'^0[235789]\d{8,9}$');

/// Normalizes a raw Vietnamese phone number entered by the user.
///
/// Strips spaces, dots, hyphens, parentheses, and invisible characters, and
/// converts `+84` / `84` country prefixes into the canonical leading-`0`
/// format (e.g. `+84 905.111.222` -> `0905111222`).
///
/// Returns `null` when the input does not match a valid 10–11 digit VN phone.
String? normalizeLoginPhone(String rawInput) {
  final cleaned = rawInput.trim().replaceAll(_stripPhoneNoiseRegex, '');
  if (cleaned.isEmpty) {
    return null;
  }

  var candidate = cleaned;
  if (candidate.startsWith('+84')) {
    candidate = '0${candidate.substring(3)}';
  } else if (candidate.startsWith('84') && candidate.length >= 11) {
    candidate = '0${candidate.substring(2)}';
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
