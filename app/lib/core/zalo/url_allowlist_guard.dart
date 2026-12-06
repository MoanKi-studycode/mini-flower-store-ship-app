import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Error categories raised by [UrlAllowlistGuard].
enum UrlAllowlistErrorCode {
  invalidUrl,
  disallowedScheme,
  disallowedHost,
  disallowedPort,
  disallowedPath,
  userInfoNotAllowed,
  tooManyRedirects,
  missingRedirectLocation,
  redirectLoop,
  timeout,
  networkError,
}

/// Exception thrown when a shared URL violates Google Maps allowlist or redirect policy.
@immutable
class UrlAllowlistException implements Exception {
  const UrlAllowlistException({
    required this.code,
    required this.message,
    this.uri,
    this.cause,
  });

  final UrlAllowlistErrorCode code;
  final String message;
  final Uri? uri;
  final Object? cause;

  @override
  String toString() =>
      'UrlAllowlistException(${code.name}): $message'
      '${uri == null ? '' : ' [uri=$uri]'}';
}

/// Result of safely expanding a Google Maps link within [UrlAllowlistGuard] bounds.
@immutable
class ResolvedGoogleMapsUrl {
  ResolvedGoogleMapsUrl({
    required this.initialUri,
    required this.finalUri,
    required this.hopCount,
    required List<Uri> redirectChain,
  }) : redirectChain = List<Uri>.unmodifiable(redirectChain);

  final Uri initialUri;
  final Uri finalUri;
  final int hopCount;
  final List<Uri> redirectChain;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ResolvedGoogleMapsUrl &&
            initialUri == other.initialUri &&
            finalUri == other.finalUri &&
            hopCount == other.hopCount &&
            listEquals(redirectChain, other.redirectChain);
  }

  @override
  int get hashCode =>
      Object.hash(initialUri, finalUri, hopCount, Object.hashAll(redirectChain));

  @override
  String toString() =>
      'ResolvedGoogleMapsUrl(initialUri: $initialUri, finalUri: $finalUri, '
      'hopCount: $hopCount)';
}

