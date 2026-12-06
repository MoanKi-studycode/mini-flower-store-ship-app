import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flower_ship_app/core/zalo/url_allowlist_guard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _AdapterHandler = Future<ResponseBody> Function(
  RequestOptions options,
  Stream<Uint8List>? requestStream,
  Future<void>? cancelFuture,
);

class _StubHttpClientAdapter implements HttpClientAdapter {
  _StubHttpClientAdapter(this._handler);

  final _AdapterHandler _handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return _handler(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

Dio _buildStubDio(_StubHttpClientAdapter adapter) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: UrlAllowlistGuard.defaultTimeout,
      sendTimeout: UrlAllowlistGuard.defaultTimeout,
      receiveTimeout: UrlAllowlistGuard.defaultTimeout,
      followRedirects: false,
      maxRedirects: 0,
    ),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

ResponseBody _redirectResponse(int statusCode, String? location) {
  return ResponseBody.fromString(
    '',
    statusCode,
    headers: <String, List<String>>{
      if (location != null) 'location': <String>[location],
    },
  );
}

ResponseBody _okResponse() => ResponseBody.fromString('', 200);

void main() {
  group('UrlAllowlistGuard validation', () {
    test('allows all 4 exact Google Maps hostnames over HTTPS', () {
      final guard = UrlAllowlistGuard();

      expect(
        guard.validateUrl('https://maps.app.goo.gl/AbCdEf123').host,
        'maps.app.goo.gl',
      );
      expect(
        guard.validateUrl('https://goo.gl/maps/xyz987').host,
        'goo.gl',
      );
      expect(
        guard.validateUrl('https://maps.google.com/?q=12.2388,109.1967').host,
        'maps.google.com',
      );
      expect(
        guard
            .validateUrl(
              '  HTTPS://WWW.GOOGLE.COM:443/maps/place/@12.2388,109.1967,17z  ',
            )
            .host,
        'www.google.com',
      );
      expect(guard.isAllowedUrl('https://maps.app.goo.gl/abc'), isTrue);
    });

    test('rejects disallowed hosts, lookalikes, private IPs, schemes, ports, and userInfo', () {
      final guard = UrlAllowlistGuard();

      const disallowedHosts = <String>[
        'https://evil.com/maps',
        'https://maps.google.com.evil.com/place',
        'https://sub.maps.google.com/place',
        'https://www.google.com./maps',
        'https://127.0.0.1/maps',
        'https://169.254.169.254/latest/meta-data/',
        'https://localhost/maps',
      ];
      for (final raw in disallowedHosts) {
        expect(
          () => guard.validateUrl(raw),
          throwsA(
            isA<UrlAllowlistException>().having(
              (UrlAllowlistException e) => e.code,
              'code',
              UrlAllowlistErrorCode.disallowedHost,
            ),
          ),
          reason: 'Expected disallowedHost for $raw',
        );
        expect(guard.isAllowedUrl(raw), isFalse);
      }

      const disallowedSchemes = <String>[
        'http://maps.google.com/?q=12.2,109.1',
        'http://maps.app.goo.gl/abc',
        'javascript:alert(1)',
        'file:///etc/passwd',
      ];
      for (final raw in disallowedSchemes) {
        expect(
          () => guard.validateUrl(raw),
          throwsA(
            isA<UrlAllowlistException>().having(
              (UrlAllowlistException e) => e.code,
              'code',
              UrlAllowlistErrorCode.disallowedScheme,
            ),
          ),
        );
      }

      expect(
        () => guard.validateUrl('https://maps.google.com@evil.com/maps'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.userInfoNotAllowed,
          ),
        ),
      );

      expect(
        () => guard.validateUrl('https://maps.google.com:8443/maps'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedPort,
          ),
        ),
      );

      expect(
        () => guard.validateUrl('   '),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.invalidUrl,
          ),
        ),
      );

      // Backslashes & Google open-redirector paths must be rejected.
      expect(
        () => guard.validateUrl(r'https://maps.google.com\@evil.com'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.invalidUrl,
          ),
        ),
      );
      expect(
        () => guard.validateUrl('https://www.google.com/url?q=https://evil.com'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedPath,
          ),
        ),
      );
      expect(
        () => guard.validateUrl('https://www.google.com/amp/s/evil.com'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedPath,
          ),
        ),
      );
    });
  });

  group('UrlAllowlistGuard manual redirect expansion', () {
    test('does not make any network request when initial URL is outside allowlist', () async {
      final adapter = _StubHttpClientAdapter((_, __, ___) async => _okResponse());
      final guard = UrlAllowlistGuard(dio: _buildStubDio(adapter));

      await expectLater(
        () => guard.expand('https://evil.com/phishing'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedHost,
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    });

    test('returns immediately on 200 OK with followRedirects: false', () async {
      final adapter = _StubHttpClientAdapter((_, __, ___) async => _okResponse());
      final guard = UrlAllowlistGuard(dio: _buildStubDio(adapter));

      const raw = 'https://www.google.com/maps/place/@12.2388,109.1967,17z';
      final resolved = await guard.expand(raw);

      expect(resolved.hopCount, 0);
      expect(resolved.initialUri.toString(), raw);
      expect(resolved.finalUri.toString(), raw);
      expect(resolved.redirectChain, <Uri>[Uri.parse(raw)]);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.first.followRedirects, isFalse);
      expect(adapter.requests.first.method, 'HEAD');
    });

    test('follows valid redirects up to 3 hops (boundary) and resolves relative Location', () async {
      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        switch (options.uri.toString()) {
          case 'https://goo.gl/maps/short':
            return _redirectResponse(301, 'https://maps.app.goo.gl/hop1');
          case 'https://maps.app.goo.gl/hop1':
            return _redirectResponse(302, 'https://maps.google.com/?cid=99');
          case 'https://maps.google.com/?cid=99':
            return _redirectResponse(
              302,
              'https://www.google.com/maps/place/!3d12.2388!4d109.1967',
            );
          case 'https://www.google.com/maps/place/!3d12.2388!4d109.1967':
            return _okResponse();
          default:
            return ResponseBody.fromString('not found', 404);
        }
      });
      final guard = UrlAllowlistGuard(dio: _buildStubDio(adapter));

      final resolved = await guard.expand('https://goo.gl/maps/short');

      expect(resolved.hopCount, 3);
      expect(
        resolved.finalUri.toString(),
        'https://www.google.com/maps/place/!3d12.2388!4d109.1967',
      );
      expect(resolved.redirectChain, hasLength(4));
      expect(adapter.requests, hasLength(4));

      // Also verify relative Location header resolution on allowlisted host.
      final relAdapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        if (options.uri.path == '/maps') {
          return _redirectResponse(302, '/maps/place/@12.2388,109.1967,17z');
        }
        return _okResponse();
      });
      final relGuard = UrlAllowlistGuard(dio: _buildStubDio(relAdapter));
      final relResolved = await relGuard.expand('https://www.google.com/maps');
      expect(relResolved.hopCount, 1);
      expect(
        relResolved.finalUri.toString(),
        'https://www.google.com/maps/place/@12.2388,109.1967,17z',
      );
    });

    test('blocks redirect chains exceeding maxHops (4th hop)', () async {
      var step = 0;
      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        step += 1;
        return _redirectResponse(302, 'https://maps.app.goo.gl/hop$step');
      });
      final guard = UrlAllowlistGuard(dio: _buildStubDio(adapter));

      await expectLater(
        () => guard.expand('https://maps.app.goo.gl/hop0'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.tooManyRedirects,
          ),
        ),
      );
      // Initial + 3 hops = 4 requests; 4th redirect response stops before 5th request.
      expect(adapter.requests, hasLength(4));
    });

    test('blocks mid-chain open redirect to disallowed host or HTTP downgrade before requesting it', () async {
      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        if (options.uri.host == 'maps.app.goo.gl') {
          return _redirectResponse(302, 'https://evil.com/steal-token');
        }
        return _okResponse();
      });
      final guard = UrlAllowlistGuard(dio: _buildStubDio(adapter));

      await expectLater(
        () => guard.expand('https://maps.app.goo.gl/trap'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedHost,
          ),
        ),
      );
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.first.uri.host, 'maps.app.goo.gl');

      // Protocol-relative redirect `//evil.com/foo` resolves to `https://evil.com/foo` -> blocked.
      final protoRelAdapter = _StubHttpClientAdapter(
        (_, __, ___) async => _redirectResponse(302, '//evil.com/foo'),
      );
      final protoRelGuard = UrlAllowlistGuard(dio: _buildStubDio(protoRelAdapter));
      await expectLater(
        () => protoRelGuard.expand('https://maps.app.goo.gl/proto-rel'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedHost,
          ),
        ),
      );
      expect(protoRelAdapter.requests, hasLength(1));

      // HTTP downgrade redirect -> blocked.
      final downgradeAdapter = _StubHttpClientAdapter(
        (_, __, ___) async =>
            _redirectResponse(301, 'http://maps.google.com/?q=12.2,109.1'),
      );
      final downgradeGuard = UrlAllowlistGuard(dio: _buildStubDio(downgradeAdapter));
      await expectLater(
        () => downgradeGuard.expand('https://maps.app.goo.gl/downgrade'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.disallowedScheme,
          ),
        ),
      );
    });

    test('detects redirect loops and missing Location headers', () async {
      final loopAdapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        if (options.uri.path == '/a') {
          return _redirectResponse(302, 'https://maps.app.goo.gl/b');
        }
        return _redirectResponse(302, 'https://maps.app.goo.gl/a');
      });
      final loopGuard = UrlAllowlistGuard(dio: _buildStubDio(loopAdapter));

      await expectLater(
        () => loopGuard.expand('https://maps.app.goo.gl/a'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.redirectLoop,
          ),
        ),
      );

      final missingLocAdapter = _StubHttpClientAdapter(
        (_, __, ___) async => _redirectResponse(302, null),
      );
      final missingLocGuard = UrlAllowlistGuard(dio: _buildStubDio(missingLocAdapter));

      await expectLater(
        () => missingLocGuard.expand('https://maps.app.goo.gl/noloc'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.missingRedirectLocation,
          ),
        ),
      );

      // Malformed or backslash-injected Location header returns UrlAllowlistException(invalidUrl).
      final badLocAdapter = _StubHttpClientAdapter(
        (_, __, ___) async => _redirectResponse(302, r'https://evil.com\@maps.google.com'),
      );
      final badLocGuard = UrlAllowlistGuard(dio: _buildStubDio(badLocAdapter));
      await expectLater(
        () => badLocGuard.expand('https://maps.app.goo.gl/badloc'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.invalidUrl,
          ),
        ),
      );
    });

    test('falls back to GET with followRedirects: false when HEAD returns 405', () async {
      final adapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        if (options.uri.host == 'maps.app.goo.gl') {
          if (options.method == 'HEAD') {
            return ResponseBody.fromString('', 405);
          }
          return _redirectResponse(
            302,
            'https://www.google.com/maps/place/!3d12.2388!4d109.1967',
          );
        }
        return _okResponse();
      });
      final guard = UrlAllowlistGuard(dio: _buildStubDio(adapter));

      final resolved = await guard.expand('https://maps.app.goo.gl/get-fallback');
      expect(resolved.hopCount, 1);
      expect(
        resolved.finalUri.toString(),
        'https://www.google.com/maps/place/!3d12.2388!4d109.1967',
      );
      expect(
        adapter.requests.map((RequestOptions r) => r.method).toList(),
        <String>['HEAD', 'GET', 'HEAD'],
      );
      expect(
        adapter.requests.every((RequestOptions r) => r.followRedirects == false),
        isTrue,
      );
    });
  });

  group('UrlAllowlistGuard timeout and provider', () {
    test('defaults timeout to 3000ms and maps Dio timeout errors cleanly', () async {
      expect(
        UrlAllowlistGuard.defaultTimeout,
        const Duration(milliseconds: 3000),
      );
      expect(UrlAllowlistGuard.defaultMaxHops, 3);

      final dioTimeoutAdapter = _StubHttpClientAdapter((RequestOptions options, _, __) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      });
      final guard = UrlAllowlistGuard(dio: _buildStubDio(dioTimeoutAdapter));

      await expectLater(
        () => guard.expand('https://maps.app.goo.gl/slow'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.timeout,
          ),
        ),
      );
    });

    test('enforces total timeout budget across slow responses and cancels token', () async {
      var tokenCancelled = false;
      final slowAdapter = _StubHttpClientAdapter((_, __, Future<void>? cancelFuture) async {
        if (cancelFuture != null) {
          unawaited(cancelFuture.then((_) => tokenCancelled = true));
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return _okResponse();
      });
      final guard = UrlAllowlistGuard(
        dio: _buildStubDio(slowAdapter),
        timeout: const Duration(milliseconds: 30),
      );

      await expectLater(
        () => guard.expand('https://maps.app.goo.gl/hang'),
        throwsA(
          isA<UrlAllowlistException>().having(
            (UrlAllowlistException e) => e.code,
            'code',
            UrlAllowlistErrorCode.timeout,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(tokenCancelled, isTrue);
    });

    test('urlAllowlistGuardProvider resolves in ProviderContainer', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final guard = container.read(urlAllowlistGuardProvider);
      expect(guard.maxHops, UrlAllowlistGuard.defaultMaxHops);
      expect(guard.timeout, UrlAllowlistGuard.defaultTimeout);
    });
  });
}
