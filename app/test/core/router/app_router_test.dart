import 'package:flower_ship_app/core/router/router.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('resolveAppRedirect', () {
    test('redirects unauthenticated users to /login while preserving deep links', () {
      expect(
        resolveAppRedirect(
          authStatus: AuthStatus.unauthenticated,
          uri: Uri.parse(AppRoutes.root),
        ),
        AppRoutes.login,
      );
      expect(
        resolveAppRedirect(
          authStatus: AuthStatus.unauthenticated,
          uri: Uri.parse(AppRoutes.orderList),
        ),
        AppRoutes.login,
      );

      final sharedUri = Uri.parse(
        AppRoutes.createOrderWithSharedText('0905123456'),
      );
      final loginRedirect = resolveAppRedirect(
        authStatus: AuthStatus.unauthenticated,
        uri: sharedUri,
      );
      expect(loginRedirect, isNotNull);
      final parsedLogin = Uri.parse(loginRedirect!);
      expect(parsedLogin.path, AppRoutes.login);
      expect(parsedLogin.queryParameters['from'], sharedUri.toString());

      expect(
        resolveAppRedirect(
          authStatus: AuthStatus.unauthenticated,
          uri: Uri.parse(AppRoutes.login),
        ),
        isNull,
      );
    });

    test('restores sanitized post-login target and blocks open redirects', () {
      expect(
        sanitizePostLoginRedirect(
          '/orders/create?sharedText=https://maps.app.goo.gl/abc',
        ),
        '/orders/create?sharedText=https://maps.app.goo.gl/abc',
      );
      expect(
        resolveAppRedirect(
          authStatus: AuthStatus.authenticated,
          uri: Uri(
            path: AppRoutes.login,
            queryParameters: const <String, String>{
              'from': '/delivery-map',
            },
          ),
        ),
        AppRoutes.deliveryMap,
      );

      for (final malicious in <String>[
        'https://evil.example/phish',
        '//evil.example/phish',
        '/login',
        '/',
        '   ',
      ]) {
        expect(sanitizePostLoginRedirect(malicious), isNull);
        expect(
          resolveAppRedirect(
            authStatus: AuthStatus.authenticated,
            uri: Uri(
              path: AppRoutes.login,
              queryParameters: <String, String>{'from': malicious},
            ),
          ),
          AppRoutes.orderList,
        );
      }

      expect(
        resolveAppRedirect(
          authStatus: AuthStatus.authenticated,
          uri: Uri.parse(AppRoutes.root),
        ),
        AppRoutes.orderList,
      );

      for (final path in <String>[
        AppRoutes.orderList,
        AppRoutes.createOrder,
        AppRoutes.deliveryMap,
        AppRoutes.savedPlaces,
        AppRoutes.editOrderPath('ord-42'),
      ]) {
        expect(
          resolveAppRedirect(
            authStatus: AuthStatus.authenticated,
            uri: Uri.parse(path),
          ),
          isNull,
        );
      }
    });
  });

  group('AppRouter widget navigation', () {
    testWidgets('shows LoginScreen when unauthenticated', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStatusProvider.overrideWithValue(AuthStatus.unauthenticated),
          ],
          child: const FlowerShipApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đăng nhập'), findsOneWidget);
      expect(find.text('Giao Hoa Gia Đình'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });

    testWidgets(
      'navigates across all 4 Main shell tabs when authenticated',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authStatusProvider.overrideWithValue(AuthStatus.authenticated),
            ],
            child: const FlowerShipApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Tab 0: OrderList
        expect(find.text('Đơn chờ giao'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);

        // Tab 1: CreateOrder
        await tester.tap(find.text('Tạo đơn'));
        await tester.pumpAndSettle();
        expect(find.text('Tạo đơn hoa'), findsOneWidget);

        // Tab 2: DeliveryMap
        await tester.tap(find.text('Đang giao'));
        await tester.pumpAndSettle();
        expect(find.text('Bản đồ giao hàng'), findsOneWidget);

        // Tab 3: SavedPlaces
        await tester.tap(find.text('Địa điểm'));
        await tester.pumpAndSettle();
        expect(find.text('Kho địa điểm quen'), findsOneWidget);

        // Back to Tab 0: OrderList
        await tester.tap(find.text('Đơn chờ'));
        await tester.pumpAndSettle();
        expect(find.text('Đơn chờ giao'), findsOneWidget);
      },
    );

    testWidgets(
      'reacts to live auth state changes and supports edit/sharedText/error routes',
      (tester) async {
        final authNotifier = ValueNotifier<AuthStatus>(
          AuthStatus.unauthenticated,
        );
        final router = createAppRouter(authNotifier: authNotifier);
        addTearDown(() {
          router.dispose();
          authNotifier.dispose();
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Đăng nhập'), findsOneWidget);

        // Sign in -> automatically lands on OrderList
        authNotifier.value = AuthStatus.authenticated;
        await tester.pumpAndSettle();
        expect(find.text('Đơn chờ giao'), findsOneWidget);

        // Navigate to editOrder
        router.go(AppRoutes.editOrderPath('ord-99'));
        await tester.pumpAndSettle();
        expect(find.text('Sửa đơn hoa'), findsOneWidget);
        expect(find.textContaining('#ord-99'), findsOneWidget);

        // Navigate to createOrder with Zalo sharedText
        router.go(
          AppRoutes.createOrderWithSharedText('0905123456 23 Trần Phú'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Tạo đơn hoa'), findsOneWidget);
        expect(
          find.text('Tin nhắn Zalo: 0905123456 23 Trần Phú'),
          findsOneWidget,
        );

        // Unknown route shows elder-friendly error screen with recovery button
        router.go('/unknown-screen');
        await tester.pumpAndSettle();
        expect(find.text('Không tìm thấy màn hình'), findsOneWidget);
        await tester.tap(find.text('Về danh sách đơn'));
        await tester.pumpAndSettle();
        expect(find.text('Đơn chờ giao'), findsOneWidget);

        // Sign out -> returns cleanly to LoginScreen
        authNotifier.value = AuthStatus.unauthenticated;
        await tester.pumpAndSettle();
        expect(find.text('Đăng nhập'), findsOneWidget);
      },
    );

    testWidgets(
      'preserves Zalo sharedText deep link across login and guards blank editOrder id',
      (tester) async {
        final authNotifier = ValueNotifier<AuthStatus>(
          AuthStatus.unauthenticated,
        );
        final router = createAppRouter(
          authNotifier: authNotifier,
          initialLocation: AppRoutes.createOrderWithSharedText('0905999888'),
        );
        addTearDown(() {
          router.dispose();
          authNotifier.dispose();
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Đăng nhập'), findsOneWidget);

        // After signing in, user lands directly on CreateOrder with sharedText intact.
        authNotifier.value = AuthStatus.authenticated;
        await tester.pumpAndSettle();
        expect(find.text('Tạo đơn hoa'), findsOneWidget);
        expect(find.text('Tin nhắn Zalo: 0905999888'), findsOneWidget);

        // Blank editOrder id redirects safely back to OrderList.
        router.go('/orders/edit/%20%20');
        await tester.pumpAndSettle();
        expect(find.text('Đơn chờ giao'), findsOneWidget);
      },
    );

    testWidgets(
      'Android back on non-home tab returns to OrderList and clamps extreme text scale',
      (tester) async {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(2.5),
            ),
            child: ProviderScope(
              overrides: [
                authStatusProvider.overrideWithValue(AuthStatus.authenticated),
              ],
              child: const FlowerShipApp(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final navBarElement = tester.element(find.byType(NavigationBar));
        final scaled = MediaQuery.textScalerOf(navBarElement).scale(16);
        expect(scaled, closeTo(16 * kMaxAppTextScale, 0.01));

        // Move to DeliveryMap (tab 2) then trigger PopScope back navigation.
        await tester.tap(find.text('Đang giao'));
        await tester.pumpAndSettle();
        expect(find.text('Bản đồ giao hàng'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Đơn chờ giao'), findsOneWidget);
      },
    );
  });
}
