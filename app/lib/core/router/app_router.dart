import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/router/main_shell_scaffold.dart';
import 'package:flower_ship_app/features/auth/presentation/auth_controller.dart';
import 'package:flower_ship_app/features/auth/presentation/login_screen.dart';
import 'package:flower_ship_app/features/create_order/presentation/create_order_screen.dart';
import 'package:flower_ship_app/features/delivery_map/presentation/delivery_map_screen.dart';
import 'package:flower_ship_app/features/order_list/presentation/order_list_screen.dart';
import 'package:flower_ship_app/features/saved_places/presentation/saved_places_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Canonical route paths and route names for the application.
abstract final class AppRoutes {
  static const String root = '/';
  static const String login = '/login';
  static const String orderList = '/orders';
  static const String createOrder = '/orders/create';
  static const String editOrder = '/orders/edit/:orderId';
  static const String deliveryMap = '/delivery-map';
  static const String savedPlaces = '/saved-places';

  static const String loginName = 'login';
  static const String orderListName = 'orderList';
  static const String createOrderName = 'createOrder';
  static const String editOrderName = 'editOrder';
  static const String deliveryMapName = 'deliveryMap';
  static const String savedPlacesName = 'savedPlaces';

  /// Builds the concrete path for editing [orderId].
  static String editOrderPath(String orderId) =>
      '/orders/edit/${Uri.encodeComponent(orderId)}';

  /// Builds a create-order path pre-filled with Zalo [sharedText].
  static String createOrderWithSharedText(String sharedText) => Uri(
    path: createOrder,
    queryParameters: <String, String>{'sharedText': sharedText},
  ).toString();
}

/// High-level authentication branch state used by [GoRouter] redirect guards.
enum AuthStatus {
  unauthenticated,
  authenticated,
}

/// Streams Firebase Auth state when Firebase has been initialized; safely
/// defaults to [AuthStatus.unauthenticated] in tests or uninitialized runs.
final authStateChangesProvider = StreamProvider<AuthStatus>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  if (!bootstrap.initialized) {
    return Stream<AuthStatus>.value(AuthStatus.unauthenticated);
  }
  final auth = ref.watch(firebaseAuthProvider);
  return auth.authStateChanges().map(
    (user) =>
        user != null ? AuthStatus.authenticated : AuthStatus.unauthenticated,
  );
});

/// Current synchronous [AuthStatus] consumed by [appRouterProvider].
///
/// Holds [AuthStatus.unauthenticated] while [loginControllerProvider] is still
/// verifying `family_members/{uid}.isActive` so inactive accounts never flash
/// into the Main shell before being signed out.
///
/// Easily overridden in widget/unit tests without mocking Firebase.
final authStatusProvider = Provider<AuthStatus>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  if (!bootstrap.initialized) {
    return AuthStatus.unauthenticated;
  }
  final isVerifyingLogin = ref.watch(
    loginControllerProvider.select((state) => state.isSubmitting),
  );
  if (isVerifyingLogin) {
    return AuthStatus.unauthenticated;
  }
  final asyncStatus = ref.watch(authStateChangesProvider);
  return asyncStatus.maybeWhen(
    data: (status) => status,
    orElse: () {
      final auth = ref.watch(firebaseAuthProvider);
      return auth.currentUser != null
          ? AuthStatus.authenticated
          : AuthStatus.unauthenticated;
    },
  );
});

/// Validates and sanitizes an optional post-login `from` redirect target.
///
/// Only allows internal single-slash app paths (rejects external URLs,
/// protocol-relative `//...`, `/login`, or bare `/`) to prevent open redirects
/// and redirect loops.
String? sanitizePostLoginRedirect(String? rawTarget) {
  if (rawTarget == null) {
    return null;
  }
  final trimmed = rawTarget.trim();
  if (trimmed.isEmpty ||
      !trimmed.startsWith('/') ||
      trimmed.startsWith('//')) {
    return null;
  }

  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || parsed.hasScheme || parsed.hasAuthority) {
    return null;
  }
  // Reject scheme injection in the path segment itself while allowing
  // legitimate URLs inside query parameters (e.g. `?sharedText=https://...`).
  if (parsed.path.contains('://') ||
      parsed.path == AppRoutes.login ||
      parsed.path == AppRoutes.root ||
      parsed.path.isEmpty) {
    return null;
  }

  return trimmed;
}

