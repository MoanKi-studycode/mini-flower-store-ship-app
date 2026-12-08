import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Injectable foreground GPS fetcher for `DeliveryMapScreen` route sorting.
typedef ShipperLocationFetcher = Future<LatLng?> Function();

/// Foreground-only GPS reader wrapping `geolocator` (`ACCESS_FINE_LOCATION`).
///
/// Strictly complies with `AGENTS.md`: never requests background location
/// (`LocationPermission.always`) and degrades gracefully to `null` when GPS is
/// disabled or permission is denied so offline/fallback routing still works.
class ShipperLocationService {
  ShipperLocationService({
    Future<bool> Function()? isLocationServiceEnabled,
    Future<LocationPermission> Function()? checkPermission,
    Future<LocationPermission> Function()? requestPermission,
    Future<Position> Function({LocationSettings? locationSettings})?
    getCurrentPosition,
    Future<Position?> Function()? getLastKnownPosition,
  }) : _isLocationServiceEnabled =
           isLocationServiceEnabled ?? Geolocator.isLocationServiceEnabled,
       _checkPermission = checkPermission ?? Geolocator.checkPermission,
       _requestPermission = requestPermission ?? Geolocator.requestPermission,
       _getCurrentPosition =
           getCurrentPosition ?? Geolocator.getCurrentPosition,
       _getLastKnownPosition =
           getLastKnownPosition ?? Geolocator.getLastKnownPosition;

  final Future<bool> Function() _isLocationServiceEnabled;
  final Future<LocationPermission> Function() _checkPermission;
  final Future<LocationPermission> Function() _requestPermission;
  final Future<Position> Function({LocationSettings? locationSettings})
  _getCurrentPosition;
  final Future<Position?> Function() _getLastKnownPosition;

  /// Fetches the latest foreground GPS fix, falling back to last known position
  /// and returning `null` on permission denial, disabled GPS, or timeout.
  Future<LatLng?> getCurrentLocation() async {
    try {
      final serviceEnabled = await _isLocationServiceEnabled();
      if (!serviceEnabled) {
        return await _tryLastKnown();
      }

      var permission = await _checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await _requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever ||
          permission == LocationPermission.unableToDetermine) {
        return null;
      }

      final position = await _getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 6),
        ),
      );
      if (position.latitude.isFinite && position.longitude.isFinite) {
        return LatLng(position.latitude, position.longitude);
      }
      return await _tryLastKnown();
    } catch (_) {
      return _tryLastKnown();
    }
  }

  Future<LatLng?> _tryLastKnown() async {
    try {
      final last = await _getLastKnownPosition();
      if (last != null &&
          last.latitude.isFinite &&
          last.longitude.isFinite) {
        return LatLng(last.latitude, last.longitude);
      }
    } catch (_) {
      // Ignore platform errors (e.g. MissingPluginException in unit tests).
    }
    return null;
  }
}
