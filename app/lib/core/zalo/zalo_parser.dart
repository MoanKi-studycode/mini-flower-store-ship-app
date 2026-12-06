import 'package:flower_ship_app/core/zalo/url_allowlist_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

/// Parsed result from a shared Zalo message or Google Maps link.
@immutable
class ZaloParseResult {
  const ZaloParseResult({
    required this.rawText,
    this.phone,
    this.location,
    this.sourceUrl,
    this.expandedUrl,
    required this.cleanedNote,
    this.linkErrorCode,
    this.warningMessage,
  });

  final String rawText;
  final String? phone;
  final LatLng? location;
  final Uri? sourceUrl;
  final Uri? expandedUrl;
  final String cleanedNote;
  final UrlAllowlistErrorCode? linkErrorCode;
  final String? warningMessage;

  bool get hasLocation => location != null;
  double? get lat => location?.latitude;
  double? get lng => location?.longitude;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ZaloParseResult &&
            rawText == other.rawText &&
            phone == other.phone &&
            location == other.location &&
            sourceUrl == other.sourceUrl &&
            expandedUrl == other.expandedUrl &&
            cleanedNote == other.cleanedNote &&
            linkErrorCode == other.linkErrorCode &&
            warningMessage == other.warningMessage;
  }

  @override
  int get hashCode => Object.hash(
    rawText,
    phone,
    location,
    sourceUrl,
    expandedUrl,
    cleanedNote,
    linkErrorCode,
    warningMessage,
  );

  @override
  String toString() =>
      'ZaloParseResult(phone: $phone, hasLocation: $hasLocation, '
      'linkErrorCode: $linkErrorCode)';
}

/// Parses shared Zalo messages to extract Vietnamese phone numbers, clean notes,
/// and Google Maps coordinates via [UrlAllowlistGuard].
///
/// Coordinate extraction priority (`AGENTS.md` / `ARCHITECTURE.md` 4.1):
/// 1. `!3d<lat>!4d<lng>`
/// 2. `q=` or `ll=` query parameter
/// 3. `@<lat>,<lng>`
///
/// Always falls back safely to `location: null` when links fail or are absent,
/// preserving extracted phone and cleaned note without throwing.
class ZaloParser {
  ZaloParser({UrlAllowlistGuard? urlAllowlistGuard})
    : _guard = urlAllowlistGuard ?? UrlAllowlistGuard();

  final UrlAllowlistGuard _guard;

  static final RegExp _invisibleCharsPattern = RegExp(r'[\u200B-\u200F\uFEFF]');
  static final RegExp _urlPattern = RegExp(
    r'''(?:https?://|(?<![A-Za-z0-9.\-])(?:maps\.app\.goo\.gl|goo\.gl/maps|maps\.google\.com|www\.google\.com/maps)/)[^\s<>"'()\[\]{}]+''',
    caseSensitive: false,
  );
  static final RegExp _hasSchemePattern = RegExp(
    r'^https?://',
    caseSensitive: false,
  );
  static final RegExp _trailingPunctuation = RegExp(r'[.,;!?]+$');

  static final RegExp _vnMobilePattern = RegExp(
    r'(?<![0-9])(?:\+?84|\(\+?84\)|0)[\s.\-]*([35789](?:[\s.\-]*\d){8})(?![0-9])',
  );
  static final RegExp _vnLandlinePattern = RegExp(
    r'(?<![0-9])(?:\+?84|\(\+?84\)|0)[\s.\-]*(2(?:[\s.\-]*\d){9})(?![0-9])',
  );

