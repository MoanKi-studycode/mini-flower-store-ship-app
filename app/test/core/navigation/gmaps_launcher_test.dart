import 'package:flower_ship_app/core/models/models.dart';
import 'package:flower_ship_app/core/navigation/gmaps_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  group('GmapsLauncher URI builders', () {
    test('builds exact google.navigation and web fallback URIs without scientific notation', () {
      expect(
        GmapsLauncher.buildNavigationUri(12.2388, 109.1967).toString(),
        'google.navigation:q=12.2388,109.1967',
      );
      expect(
        GmapsLauncher.buildWebFallbackUri(12.2388, 109.1967).toString(),
        'https://www.google.com/maps/dir/?api=1&destination=12.2388%2C109.1967',
      );
      expect(
        GmapsLauncher.buildNavigationUri(0.000001, -0.0).toString(),
        'google.navigation:q=0.000001,0',
      );
    });
  });

  group('GmapsLauncher.launchNavigation', () {
    test('launches native google.navigation URI first when supported', () async {
      final launchedUris = <Uri>[];
      final launcher = GmapsLauncher(
        canLaunch: (Uri uri) async => uri.scheme == 'google.navigation',
        launch: (Uri uri, {LaunchMode mode = LaunchMode.platformDefault}) async {
          expect(mode, LaunchMode.externalApplication);
          launchedUris.add(uri);
          return true;
        },
      );

      final result = await launcher.launchToLatLng(
        const LatLng(12.2388, 109.1967),
      );

      expect(result.launched, isTrue);
      expect(result.mode, GmapsLaunchMode.nativeNavigation);
      expect(
        result.launchedUri.toString(),
        'google.navigation:q=12.2388,109.1967',
      );
      expect(launchedUris, hasLength(1));
    });

    test('falls back to web Directions URL when native Google Maps is unavailable or throws', () async {
      final launchedUris = <Uri>[];
      final launcher = GmapsLauncher(
        canLaunch: (Uri uri) async => uri.scheme == 'https',
        launch: (Uri uri, {LaunchMode mode = LaunchMode.platformDefault}) async {
          launchedUris.add(uri);
          return true;
        },
      );

      final result = await launcher.launchNavigation(
        lat: 12.2388,
        lng: 109.1967,
      );

      expect(result.launched, isTrue);
      expect(result.mode, GmapsLaunchMode.webFallback);
      expect(result.launchedUri?.host, 'www.google.com');
      expect(launchedUris, hasLength(1));

      // Also falls back when native launch throws unexpectedly.
      final throwNativeLauncher = GmapsLauncher(
        canLaunch: (_) async => true,
        launch: (Uri uri, {LaunchMode mode = LaunchMode.platformDefault}) async {
          if (uri.scheme == 'google.navigation') {
            throw StateError('ActivityNotFoundException');
          }
          return true;
        },
      );
      final fallbackRes = await throwNativeLauncher.launchNavigation(
        lat: 12.2388,
        lng: 109.1967,
      );
      expect(fallbackRes.launched, isTrue);
      expect(fallbackRes.mode, GmapsLaunchMode.webFallback);

      // Falls back to platformDefault when externalApplication returns false for web URL.
      final platformDefaultLauncher = GmapsLauncher(
        canLaunch: (Uri uri) async => uri.scheme == 'https',
        launch: (Uri uri, {LaunchMode mode = LaunchMode.platformDefault}) async =>
            mode == LaunchMode.platformDefault,
      );
      final platformRes = await platformDefaultLauncher.launchNavigation(
        lat: 12.2388,
        lng: 109.1967,
      );
      expect(platformRes.launched, isTrue);
      expect(platformRes.mode, GmapsLaunchMode.webFallback);
    });

    test('returns failed safely when both native and web launch fail', () async {
      final launcher = GmapsLauncher(
        canLaunch: (_) async => false,
        launch: (_, {LaunchMode mode = LaunchMode.platformDefault}) async => false,
      );

      final result = await launcher.launchNavigation(
        lat: 12.2388,
        lng: 109.1967,
      );

      expect(result.launched, isFalse);
      expect(result.mode, GmapsLaunchMode.failed);
      expect(result.errorMessage, isNotEmpty);
    });

    test('rejects invalid coordinates and unlocated orders without calling launcher', () async {
      var launchCalled = false;
      final launcher = GmapsLauncher(
        canLaunch: (_) async {
          launchCalled = true;
          return true;
        },
        launch: (_, {LaunchMode mode = LaunchMode.platformDefault}) async {
          launchCalled = true;
          return true;
        },
      );

      final badCoord = await launcher.launchNavigation(lat: 91.0, lng: 109.0);
      expect(badCoord.launched, isFalse);
      expect(badCoord.mode, GmapsLaunchMode.invalidCoordinates);

      final unlocatedOrder = Order.createNew(
        id: 'no-loc',
        createdBy: 'uid-tin',
        createdByName: 'Tín',
        flowerType: FlowerType.wreath,
        addressText: '23 Trần Phú',
        deliveryTimeMode: DeliveryTimeMode.now,
        scheduledAt: DateTime.utc(2026, 5, 10, 2, 0),
        paymentStatus: PaymentStatus.paidTransfer,
      );
      final orderRes = await launcher.launchToOrder(unlocatedOrder);
      expect(orderRes.launched, isFalse);
      expect(orderRes.mode, GmapsLaunchMode.invalidCoordinates);
      expect(launchCalled, isFalse);
    });

    test('gmapsLauncherProvider resolves cleanly in ProviderContainer', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(gmapsLauncherProvider), isA<GmapsLauncher>());
    });
  });
}
