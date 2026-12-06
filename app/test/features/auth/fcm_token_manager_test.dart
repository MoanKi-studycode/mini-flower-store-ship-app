import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/features/auth/data/fcm_token_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockFirebaseMessaging extends Mock implements FirebaseMessaging {}

class MockNotificationSettings extends Mock implements NotificationSettings {}

void main() {
  late MockFirebaseMessaging mockMessaging;
  late StreamController<String> tokenRefreshController;

  setUp(() {
    mockMessaging = MockFirebaseMessaging();
    tokenRefreshController = StreamController<String>.broadcast();

    when(
      () => mockMessaging.requestPermission(
        alert: any(named: 'alert'),
        badge: any(named: 'badge'),
        sound: any(named: 'sound'),
      ),
    ).thenAnswer((_) async => MockNotificationSettings());
    // ignore: deprecated_member_use
    when(() => mockMessaging.getToken()).thenAnswer((_) async => 'fcm-token-1');
    when(
      () => mockMessaging.subscribeToTopic(any()),
    ).thenAnswer((_) async {});
    when(
      () => mockMessaging.unsubscribeFromTopic(any()),
    ).thenAnswer((_) async {});
    when(
      // ignore: deprecated_member_use
      () => mockMessaging.onTokenRefresh,
    ).thenAnswer((_) => tokenRefreshController.stream);
  });

  tearDown(() async {
    await tokenRefreshController.close();
  });

  group('FcmTokenManager', () {
    test(
      'saves initial token, subscribes to family_shippers, and syncs onTokenRefresh',
      () async {
        final savedCalls = <(String, String?, DateTime)>[];
        final fixedNow = DateTime.utc(2026, 12, 6, 10, 0);

        final manager = FcmTokenManager(
          messaging: mockMessaging,
          clock: () => fixedNow,
          saveToken: ({
            required String uid,
            required String? fcmToken,
            required DateTime updatedAt,
          }) async {
            savedCalls.add((uid, fcmToken, updatedAt));
          },
        );
        addTearDown(manager.dispose);

        final token = await manager.registerForMember('uid-bo');

        expect(token, 'fcm-token-1');
        expect(manager.isListening, isTrue);
        expect(manager.activeUid, 'uid-bo');
        expect(savedCalls, <(String, String?, DateTime)>[
          ('uid-bo', 'fcm-token-1', fixedNow),
        ]);
        verify(
          () => mockMessaging.subscribeToTopic(
            FcmConstants.familyShippersTopic,
          ),
        ).called(1);

        // Simulate FCM rotating the device token.
        tokenRefreshController.add('fcm-token-rotated');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(savedCalls, hasLength(2));
        expect(savedCalls.last.$1, 'uid-bo');
        expect(savedCalls.last.$2, 'fcm-token-rotated');
      },
    );

    test(
      'clearOnSignOut unsubscribes from topic, clears token, and stops refresh listener',
      () async {
        final savedCalls = <(String, String?)>[];
        final manager = FcmTokenManager(
          messaging: mockMessaging,
          saveToken: ({
            required String uid,
            required String? fcmToken,
            required DateTime updatedAt,
          }) async {
            savedCalls.add((uid, fcmToken));
          },
        );
        addTearDown(manager.dispose);

        await manager.registerForMember('uid-bo');
        await manager.clearOnSignOut('uid-bo');

        expect(manager.isListening, isFalse);
        expect(manager.activeUid, isNull);
        verify(
          () => mockMessaging.unsubscribeFromTopic(
            FcmConstants.familyShippersTopic,
          ),
        ).called(1);
        expect(savedCalls.last, ('uid-bo', null));

        // Events after sign-out must not persist stale tokens.
        tokenRefreshController.add('fcm-after-logout');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(savedCalls, hasLength(2));
      },
    );

    test('handles FCM errors gracefully without throwing during register', () async {
      // ignore: deprecated_member_use
      when(() => mockMessaging.getToken()).thenThrow(StateError('Play Services missing'));
      when(
        () => mockMessaging.subscribeToTopic(any()),
      ).thenThrow(StateError('Offline'));

      final manager = FcmTokenManager(
        messaging: mockMessaging,
        saveToken: ({
          required String uid,
          required String? fcmToken,
          required DateTime updatedAt,
        }) async {},
      );
      addTearDown(manager.dispose);

      final token = await manager.registerForMember('uid-bo');
      expect(token, isNull);
      expect(manager.isListening, isTrue);
    });

    test(
      'skips redundant Firestore writes when refreshed token is unchanged',
      () async {
        final savedCalls = <(String, String?)>[];
        final manager = FcmTokenManager(
          messaging: mockMessaging,
          saveToken: ({
            required String uid,
            required String? fcmToken,
            required DateTime updatedAt,
          }) async {
            savedCalls.add((uid, fcmToken));
          },
        );
        addTearDown(manager.dispose);

        await manager.registerForMember('uid-bo');
        tokenRefreshController.add('fcm-token-1');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(savedCalls, hasLength(1));
      },
    );

    test(
      'aborts stale registerForMember if sign-out occurs while getToken is in flight',
      () async {
        final tokenCompleter = Completer<String?>();
        // ignore: deprecated_member_use
        when(() => mockMessaging.getToken()).thenAnswer(
          (_) => tokenCompleter.future,
        );

        final savedCalls = <(String, String?)>[];
        final manager = FcmTokenManager(
          messaging: mockMessaging,
          saveToken: ({
            required String uid,
            required String? fcmToken,
            required DateTime updatedAt,
          }) async {
            savedCalls.add((uid, fcmToken));
          },
        );
        addTearDown(manager.dispose);

        final registerFuture = manager.registerForMember('uid-bo');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        await manager.clearOnSignOut('uid-bo');
        tokenCompleter.complete('late-stale-token');
        final result = await registerFuture;

        expect(result, isNull);
        expect(manager.isListening, isFalse);
        verifyNever(() => mockMessaging.subscribeToTopic(any()));
        expect(savedCalls, <(String, String?)>[('uid-bo', null)]);
      },
    );
  });
}
