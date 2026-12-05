import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _stripXmlComments(String xml) =>
    xml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');

void main() {
  group('AndroidManifest.xml compliance', () {
    final mainManifestFile = File('android/app/src/main/AndroidManifest.xml');
    final allManifestFiles = <File>[
      mainManifestFile,
      File('android/app/src/debug/AndroidManifest.xml'),
      File('android/app/src/profile/AndroidManifest.xml'),
    ];

    test('declares required foreground permissions, HTTPS-only, and no backup', () {
      expect(mainManifestFile.existsSync(), isTrue);
      final xml = _stripXmlComments(mainManifestFile.readAsStringSync());

      expect(xml, contains('android.permission.INTERNET'));
      expect(xml, contains('android.permission.ACCESS_NETWORK_STATE'));
      expect(xml, contains('android.permission.ACCESS_FINE_LOCATION'));
      expect(xml, contains('android.permission.ACCESS_COARSE_LOCATION'));
      expect(xml, contains('android.permission.POST_NOTIFICATIONS'));
      expect(xml, contains('android.permission.CAMERA'));
      expect(xml, contains('android.hardware.location.gps'));
      expect(xml, contains('android:usesCleartextTraffic="false"'));
      expect(xml, contains('android:allowBackup="false"'));
    });

    test('never declares ACCESS_BACKGROUND_LOCATION in main, debug, or profile manifests', () {
      for (final file in allManifestFiles) {
        expect(file.existsSync(), isTrue, reason: '${file.path} should exist');
        final xml = _stripXmlComments(file.readAsStringSync());
        expect(
          xml,
          isNot(contains('ACCESS_BACKGROUND_LOCATION')),
          reason: '${file.path} must never declare ACCESS_BACKGROUND_LOCATION',
        );
      }
    });

    test('declares ACTION_SEND text/plain intent-filter for Zalo share and singleTop', () {
      final xml = _stripXmlComments(mainManifestFile.readAsStringSync());

      expect(xml, contains('android:launchMode="singleTop"'));
      expect(xml, contains('android.intent.action.SEND'));
      expect(xml, contains('android.intent.category.DEFAULT'));
      expect(xml, contains('android:mimeType="text/plain"'));
    });

    test('declares Android 11+ queries for Google Maps navigation and phone dialer', () {
      final xml = _stripXmlComments(mainManifestFile.readAsStringSync());

      expect(xml, contains('android:scheme="google.navigation"'));
      expect(xml, contains('android:scheme="geo"'));
      expect(xml, contains('android:scheme="https"'));
      expect(xml, contains('android:scheme="tel"'));
    });
  });
}
