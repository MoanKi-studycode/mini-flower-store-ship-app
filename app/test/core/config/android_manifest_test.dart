import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AndroidManifest.xml compliance', () {
    final mainManifestFile = File('android/app/src/main/AndroidManifest.xml');

    test('declares required foreground permissions and forbids background location', () {
      expect(mainManifestFile.existsSync(), isTrue);
      final xml = mainManifestFile.readAsStringSync();

      expect(xml, contains('android.permission.INTERNET'));
      expect(xml, contains('android.permission.ACCESS_NETWORK_STATE'));
      expect(xml, contains('android.permission.ACCESS_FINE_LOCATION'));
      expect(xml, contains('android.permission.ACCESS_COARSE_LOCATION'));
      expect(xml, contains('android.permission.POST_NOTIFICATIONS'));
      expect(xml, contains('android.permission.CAMERA'));

      // Strictly forbidden by AGENTS.md and PRD.md.
      expect(
        xml,
        isNot(contains('<uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION"')),
      );
    });

    test('declares ACTION_SEND text/plain intent-filter for Zalo share and singleTop', () {
      final xml = mainManifestFile.readAsStringSync();

      expect(xml, contains('android:launchMode="singleTop"'));
      expect(xml, contains('android.intent.action.SEND'));
      expect(xml, contains('android.intent.category.DEFAULT'));
      expect(xml, contains('android:mimeType="text/plain"'));
    });

    test('declares Android 11+ queries for Google Maps navigation and phone dialer', () {
      final xml = mainManifestFile.readAsStringSync();

      expect(xml, contains('android:scheme="google.navigation"'));
      expect(xml, contains('android:scheme="geo"'));
      expect(xml, contains('android:scheme="https"'));
      expect(xml, contains('android:scheme="tel"'));
    });
  });
}
