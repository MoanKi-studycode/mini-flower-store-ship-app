import 'package:flower_ship_app/core/models/order.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

/// How Google Maps navigation was launched (or why it failed).
enum GmapsLaunchMode {
  nativeNavigation,
  webFallback,
  invalidCoordinates,
  failed,
}

/// Outcome returned by [GmapsLauncher] methods.
@immutable
class GmapsLaunchResult {
  const GmapsLaunchResult({
    required this.launched,
    required this.mode,
    this.launchedUri,
    this.errorMessage,
  });

  final bool launched;
  final GmapsLaunchMode mode;
  final Uri? launchedUri;
  final String? errorMessage;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is GmapsLaunchResult &&
            launched == other.launched &&
            mode == other.mode &&
            launchedUri == other.launchedUri &&
            errorMessage == other.errorMessage;
  }

  @override
  int get hashCode => Object.hash(launched, mode, launchedUri, errorMessage);

  @override
  String toString() =>
      'GmapsLaunchResult(launched: $launched, mode: ${mode.name}, '
      'launchedUri: $launchedUri)';
}

typedef CanLaunchUriFn = Future<bool> Function(Uri uri);
typedef LaunchUriFn = Future<bool> Function(Uri uri, {LaunchMode mode});

/// Launches Google Maps turn-by-turn navigation directly to `(lat, lng)`.
///
/// Tries native Android `google.navigation:q=lat,lng` first and falls back to
/// the HTTPS Google Maps Directions web URL if Google Maps app is unavailable.
class GmapsLauncher {
  GmapsLauncher({CanLaunchUriFn? canLaunch, LaunchUriFn? launch})
    : _canLaunch = canLaunch ?? canLaunchUrl,
      _launch = launch ?? _defaultLaunchUrl;

  final CanLaunchUriFn _canLaunch;
  final LaunchUriFn _launch;

  static Future<bool> _defaultLaunchUrl(
    Uri uri, {
    LaunchMode mode = LaunchMode.platformDefault,
  }) => launchUrl(uri, mode: mode);

  /// Builds native Android Google Maps navigation URI: `google.navigation:q=lat,lng`.
  static Uri buildNavigationUri(double lat, double lng) => Uri.parse(
    'google.navigation:q=${_formatCoordinate(lat)},${_formatCoordinate(lng)}',
  );

  /// Builds web fallback URI: `https://www.google.com/maps/dir/?api=1&destination=lat,lng`.
  static Uri buildWebFallbackUri(double lat, double lng) => Uri.https(
    'www.google.com',
    '/maps/dir/',
    <String, String>{
      'api': '1',
      'destination': '${_formatCoordinate(lat)},${_formatCoordinate(lng)}',
    },
  );

  /// Launches Google Maps navigation to [lat], [lng] with safe web fallback.
  Future<GmapsLaunchResult> launchNavigation({
    required double lat,
    required double lng,
  }) async {
    if (!_isValidCoordinates(lat, lng)) {
      return const GmapsLaunchResult(
        launched: false,
        mode: GmapsLaunchMode.invalidCoordinates,
        errorMessage: 'Đơn hàng chưa có tọa độ hợp lệ để chỉ đường.',
      );
    }

    final nativeUri = buildNavigationUri(lat, lng);
    if (await _tryLaunch(nativeUri, mode: LaunchMode.externalApplication)) {
      return GmapsLaunchResult(
        launched: true,
        mode: GmapsLaunchMode.nativeNavigation,
        launchedUri: nativeUri,
      );
    }

    final webUri = buildWebFallbackUri(lat, lng);
    if (await _tryLaunch(webUri, mode: LaunchMode.externalApplication) ||
        await _tryLaunch(webUri, mode: LaunchMode.platformDefault)) {
      return GmapsLaunchResult(
        launched: true,
        mode: GmapsLaunchMode.webFallback,
        launchedUri: webUri,
      );
    }

    return const GmapsLaunchResult(
      launched: false,
      mode: GmapsLaunchMode.failed,
      errorMessage:
          'Không thể mở Google Maps hoặc trình duyệt để chỉ đường.',
    );
  }

  /// Launches navigation to a [LatLng] destination.
  Future<GmapsLaunchResult> launchToLatLng(LatLng destination) =>
      launchNavigation(lat: destination.latitude, lng: destination.longitude);

  /// Launches navigation directly to an [Order]'s coordinates.
  Future<GmapsLaunchResult> launchToOrder(Order order) {
    final lat = order.lat;
    final lng = order.lng;
    if (lat == null || lng == null) {
      return Future<GmapsLaunchResult>.value(
        const GmapsLaunchResult(
          launched: false,
          mode: GmapsLaunchMode.invalidCoordinates,
          errorMessage: 'Đơn hàng này chưa có tọa độ để mở Google Maps.',
        ),
      );
    }
    return launchNavigation(lat: lat, lng: lng);
  }

  Future<bool> _tryLaunch(Uri uri, {required LaunchMode mode}) async {
    try {
      final supported = await _canLaunch(uri);
      if (!supported) {
        return false;
      }
      return await _launch(uri, mode: mode);
    } catch (_) {
      return false;
    }
  }

  static String _formatCoordinate(double value) {
    final fixed = value.toStringAsFixed(6);
    final trimmed = fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return trimmed == '-0' ? '0' : trimmed;
  }

  static bool _isValidCoordinates(double lat, double lng) =>
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180;
}

/// Riverpod provider exposing [GmapsLauncher].
final gmapsLauncherProvider = Provider<GmapsLauncher>((ref) => GmapsLauncher());
