import 'dart:io';

import 'package:flower_ship_app/core/firebase/notification_channels.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _stripXmlComments(String xml) =>
    xml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AndroidManifest.xml compliance', () {
    final mainManifestFile = File('android/app/src/main/AndroidManifest.xml');
    final allManifestFiles = <File>[
      mainManifestFile,
      File('android/app/src/debug/AndroidManifest.xml'),
      File('android/app/src/profile/AndroidManifest.xml'),
    ];

    test('declares required foreground permissions, VIBRATE, HTTPS-only, and no backup', () {
      expect(mainManifestFile.existsSync(), isTrue);
      final xml = _stripXmlComments(mainManifestFile.readAsStringSync());

      expect(xml, contains('android.permission.INTERNET'));
      expect(xml, contains('android.permission.ACCESS_NETWORK_STATE'));
      expect(xml, contains('android.permission.ACCESS_FINE_LOCATION'));
      expect(xml, contains('android.permission.ACCESS_COARSE_LOCATION'));
      expect(xml, contains('android.permission.POST_NOTIFICATIONS'));
      expect(xml, contains('android.permission.VIBRATE'));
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

    test(
      'keeps FCM notification channel IDs in sync across AndroidManifest, Kotlin, Dart, and Cloud Functions',
      () {
        final manifestXml = _stripXmlComments(
          mainManifestFile.readAsStringSync(),
        );
        expect(
          manifestXml,
          contains('com.google.firebase.messaging.default_notification_channel_id'),
        );
        expect(manifestXml, contains('android:value="$kNewOrderChannelId"'));

        final kotlinChannelsFile = File(
          'android/app/src/main/kotlin/com/flowershop/flower_ship_app/NotificationChannels.kt',
        );
        expect(kotlinChannelsFile.existsSync(), isTrue);
        final kotlinChannelsSrc = kotlinChannelsFile.readAsStringSync();
        expect(kotlinChannelsSrc, contains('"$kNewOrderChannelId"'));
        expect(kotlinChannelsSrc, contains('"$kUrgentAlertChannelId"'));
        expect(kotlinChannelsSrc, contains('NotificationManager.IMPORTANCE_HIGH'));
        expect(kotlinChannelsSrc, contains('AudioAttributes.USAGE_ALARM'));
        expect(kotlinChannelsSrc, contains('RingtoneManager.TYPE_ALARM'));
        expect(kotlinChannelsSrc, contains('setBypassDnd(true)'));

        final mainActivityFile = File(
          'android/app/src/main/kotlin/com/flowershop/flower_ship_app/MainActivity.kt',
        );
        expect(mainActivityFile.existsSync(), isTrue);
        expect(
          mainActivityFile.readAsStringSync(),
          contains('NotificationChannels.ensureChannelsCreated(this)'),
        );

        final functionsConstantsFile = File('../functions/src/constants.ts');
        if (functionsConstantsFile.existsSync()) {
          final tsSrc = functionsConstantsFile.readAsStringSync();
          expect(tsSrc, contains("NEW_ORDER_CHANNEL_ID = '$kNewOrderChannelId'"));
          expect(
            tsSrc,
            contains("URGENT_ALERT_CHANNEL_ID = '$kUrgentAlertChannelId'"),
          );
        }
      },
    );
  });

  group('AndroidNotificationChannelService', () {
    test('routes urgent edit/cancel FCM payloads to urgent_order_alerts channel', () {
      expect(
        isUrgentOrderFcmData(<String, dynamic>{
          'type': OrderNotificationTypes.orderCancelledWhileDelivering,
        }),
        isTrue,
      );
      expect(
        resolveOrderNotificationChannelId(<String, dynamic>{
          'type': OrderNotificationTypes.orderUpdatedWhileDelivering,
        }),
        kUrgentAlertChannelId,
      );
      expect(
        resolveOrderNotificationChannelId(<String, dynamic>{
          'type': OrderNotificationTypes.newOrder,
        }),
        kNewOrderChannelId,
      );
    });

    test('invokes MethodChannel on Android and degrades safely elsewhere', () async {
      const channel = MethodChannel(kNotificationMethodChannelName);
      var invokedCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'ensureChannelsCreated') {
              invokedCount += 1;
              return true;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final androidService = AndroidNotificationChannelService(
        channel: channel,
        platformOverride: TargetPlatform.android,
      );
      expect(await androidService.ensureChannelsCreated(), isTrue);
      expect(invokedCount, 1);

      final iosService = AndroidNotificationChannelService(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
      );
      expect(await iosService.ensureChannelsCreated(), isFalse);
      expect(invokedCount, 1);
    });
  });
}
