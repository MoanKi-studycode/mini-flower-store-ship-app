import 'dart:async';

import 'package:flower_ship_app/core/firebase/firebase_bootstrap.dart';
import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flower_ship_app/core/router/app_router.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/auth/auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

void main() {
  late MockAuthRepository mockRepo;

  setUp(() {
    mockRepo = MockAuthRepository();
  });

  Widget buildSubject() {
    return ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(mockRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const LoginScreen(),
      ),
    );
  }

  group('LoginScreen', () {
    testWidgets('validates invalid phone and empty password before submit', (
      tester,
    ) async {
      await tester.pumpWidget(buildSubject());

      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Vui lòng nhập đúng số điện thoại Việt Nam'),
        findsOneWidget,
      );
      expect(find.text('Vui lòng nhập mật khẩu.'), findsOneWidget);

      verifyNever(
        () => mockRepo.signInWithPhoneAndPassword(
          rawPhone: any(named: 'rawPhone'),
          password: any(named: 'password'),
        ),
      );
    });

    testWidgets(
      'submits phone + password, shows loading state, and displays inactive error',
      (tester) async {
        final completer = Completer<FamilyMember>();
        when(
          () => mockRepo.signInWithPhoneAndPassword(
            rawPhone: any(named: 'rawPhone'),
            password: any(named: 'password'),
          ),
        ).thenAnswer((_) => completer.future);

        await tester.pumpWidget(buildSubject());

        await tester.enterText(
          find.byKey(const Key('login_phone_field')),
          '+84 905 111 222',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_field')),
          'hoa2026',
        );

        await tester.tap(find.byKey(const Key('login_submit_button')));
        await tester.pump();

        expect(find.text('Đang đăng nhập...'), findsOneWidget);

        completer.completeError(
          const AuthFailure(
            AuthFailureCode.accountInactive,
            'Tài khoản này đã bị tạm khóa. Vui lòng liên hệ quản lý tiệm hoa.',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
        expect(find.textContaining('tạm khóa'), findsOneWidget);

        // Editing the phone clears the error banner.
        await tester.enterText(
          find.byKey(const Key('login_phone_field')),
          '0905111223',
        );
        await tester.pump();
        expect(find.byKey(const Key('login_error_banner')), findsNothing);
      },
    );

    testWidgets('toggles password visibility with accessible >= 48dp button', (
      tester,
    ) async {
      await tester.pumpWidget(buildSubject());

      final toggleFinder = find.byKey(
        const Key('login_toggle_password_visibility'),
      );
      final toggleSize = tester.getSize(toggleFinder);
      expect(toggleSize.width, greaterThanOrEqualTo(kMinTouchTargetSize));
      expect(toggleSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));

      expect(find.byIcon(Icons.visibility_rounded), findsOneWidget);
      await tester.tap(toggleFinder);
      await tester.pump();
      expect(find.byIcon(Icons.visibility_off_rounded), findsOneWidget);
    });

    testWidgets(
      'enforces elder-friendly >= 48dp submit button, >= 16sp text, and blocks double-tap submit',
      (tester) async {
        final completer = Completer<FamilyMember>();
        when(
          () => mockRepo.signInWithPhoneAndPassword(
            rawPhone: any(named: 'rawPhone'),
            password: any(named: 'password'),
          ),
        ).thenAnswer((_) => completer.future);

        await tester.pumpWidget(buildSubject());

        final submitFinder = find.byKey(const Key('login_submit_button'));
        final submitSize = tester.getSize(submitFinder);
        expect(submitSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));

        final subtitleTheme = Theme.of(
          tester.element(submitFinder),
        ).textTheme.bodyLarge;
        expect(
          subtitleTheme?.fontSize ?? 0,
          greaterThanOrEqualTo(kMinBodyFontSize),
        );

        await tester.enterText(
          find.byKey(const Key('login_phone_field')),
          '0905111222',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_field')),
          'hoa2026',
        );

        // Double-tap submit rapidly while first request is still in-flight.
        await tester.tap(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await tester.pump();

        verify(
          () => mockRepo.signInWithPhoneAndPassword(
            rawPhone: '0905111222',
            password: 'hoa2026',
          ),
        ).called(1);

        completer.complete(
          FamilyMember(
            uid: 'uid-bo',
            displayName: 'Bố',
            phone: '0905111222',
            isActive: true,
            createdAt: DateTime.utc(2026, 12, 1),
          ),
        );
        await tester.pumpAndSettle();
      },
    );

    test(
      'authStatusProvider stays unauthenticated while LoginController verifies isActive',
      () async {
        final completer = Completer<FamilyMember>();
        when(
          () => mockRepo.signInWithPhoneAndPassword(
            rawPhone: any(named: 'rawPhone'),
            password: any(named: 'password'),
          ),
        ).thenAnswer((_) => completer.future);

        final container = ProviderContainer(
          overrides: [
            firebaseBootstrapResultProvider.overrideWithValue(
              const FirebaseBootstrapResult(
                initialized: true,
                offlinePersistenceEnabled: true,
              ),
            ),
            authStateChangesProvider.overrideWithValue(
              const AsyncData<AuthStatus>(AuthStatus.authenticated),
            ),
            authRepositoryProvider.overrideWithValue(mockRepo),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(authStatusProvider), AuthStatus.authenticated);

        final signInFuture = container
            .read(loginControllerProvider.notifier)
            .signIn(rawPhone: '0905111222', password: 'secret');

        // While verifying isActive, router must NOT flash Main shell.
        expect(container.read(authStatusProvider), AuthStatus.unauthenticated);

        completer.complete(
          FamilyMember(
            uid: 'uid-bo',
            displayName: 'Bố',
            phone: '0905111222',
            isActive: true,
            createdAt: DateTime.utc(2026, 12, 1),
          ),
        );
        await signInFuture;

        expect(container.read(authStatusProvider), AuthStatus.authenticated);
      },
    );
  });
}