/// Pure redirect resolver separating Auth (`/login`) and Main branches.
///
/// Preserves deep-linked or Zalo-shared destinations across the `/login` wall
/// via a sanitized `from` query parameter.
String? resolveAppRedirect({
  required AuthStatus authStatus,
  required Uri uri,
}) {
  final path = uri.path;
  final isOnLogin = path == AppRoutes.login;

  if (authStatus == AuthStatus.unauthenticated) {
    if (isOnLogin) {
      return null;
    }
    final intended = sanitizePostLoginRedirect(uri.toString());
    if (intended == null || intended == AppRoutes.orderList) {
      return AppRoutes.login;
    }
    return Uri(
      path: AppRoutes.login,
      queryParameters: <String, String>{'from': intended},
    ).toString();
  }

  // Authenticated user: redirect out of Auth branch or bare root into intended
  // target (if valid) or OrderList by default.
  if (isOnLogin) {
    return sanitizePostLoginRedirect(uri.queryParameters['from']) ??
        AppRoutes.orderList;
  }
  if (path == AppRoutes.root || path.isEmpty) {
    return AppRoutes.orderList;
  }

  return null;
}

/// Builds the configured [GoRouter] with Auth (`/login`) and Main
/// (`OrderList`, `CreateOrder`, `DeliveryMap`, `SavedPlaces`) branches.
GoRouter createAppRouter({
  required ValueNotifier<AuthStatus> authNotifier,
  String initialLocation = AppRoutes.orderList,
  GlobalKey<NavigatorState>? rootNavigatorKey,
}) {
  final effectiveRootKey =
      rootNavigatorKey ?? GlobalKey<NavigatorState>(debugLabel: 'rootNav');

  return GoRouter(
    navigatorKey: effectiveRootKey,
    initialLocation: initialLocation,
    refreshListenable: authNotifier,
    redirect: (context, state) => resolveAppRedirect(
      authStatus: authNotifier.value,
      uri: state.uri,
    ),
    routes: <RouteBase>[
      GoRoute(
        path: AppRoutes.root,
        redirect: (context, state) => AppRoutes.orderList,
      ),
      GoRoute(
        path: AppRoutes.login,
        name: AppRoutes.loginName,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.editOrder,
        name: AppRoutes.editOrderName,
        parentNavigatorKey: effectiveRootKey,
        redirect: (context, state) {
          final orderId = (state.pathParameters['orderId'] ?? '').trim();
          if (orderId.isEmpty) {
            return AppRoutes.orderList;
          }
          return null;
        },
        builder: (context, state) {
          final orderId = state.pathParameters['orderId']!.trim();
          return CreateOrderScreen(orderId: orderId);
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainShellScaffold(navigationShell: navigationShell);
        },
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.orderList,
                name: AppRoutes.orderListName,
                builder: (context, state) => const OrderListScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.createOrder,
                name: AppRoutes.createOrderName,
                builder: (context, state) {
                  final sharedText = state.uri.queryParameters['sharedText'] ??
                      (state.extra is String ? state.extra as String : null);
                  return CreateOrderScreen(initialSharedText: sharedText);
                },
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.deliveryMap,
                name: AppRoutes.deliveryMapName,
                builder: (context, state) => const DeliveryMapScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.savedPlaces,
                name: AppRoutes.savedPlacesName,
                builder: (context, state) => const SavedPlacesScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => _RouterErrorScreen(
      attemptedPath: state.uri.toString(),
    ),
  );
}

/// Riverpod provider maintaining a single [GoRouter] instance per scope while
/// listening to [authStatusProvider] transitions via `refreshListenable`.
final appRouterProvider = Provider<GoRouter>((ref) {
  final authNotifier = ValueNotifier<AuthStatus>(ref.read(authStatusProvider));
  ref.listen<AuthStatus>(authStatusProvider, (_, next) {
    if (authNotifier.value != next) {
      authNotifier.value = next;
    }
  });

  final router = createAppRouter(authNotifier: authNotifier);

  ref.onDispose(() {
    router.dispose();
    authNotifier.dispose();
  });

  return router;
});

class _RouterErrorScreen extends StatelessWidget {
  const _RouterErrorScreen({required this.attemptedPath});

  final String attemptedPath;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Không tìm thấy màn hình')),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.error_outline_rounded,
                  size: 56,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  'Đường dẫn "$attemptedPath" không tồn tại.',
                  style: textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () => context.go(AppRoutes.orderList),
                  icon: const Icon(Icons.home_rounded),
                  label: const Text('Về danh sách đơn'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
