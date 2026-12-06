import 'package:flower_ship_app/core/zalo/zalo.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:mocktail/mocktail.dart';

class _MockUrlAllowlistGuard extends Mock implements UrlAllowlistGuard {}

void main() {
  setUpAll(() {
    registerFallbackValue(Uri.parse('https://maps.app.goo.gl/fallback'));
  });

  group('ZaloParser.extractVietnamPhone', () {
    test('extracts and normalizes mobile formats (0, +84, 84, dots, hyphens, spaces)', () {
      expect(ZaloParser.extractVietnamPhone('Chú Bảy 0905123456'), '0905123456');
      expect(ZaloParser.extractVietnamPhone('Gọi 0905.123.456 giúp em'), '0905123456');
      expect(ZaloParser.extractVietnamPhone('SĐT: 0905-123-456'), '0905123456');
      expect(ZaloParser.extractVietnamPhone('Khách +84 905 123 456'), '0905123456');
      expect(ZaloParser.extractVietnamPhone('Số 84912345678 giao gấp'), '0912345678');
      expect(ZaloParser.extractVietnamPhone('(+84) 38 123 4567'), '0381234567');
    });

    test('supports 11-digit Vietnam landline numbers and ignores URLs or bank numbers', () {
      expect(
        ZaloParser.extractVietnamPhone('Nhà hàng 0258 3812 345'),
        '02583812345',
      );
      expect(
        ZaloParser.extractVietnamPhone(
          'STK VCB 19034567890123 https://maps.google.com/?cid=0905123456',
        ),
        isNull,
      );
      // Zero-width space & NBSP pasted from Zalo/iOS contacts.
      expect(
        ZaloParser.extractVietnamPhone('Chị Hoa 0905\u200B123\u00A0456'),
        '0905123456',
      );
    });
  });

  group('ZaloParser.extractCoordinatesFromUri priority (!3d!4d -> q=/ll= -> @lat,lng)', () {
    test('prefers !3d!4d pin over q=/ll= and @viewport coordinates', () {
      final uri = Uri.parse(
        'https://www.google.com/maps/place/Nha+Hang/@12.2000,109.1000,15z/data=!3m1!4b1!4m6!3m5!1s0x0!8m2!3d12.2388!4d109.1967?q=12.1111,109.2222',
      );

      final coords = ZaloParser.extractCoordinatesFromUri(uri);
      expect(coords, const LatLng(12.2388, 109.1967));
    });

    test('handles percent-encoded %213d / %214d at priority 1', () {
      final uri = Uri.parse(
        'https://www.google.com/maps/place/ABC/@12.20,109.10,16z/data=%213d12.2456%214d109.1899',
      );

      expect(
        ZaloParser.extractCoordinatesFromUri(uri),
        const LatLng(12.2456, 109.1899),
      );
    });

    test('prefers q= and ll= over @viewport coordinates when !3d!4d is absent', () {
      final qUri = Uri.parse(
        'https://maps.google.com/?q=loc:12.2388,109.1967+(Nha+hang+ABC)&ll=12.10,109.10',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(qUri),
        const LatLng(12.2388, 109.1967),
      );

      final qVsAtUri = Uri.parse(
        'https://www.google.com/maps/@12.0000,109.0000,14z?q=12.2388,109.1967',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(qVsAtUri),
        const LatLng(12.2388, 109.1967),
      );

      final llUri = Uri.parse(
        'https://www.google.com/maps/@12.0000,109.0000,14z?ll=12.2512,%20109.1912',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(llUri),
        const LatLng(12.2512, 109.1912),
      );
    });

    test('falls back to @lat,lng when neither !3d!4d nor q=/ll= is present', () {
      final atUri = Uri.parse(
        'https://www.google.com/maps/@12.2388,109.1967,17z',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(atUri),
        const LatLng(12.2388, 109.1967),
      );

      final negativeUri = Uri.parse(
        'https://www.google.com/maps/@-33.8688,151.2093,15z',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(negativeUri),
        const LatLng(-33.8688, 151.2093),
      );
    });

    test('rejects out-of-range coordinates and returns null', () {
      final invalidBang = Uri.parse(
        'https://www.google.com/maps/place/Test/data=!3d95.0!4d200.0',
      );
      expect(ZaloParser.extractCoordinatesFromUri(invalidBang), isNull);
    });

    test('extracts destination pin (last !3d!4d), /maps/search/lat,+lng, and query= param', () {
      final multiPinDir = Uri.parse(
        'https://www.google.com/maps/dir/12.20,109.10/12.24,109.19/data=!1m5!3d12.2000!4d109.1000!1m5!3d12.2450!4d109.1950',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(multiPinDir),
        const LatLng(12.2450, 109.1950),
      );

      final searchPathUri = Uri.parse(
        'https://www.google.com/maps/search/12.2388,+109.1967?entry=tts',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(searchPathUri),
        const LatLng(12.2388, 109.1967),
      );

      final apiQueryUri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=12.2388%2C109.1967',
      );
      expect(
        ZaloParser.extractCoordinatesFromUri(apiQueryUri),
        const LatLng(12.2388, 109.1967),
      );
    });
  });

  group('ZaloParser.parse end-to-end & safe fallbacks', () {
    test('expands short maps.app.goo.gl link via UrlAllowlistGuard and extracts pin + phone + note', () async {
      final mockGuard = _MockUrlAllowlistGuard();
      final shortUri = Uri.parse('https://maps.app.goo.gl/xyz123');
      final finalUri = Uri.parse(
        'https://www.google.com/maps/place/Nha+hang+ABC/@12.22,109.18,16z/data=!4m2!3d12.2388!4d109.1967',
      );

      when(() => mockGuard.isAllowedUrl('https://maps.app.goo.gl/xyz123'))
          .thenReturn(true);
      when(() => mockGuard.validateUrl('https://maps.app.goo.gl/xyz123'))
          .thenReturn(shortUri);
      when(() => mockGuard.expandUri(shortUri)).thenAnswer(
        (_) async => ResolvedGoogleMapsUrl(
          initialUri: shortUri,
          finalUri: finalUri,
          hopCount: 1,
          redirectChain: <Uri>[shortUri, finalUri],
        ),
      );

      final parser = ZaloParser(urlAllowlistGuard: mockGuard);
      final result = await parser.parse(
        'Chú Bảy 0905.999.888\n23 Trần Phú, Nha Trang\nhttps://maps.app.goo.gl/xyz123.\nGọi trước 5 phút',
      );

      expect(result.phone, '0905999888');
      expect(result.hasLocation, isTrue);
      expect(result.lat, 12.2388);
      expect(result.lng, 109.1967);
      expect(result.sourceUrl, shortUri);
      expect(result.expandedUrl, finalUri);
      expect(result.linkErrorCode, isNull);
      expect(result.warningMessage, isNull);
      expect(
        result.cleanedNote,
        'Chú Bảy 0905.999.888\n23 Trần Phú, Nha Trang\n.\nGọi trước 5 phút'
            .replaceAll('\n.', ''),
      );
      verify(() => mockGuard.expandUri(shortUri)).called(1);
    });

    test('extracts coordinates directly from long Google Maps URL without network expansion', () async {
      final mockGuard = _MockUrlAllowlistGuard();
      final longUri = Uri.parse(
        'https://www.google.com/maps/place/ABC/@12.21,109.17,15z/data=!3d12.2388!4d109.1967',
      );
      when(() => mockGuard.isAllowedUrl(longUri.toString())).thenReturn(true);
      when(() => mockGuard.validateUrl(longUri.toString())).thenReturn(longUri);

      final parser = ZaloParser(urlAllowlistGuard: mockGuard);
      final result = await parser.parse('Giao chị Hoa 0912345678 $longUri');

      expect(result.phone, '0912345678');
      expect(result.location, const LatLng(12.2388, 109.1967));
      expect(result.expandedUrl, longUri);
      verifyNever(() => mockGuard.expandUri(any()));
    });

    test('falls back safely with location: null when message is text-only without any link', () async {
      final parser = ZaloParser();
      final result = await parser.parse(
        '  Chị Lan +84 905 123 456  \n\n  23 Trần Phú, giao cổng phụ  ',
      );

      expect(result.hasLocation, isFalse);
      expect(result.location, isNull);
      expect(result.phone, '0905123456');
      expect(result.cleanedNote, 'Chị Lan +84 905 123 456\n23 Trần Phú, giao cổng phụ');
      expect(result.linkErrorCode, isNull);
      expect(result.warningMessage, isNull);
    });

    test('falls back safely when link is outside allowlist, preserving phone and note', () async {
      final parser = ZaloParser();
      final result = await parser.parse(
        'Khách 0905111222 xem bản đồ tại https://evil.com/maps?q=12.2,109.1 nha',
      );

      expect(result.location, isNull);
      expect(result.phone, '0905111222');
      expect(result.linkErrorCode, UrlAllowlistErrorCode.disallowedHost);
      expect(result.warningMessage, isNotEmpty);
      expect(result.cleanedNote, 'Khách 0905111222 xem bản đồ tại nha');
    });

    test('falls back safely when link expansion times out or fails over network', () async {
      final mockGuard = _MockUrlAllowlistGuard();
      final shortUri = Uri.parse('https://maps.app.goo.gl/broken');

      when(() => mockGuard.isAllowedUrl(shortUri.toString())).thenReturn(true);
      when(() => mockGuard.validateUrl(shortUri.toString())).thenReturn(shortUri);
      when(() => mockGuard.expandUri(shortUri)).thenThrow(
        UrlAllowlistException(
          code: UrlAllowlistErrorCode.timeout,
          message: 'Hết thời gian 3000ms',
          uri: shortUri,
        ),
      );

      final parser = ZaloParser(urlAllowlistGuard: mockGuard);
      final result = await parser.parse(
        'Anh Tín 0987654321\nhttps://maps.app.goo.gl/broken\nĐơn vòng hoa lớn',
      );

      expect(result.location, isNull);
      expect(result.phone, '0987654321');
      expect(result.linkErrorCode, UrlAllowlistErrorCode.timeout);
      expect(result.warningMessage, 'Hết thời gian 3000ms');
      expect(result.cleanedNote, 'Anh Tín 0987654321\nĐơn vòng hoa lớn');
    });

    test('falls back safely when expanded Google Maps link contains no coordinates', () async {
      final mockGuard = _MockUrlAllowlistGuard();
      final shortUri = Uri.parse('https://maps.app.goo.gl/nocoord');
      final searchOnlyUri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=Nha+Trang',
      );

      when(() => mockGuard.isAllowedUrl(shortUri.toString())).thenReturn(true);
      when(() => mockGuard.validateUrl(shortUri.toString())).thenReturn(shortUri);
      when(() => mockGuard.expandUri(shortUri)).thenAnswer(
        (_) async => ResolvedGoogleMapsUrl(
          initialUri: shortUri,
          finalUri: searchOnlyUri,
          hopCount: 1,
          redirectChain: <Uri>[shortUri, searchOnlyUri],
        ),
      );

      final parser = ZaloParser(urlAllowlistGuard: mockGuard);
      final result = await parser.parse('0905123456 https://maps.app.goo.gl/nocoord');

      expect(result.location, isNull);
      expect(result.phone, '0905123456');
      expect(result.expandedUrl, searchOnlyUri);
      expect(result.linkErrorCode, isNull);
      expect(result.warningMessage, isNotEmpty);
    });

    test('handles empty input, parseZaloMessage helper, and zaloParserProvider', () async {
      final emptyResult = await parseZaloMessage('   \n  ');
      expect(emptyResult.phone, isNull);
      expect(emptyResult.location, isNull);
      expect(emptyResult.cleanedNote, isEmpty);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(zaloParserProvider), isA<ZaloParser>());
    });

    test('normalizes bare maps.app.goo.gl links without https:// and strips invisible Zalo chars', () async {
      final mockGuard = _MockUrlAllowlistGuard();
      const normalizedShort = 'https://maps.app.goo.gl/AbCd123';
      final shortUri = Uri.parse(normalizedShort);
      final expandedUri = Uri.parse(
        'https://www.google.com/maps/search/12.2388,+109.1967?entry=tts',
      );

      when(() => mockGuard.isAllowedUrl(normalizedShort)).thenReturn(true);
      when(() => mockGuard.validateUrl(normalizedShort)).thenReturn(shortUri);
      when(() => mockGuard.expandUri(shortUri)).thenAnswer(
        (_) async => ResolvedGoogleMapsUrl(
          initialUri: shortUri,
          finalUri: expandedUri,
          hopCount: 1,
          redirectChain: <Uri>[shortUri, expandedUri],
        ),
      );

      final parser = ZaloParser(urlAllowlistGuard: mockGuard);
      final result = await parser.parse(
        'Giao gấp\u200B maps.app.goo.gl/AbCd123\u200B\nSĐT: 0905\u00A0888\u00A0999',
      );

      expect(result.phone, '0905888999');
      expect(result.location, const LatLng(12.2388, 109.1967));
      expect(result.sourceUrl, shortUri);
      expect(result.cleanedNote, 'Giao gấp\nSĐT: 0905 888 999');
    });
  });
}