  static final RegExp _bang3d4dPattern = RegExp(
    r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)',
  );
  static final RegExp _latLngPairPattern = RegExp(
    r'(?:^|loc:|[^0-9.\-])(-?\d{1,3}(?:\.\d+)?)\s*,\s*\+?(-?\d{1,3}(?:\.\d+)?)(?![0-9.])',
    caseSensitive: false,
  );
  static final RegExp _searchPathLatLngPattern = RegExp(
    r'/maps/search/(-?\d{1,3}(?:\.\d+)?),\+?(-?\d{1,3}(?:\.\d+)?)',
    caseSensitive: false,
  );
  static final RegExp _atViewportPattern = RegExp(
    r'@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)',
  );

  static String _normalizeZaloText(String rawText) => rawText
      .replaceAll(_invisibleCharsPattern, '')
      .replaceAll('\u00A0', ' ');

  /// Extracts URL strings from [rawText], trimming trailing sentence punctuation
  /// and prepending `https://` for bare Google Maps links pasted from Zalo.
  static List<String> extractUrls(String rawText) {
    final normalized = _normalizeZaloText(rawText);
    final urls = <String>[];
    for (final match in _urlPattern.allMatches(normalized)) {
      final raw = match.group(0);
      if (raw == null) {
        continue;
      }
      final cleaned = raw.replaceAll(_trailingPunctuation, '');
      if (cleaned.isEmpty) {
        continue;
      }
      urls.add(
        _hasSchemePattern.hasMatch(cleaned) ? cleaned : 'https://$cleaned',
      );
    }
    return urls;
  }

  /// Extracts and normalizes a Vietnamese phone number (`0...`) from [rawText].
  static String? extractVietnamPhone(String rawText) {
    final normalized = _normalizeZaloText(rawText);
    final textWithoutUrls = _stripUrls(normalized);

    final mobileMatch = _vnMobilePattern.firstMatch(textWithoutUrls);
    if (mobileMatch != null) {
      final digits = _digitsOnly(mobileMatch.group(1) ?? '');
      if (digits.length == 9) {
        return '0$digits';
      }
    }

    final landlineMatch = _vnLandlinePattern.firstMatch(textWithoutUrls);
    if (landlineMatch != null) {
      final digits = _digitsOnly(landlineMatch.group(1) ?? '');
      if (digits.length == 10) {
        return '0$digits';
      }
    }

    return null;
  }

  /// Extracts `{ lat, lng }` from a Google Maps [uri] in strict priority:
  /// `!3d!4d` -> `q=/ll=/query=` -> `@lat,lng` (or `/maps/search/lat,lng`).
  static LatLng? extractCoordinatesFromUri(Uri uri) {
    final rawString = uri.toString();
    final decodedString = _safeDecodeFull(rawString);

    // Priority 1: !3d<lat>!4d<lng> (prefer last valid pin for /dir/ or multi-pin URLs)
    final bangCoord =
        _extractLastValidPair(_bang3d4dPattern, rawString) ??
        _extractLastValidPair(_bang3d4dPattern, decodedString);
    if (bangCoord != null) {
      return bangCoord;
    }

    // Priority 2: q=, ll=, or query= query parameters
    for (final key in const <String>['q', 'll', 'query']) {
      final param = uri.queryParameters[key];
      if (param != null) {
        final coord = _extractLatLngFromText(param);
        if (coord != null) {
          return coord;
        }
      }
    }

    // Priority 3: @<lat>,<lng> viewport center or /maps/search/<lat>,<lng>
    return _extractFirstValidPair(_atViewportPattern, rawString) ??
        _extractFirstValidPair(_atViewportPattern, decodedString) ??
        _extractFirstValidPair(_searchPathLatLngPattern, rawString) ??
        _extractFirstValidPair(_searchPathLatLngPattern, decodedString);
  }

  /// Parses [rawText] from Zalo Share and resolves any allowlisted Maps link.
  Future<ZaloParseResult> parse(String rawText) async {
    final urls = extractUrls(rawText);
    final phone = extractVietnamPhone(rawText);
    final cleanedNote = _buildCleanedNote(rawText);

    if (urls.isEmpty) {
      return ZaloParseResult(
        rawText: rawText,
        phone: phone,
        cleanedNote: cleanedNote,
      );
    }

    final targetUrl = _pickTargetUrl(urls);
    final parsedTarget = Uri.tryParse(targetUrl);

    try {
      final validatedUri = _guard.validateUrl(targetUrl);

      final directCoords = extractCoordinatesFromUri(validatedUri);
      if (directCoords != null) {
        return ZaloParseResult(
          rawText: rawText,
          phone: phone,
          location: directCoords,
          sourceUrl: validatedUri,
          expandedUrl: validatedUri,
          cleanedNote: cleanedNote,
        );
      }

      final resolved = await _guard.expandUri(validatedUri);
      LatLng? expandedCoords = extractCoordinatesFromUri(resolved.finalUri);
      if (expandedCoords == null) {
        for (final hopUri in resolved.redirectChain.reversed) {
          expandedCoords = extractCoordinatesFromUri(hopUri);
          if (expandedCoords != null) {
            break;
          }
        }
      }

      if (expandedCoords == null) {
        return ZaloParseResult(
          rawText: rawText,
          phone: phone,
          location: null,
          sourceUrl: validatedUri,
          expandedUrl: resolved.finalUri,
          cleanedNote: cleanedNote,
          warningMessage:
              'Không trích xuất được tọa độ từ link bản đồ, vui lòng tìm địa chỉ hoặc chấm ghim tay.',
        );
      }

      return ZaloParseResult(
        rawText: rawText,
        phone: phone,
        location: expandedCoords,
        sourceUrl: validatedUri,
        expandedUrl: resolved.finalUri,
        cleanedNote: cleanedNote,
      );
    } on UrlAllowlistException catch (error) {
      return ZaloParseResult(
        rawText: rawText,
        phone: phone,
        location: null,
        sourceUrl: error.uri ?? parsedTarget,
        cleanedNote: cleanedNote,
        linkErrorCode: error.code,
        warningMessage: error.message,
      );
    } catch (_) {
      return ZaloParseResult(
        rawText: rawText,
        phone: phone,
        location: null,
        sourceUrl: parsedTarget,
        cleanedNote: cleanedNote,
        warningMessage:
            'Không thể xử lý link bản đồ, vui lòng nhập địa chỉ thủ công.',
      );
    }
  }

  String _pickTargetUrl(List<String> urls) {
    for (final candidate in urls) {
      if (_guard.isAllowedUrl(candidate)) {
        return candidate;
      }
    }
    return urls.first;
  }

  static String _stripUrls(String text) => text.replaceAll(_urlPattern, ' ');

  static String _buildCleanedNote(String rawText) {
    final withoutUrls = _stripUrls(_normalizeZaloText(rawText));
    final lines = withoutUrls
        .split(RegExp(r'\r?\n'))
        .map((String line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .where((String line) => line.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  static String _digitsOnly(String value) =>
      value.replaceAll(RegExp(r'\D'), '');

  static String _safeDecodeFull(String value) {
    try {
      return Uri.decodeFull(value);
    } catch (_) {
      return value;
    }
  }

  static LatLng? _extractLatLngFromText(String raw) {
    final decoded = _safeDecodeFull(raw);
    return _extractFirstValidPair(_latLngPairPattern, raw) ??
        _extractFirstValidPair(_latLngPairPattern, decoded);
  }

  static LatLng? _extractFirstValidPair(RegExp pattern, String input) {
    for (final match in pattern.allMatches(input)) {
      final lat = double.tryParse(match.group(1) ?? '');
      final lng = double.tryParse(match.group(2) ?? '');
      final valid = _toValidLatLng(lat, lng);
      if (valid != null) {
        return valid;
      }
    }
    return null;
  }

  static LatLng? _extractLastValidPair(RegExp pattern, String input) {
    LatLng? lastValid;
    for (final match in pattern.allMatches(input)) {
      final lat = double.tryParse(match.group(1) ?? '');
      final lng = double.tryParse(match.group(2) ?? '');
      final valid = _toValidLatLng(lat, lng);
      if (valid != null) {
        lastValid = valid;
      }
    }
    return lastValid;
  }

  static LatLng? _toValidLatLng(double? lat, double? lng) {
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return null;
    }
    if (lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      return null;
    }
    return LatLng(lat, lng);
  }
}

/// Convenience top-level entrypoint matching `ARCHITECTURE.md` Section 4.1.
Future<ZaloParseResult> parseZaloMessage(
  String rawText, {
  UrlAllowlistGuard? guard,
}) {
  return ZaloParser(urlAllowlistGuard: guard).parse(rawText);
}

/// Riverpod provider exposing [ZaloParser] backed by [urlAllowlistGuardProvider].
final zaloParserProvider = Provider<ZaloParser>(
  (ref) => ZaloParser(urlAllowlistGuard: ref.watch(urlAllowlistGuardProvider)),
);