/// Strict SSRF & open-redirect guard for shared Google Maps URLs from Zalo.
///
/// Only allows exact hostnames (`maps.app.goo.gl`, `goo.gl`, `maps.google.com`,
/// `www.google.com`) over HTTPS, disables automatic redirects (`followRedirects: false`),
/// follows at most [defaultMaxHops] (3) manual redirects, and enforces a total
/// [defaultTimeout] (3000ms) budget.
class UrlAllowlistGuard {
  UrlAllowlistGuard({
    Dio? dio,
    this.maxHops = defaultMaxHops,
    this.timeout = defaultTimeout,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: timeout,
               sendTimeout: timeout,
               receiveTimeout: timeout,
               followRedirects: false,
               maxRedirects: 0,
             ),
           ) {
    if (maxHops < 0) {
      throw RangeError.value(maxHops, 'maxHops', 'Must be >= 0.');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'Must be > Duration.zero.');
    }
  }

  /// Strict 4-hostname allowlist mandated by `AGENTS.md` and `ARCHITECTURE.md`.
  static const Set<String> allowedHosts = <String>{
    'maps.app.goo.gl',
    'goo.gl',
    'maps.google.com',
    'www.google.com',
  };

  static const int defaultMaxHops = 3;
  static const Duration defaultTimeout = Duration(milliseconds: 3000);
  static final RegExp _unsafeRawChars = RegExp(r'[\x00-\x1F\x7F\\]');

  final Dio _dio;
  final int maxHops;
  final Duration timeout;

  /// Parses and validates [rawUrl] against the strict Google Maps allowlist.
  Uri validateUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || _unsafeRawChars.hasMatch(trimmed)) {
      throw const UrlAllowlistException(
        code: UrlAllowlistErrorCode.invalidUrl,
        message: 'URL chia sẻ không hợp lệ hoặc chứa ký tự điều khiển.',
      );
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) {
      throw const UrlAllowlistException(
        code: UrlAllowlistErrorCode.invalidUrl,
        message: 'Định dạng URL không hợp lệ.',
      );
    }
    return validateUri(parsed);
  }

  /// Validates a parsed [uri] against HTTPS, no userinfo, port 443, and [allowedHosts].
  Uri validateUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https') {
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.disallowedScheme,
        message: 'Chỉ cho phép liên kết HTTPS tới Google Maps.',
        uri: uri,
      );
    }

    final host = uri.host.toLowerCase();
    if (!uri.hasAuthority || host.isEmpty) {
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.invalidUrl,
        message: 'URL thiếu tên miền hợp lệ.',
        uri: uri,
      );
    }

    if (uri.userInfo.isNotEmpty) {
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.userInfoNotAllowed,
        message: 'URL không được chứa thông tin xác thực (@).',
        uri: uri,
      );
    }

    if (uri.hasPort && uri.port != 443) {
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.disallowedPort,
        message: 'Cổng kết nối không được phép trên liên kết bản đồ.',
        uri: uri,
      );
    }

    if (!allowedHosts.contains(host)) {
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.disallowedHost,
        message:
            'Tên miền "$host" không nằm trong danh sách Google Maps cho phép.',
        uri: uri,
      );
    }

    // Block known Google open-redirector / AMP proxy paths on www.google.com.
    if (host == 'www.google.com') {
      final path = uri.path.toLowerCase();
      if (path == '/url' ||
          path.startsWith('/url/') ||
          path == '/amp' ||
          path.startsWith('/amp/')) {
        throw UrlAllowlistException(
          code: UrlAllowlistErrorCode.disallowedPath,
          message: 'Đường dẫn chuyển hướng trung gian trên Google không được phép.',
          uri: uri,
        );
      }
    }

    return uri;
  }

  /// Returns `true` if [rawUrl] is a valid allowlisted Google Maps HTTPS URL.
  bool isAllowedUrl(String rawUrl) {
    try {
      validateUrl(rawUrl);
      return true;
    } on UrlAllowlistException {
      return false;
    }
  }

  /// Returns `true` if [uri] is a valid allowlisted Google Maps HTTPS URI.
  bool isAllowedUri(Uri uri) {
    try {
      validateUri(uri);
      return true;
    } on UrlAllowlistException {
      return false;
    }
  }

  /// Expands [rawUrl] via manual redirects (`followRedirects: false`) up to [maxHops].
  Future<ResolvedGoogleMapsUrl> expand(String rawUrl) {
    final startUri = validateUrl(rawUrl);
    return expandUri(startUri);
  }

  /// Expands a parsed [uri] via manual redirects (`followRedirects: false`) up to [maxHops].
  Future<ResolvedGoogleMapsUrl> expandUri(Uri uri) async {
    final startUri = validateUri(uri);
    final stopwatch = Stopwatch()..start();

    var currentUri = startUri;
    var hops = 0;
    final visited = <String>{startUri.toString()};
    final chain = <Uri>[startUri];

    while (true) {
      final remaining = timeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        throw UrlAllowlistException(
          code: UrlAllowlistErrorCode.timeout,
          message:
              'Hết thời gian mở rộng liên kết Google Maps (${timeout.inMilliseconds}ms).',
          uri: currentUri,
        );
      }

      final response = await _sendManualHop(currentUri, remaining);
      final statusCode = response.statusCode ?? 0;

      if (_isRedirectStatus(statusCode)) {
        if (hops >= maxHops) {
          throw UrlAllowlistException(
            code: UrlAllowlistErrorCode.tooManyRedirects,
            message: 'Liên kết chuyển hướng vượt quá $maxHops bước cho phép.',
            uri: currentUri,
          );
        }

        final rawLocation = response.headers.value('location')?.trim();
        if (rawLocation == null || rawLocation.isEmpty) {
          throw UrlAllowlistException(
            code: UrlAllowlistErrorCode.missingRedirectLocation,
            message: 'Máy chủ chuyển hướng nhưng thiếu header Location.',
            uri: currentUri,
          );
        }

        if (_unsafeRawChars.hasMatch(rawLocation)) {
          throw UrlAllowlistException(
            code: UrlAllowlistErrorCode.invalidUrl,
            message: 'Header Location chứa ký tự không an toàn.',
            uri: currentUri,
          );
        }

        final parsedLocation = Uri.tryParse(rawLocation);
        if (parsedLocation == null) {
          throw UrlAllowlistException(
            code: UrlAllowlistErrorCode.invalidUrl,
            message: 'Header Location không phải URI hợp lệ.',
            uri: currentUri,
          );
        }

        final nextUri = currentUri.resolveUri(parsedLocation);
        validateUri(nextUri);

        final nextKey = nextUri.toString();
        if (!visited.add(nextKey)) {
          throw UrlAllowlistException(
            code: UrlAllowlistErrorCode.redirectLoop,
            message: 'Phát hiện vòng lặp chuyển hướng trên liên kết bản đồ.',
            uri: nextUri,
          );
        }

        hops += 1;
        chain.add(nextUri);
        currentUri = nextUri;
        continue;
      }

      return ResolvedGoogleMapsUrl(
        initialUri: startUri,
        finalUri: currentUri,
        hopCount: hops,
        redirectChain: chain,
      );
    }
  }

  Future<Response<ResponseBody>> _sendManualHop(
    Uri uri,
    Duration remaining,
  ) async {
    final headResponse = await _requestSingleHop(
      uri,
      method: 'HEAD',
      remaining: remaining,
      allowMethodFallback: true,
    );

    final status = headResponse.statusCode ?? 0;
    if (status == 405 || status == 501) {
      return _requestSingleHop(
        uri,
        method: 'GET',
        remaining: remaining,
        allowMethodFallback: false,
      );
    }
    return headResponse;
  }

  Future<Response<ResponseBody>> _requestSingleHop(
    Uri uri, {
    required String method,
    required Duration remaining,
    required bool allowMethodFallback,
  }) async {
    final cancelToken = CancelToken();
    try {
      final response = await _dio
          .requestUri<ResponseBody>(
            uri,
            cancelToken: cancelToken,
            options: Options(
              method: method,
              responseType: ResponseType.stream,
              followRedirects: false,
              maxRedirects: 0,
              sendTimeout: remaining,
              receiveTimeout: remaining,
              validateStatus: (int? status) {
                if (status == null) {
                  return false;
                }
                if (allowMethodFallback && (status == 405 || status == 501)) {
                  return true;
                }
                return status >= 200 && status < 400;
              },
            ),
          )
          .timeout(
            remaining,
            onTimeout: () {
              if (!cancelToken.isCancelled) {
                cancelToken.cancel('Request exceeded ${timeout.inMilliseconds}ms');
              }
              throw TimeoutException(
                'Exceeded ${timeout.inMilliseconds}ms budget',
                remaining,
              );
            },
          );
      // Do not buffer or retain response stream body when inspecting headers.
      unawaited(response.data?.stream.drain<void>().catchError((_) {}));
      return response;
    } on TimeoutException catch (error) {
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.timeout,
        message:
            'Quá thời gian phản hồi ${timeout.inMilliseconds}ms khi mở liên kết.',
        uri: uri,
        cause: error,
      );
    } on DioException catch (error) {
      if (_isTimeoutDioException(error) || CancelToken.isCancel(error)) {
        throw UrlAllowlistException(
          code: UrlAllowlistErrorCode.timeout,
          message:
              'Quá thời gian kết nối (${timeout.inMilliseconds}ms) khi mở liên kết.',
          uri: uri,
          cause: error,
        );
      }
      throw UrlAllowlistException(
        code: UrlAllowlistErrorCode.networkError,
        message: 'Không thể mở rộng liên kết Google Maps.',
        uri: uri,
        cause: error,
      );
    }
  }

  static bool _isRedirectStatus(int statusCode) =>
      statusCode == 301 ||
      statusCode == 302 ||
      statusCode == 303 ||
      statusCode == 307 ||
      statusCode == 308;

  static bool _isTimeoutDioException(DioException error) =>
      error.type == DioExceptionType.connectionTimeout ||
      error.type == DioExceptionType.sendTimeout ||
      error.type == DioExceptionType.receiveTimeout;
}

/// Riverpod provider exposing the default [UrlAllowlistGuard].
final urlAllowlistGuardProvider = Provider<UrlAllowlistGuard>(
  (ref) => UrlAllowlistGuard(),
);
