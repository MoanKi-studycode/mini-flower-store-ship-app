import 'package:firebase_auth/firebase_auth.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flower_ship_app/features/auth/data/auth_failure.dart';
import 'package:flower_ship_app/features/auth/data/auth_repository.dart';
import 'package:flower_ship_app/features/auth/data/fcm_token_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockFirebaseAuth extends Mock implements FirebaseAuth {}

class MockUserCredential extends Mock implements UserCredential {}

class MockUser extends Mock implements User {}

class MockFcmTokenManager extends Mock implements FcmTokenManager {}

void main() {
  late MockFirebaseAuth mockAuth;
  late MockUserCredential mockCredential;
  late MockUser mockUser;
  late MockFcmTokenManager mockFcmManager;

  final activeMember = FamilyMember(
    uid: 'uid-bo',
    displayName: 'Bố',
    phone: '0905111222',
    isActive: true,
    createdAt: DateTime.utc(2026, 12, 1),
  );

  final inactiveMember = activeMember.copyWith(isActive: false);

  setUp(() {
    mockAuth = MockFirebaseAuth();
    mockCredential = MockUserCredential();
    mockUser = MockUser();
    mockFcmManager = MockFcmTokenManager();

    when(() => mockUser.uid).thenReturn('uid-bo');
    when(() => mockCredential.user).thenReturn(mockUser);
    when(
      () => mockAuth.signInWithEmailAndPassword(
        email: any(named: 'email'),
        password: any(named: 'password'),
      ),
    ).thenAnswer((_) async => mockCredential);
    when(() => mockAuth.signOut()).thenAnswer((_) async {});
    when(() => mockAuth.currentUser).thenReturn(mockUser);
    when(
      () => mockFcmManager.registerForMember(any()),
    ).thenAnswer((_) async => 'fcm-live-token');
    when(
      () => mockFcmManager.clearOnSignOut(any()),
    ).thenAnswer((_) async {});
  });

  group('AuthRepository', () {
    test(
      'maps phone to @shop.local, verifies isActive, and registers FCM token',
      () async {
        final repo = AuthRepository(
          firebaseAuth: mockAuth,
          fcmTokenManager: mockFcmManager,
          fetchFamilyMember: (uid) async => activeMember,
        );

        final member = await repo.signInWithPhoneAndPassword(
          rawPhone: '+84 905.111-222',
          password: 'secret-password',
        );

        expect(member.uid, 'uid-bo');
        expect(member.displayName, 'Bố');
        expect(member.fcmToken, 'fcm-live-token');

        verify(
          () => mockAuth.signInWithEmailAndPassword(
            email: '0905111222@shop.local',
            password: 'secret-password',
          ),
        ).called(1);
        verify(() => mockFcmManager.registerForMember('uid-bo')).called(1);
      },
    );

    test(
      'signs out immediately and throws accountInactive when isActive is false',
      () async {
        final repo = AuthRepository(
          firebaseAuth: mockAuth,
          fcmTokenManager: mockFcmManager,
          fetchFamilyMember: (uid) async => inactiveMember,
        );

        await expectLater(
          () => repo.signInWithPhoneAndPassword(
            rawPhone: '0905111222',
            password: 'secret-password',
          ),
          throwsA(
            isA<AuthFailure>().having(
              (e) => e.code,
              'code',
              AuthFailureCode.accountInactive,
            ),
          ),
        );

        verify(() => mockAuth.signOut()).called(1);
        verifyNever(() => mockFcmManager.registerForMember(any()));
      },
    );

    test(
      'signs out immediately and throws memberProfileNotFound when doc is missing',
      () async {
        final repo = AuthRepository(
          firebaseAuth: mockAuth,
          fcmTokenManager: mockFcmManager,
          fetchFamilyMember: (uid) async => null,
        );

        await expectLater(
          () => repo.signInWithPhoneAndPassword(
            rawPhone: '0905111222',
            password: 'secret-password',
          ),
          throwsA(
            isA<AuthFailure>().having(
              (e) => e.code,
              'code',
              AuthFailureCode.memberProfileNotFound,
            ),
          ),
        );

        verify(() => mockAuth.signOut()).called(1);
        verifyNever(() => mockFcmManager.registerForMember(any()));
      },
    );

    test('rejects invalid phone and empty password before calling FirebaseAuth', () async {
      final repo = AuthRepository(
        firebaseAuth: mockAuth,
        fcmTokenManager: mockFcmManager,
        fetchFamilyMember: (uid) async => activeMember,
      );

      await expectLater(
        () => repo.signInWithPhoneAndPassword(
          rawPhone: '12345',
          password: 'secret',
        ),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.code,
            'code',
            AuthFailureCode.invalidPhone,
          ),
        ),
      );

      await expectLater(
        () => repo.signInWithPhoneAndPassword(
          rawPhone: '0905111222',
          password: '',
        ),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.code,
            'code',
            AuthFailureCode.emptyPassword,
          ),
        ),
      );

      verifyNever(
        () => mockAuth.signInWithEmailAndPassword(
          email: any(named: 'email'),
          password: any(named: 'password'),
        ),
      );
    });

    test('maps FirebaseAuthException codes to Vietnamese AuthFailure', () async {
      when(
        () => mockAuth.signInWithEmailAndPassword(
          email: any(named: 'email'),
          password: any(named: 'password'),
        ),
      ).thenThrow(FirebaseAuthException(code: 'invalid-credential'));

      final repo = AuthRepository(
        firebaseAuth: mockAuth,
        fcmTokenManager: mockFcmManager,
        fetchFamilyMember: (uid) async => activeMember,
      );

      await expectLater(
        () => repo.signInWithPhoneAndPassword(
          rawPhone: '0905111222',
          password: 'wrong',
        ),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.code,
            'code',
            AuthFailureCode.invalidCredentials,
          ),
        ),
      );

      expect(
        AuthFailure.fromFirebaseAuthException(
          FirebaseAuthException(code: 'network-request-failed'),
        ).code,
        AuthFailureCode.networkError,
      );
      expect(
        AuthFailure.fromFirebaseAuthException(
          FirebaseAuthException(code: 'too-many-requests'),
        ).code,
        AuthFailureCode.tooManyRequests,
      );
    });

    test('verifyActiveSessionAndSyncFcm forces signOut if member deactivated', () async {
      final repo = AuthRepository(
        firebaseAuth: mockAuth,
        fcmTokenManager: mockFcmManager,
        fetchFamilyMember: (uid) async => inactiveMember,
      );

      await expectLater(
        () => repo.verifyActiveSessionAndSyncFcm(),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.code,
            'code',
            AuthFailureCode.accountInactive,
          ),
        ),
      );

      verify(() => mockFcmManager.clearOnSignOut('uid-bo')).called(1);
      verify(() => mockAuth.signOut()).called(1);
    });
  });
}
