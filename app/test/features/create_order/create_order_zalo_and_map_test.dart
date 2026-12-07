import 'dart:async';

import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flower_ship_app/core/geo_search/goong_places_service.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/router/router.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/core/zalo/zalo.dart';
import 'package:flower_ship_app/features/create_order/create_order.dart';
import 'package:flower_ship_app/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

class MockZaloParser extends Mock implements ZaloParser {}

class MockGoongPlacesService extends Mock implements GoongPlacesService {}

void main() {
  late MockZaloParser mockZaloParser;
  late MockGoongPlacesService mockGoongPlaces;

  setUpAll(() {
    registerFallbackValue(
      const PlaceSuggestion(
        id: 'fallback',
        source: PlaceSuggestionSource.savedPlace,
        title: 'Fallback',
        subtitle: 'Fallback',
        coordSource: CoordSource.savedPlace,
      ),
    );
  });

  setUp(() {
    mockZaloParser = MockZaloParser();
    mockGoongPlaces = MockGoongPlacesService();
  });

  group('CreateOrderScreen Zalo Share, Goong Search & Mini-Map', () {
    testWidgets(
      'auto-fills phone, address, and Zalo pin from initialSharedText and saves coords',
      (tester) async {
        const sharedText =
            '0905888777 23 Trần Phú, Nha Trang https://maps.app.goo.gl/xyz';

        when(() => mockZaloParser.parse(any())).thenAnswer(
          (_) async => const ZaloParseResult(
            rawText: sharedText,
            phone: '0905888777',
            location: LatLng(12.2388, 109.1967),
            cleanedNote: '23 Trần Phú, Nha Trang',
          ),
        );

        Order? savedOrder;
        final repo = CreateOrderRepository(
          generateOrderId: () => 'ord-zalo-1',
          saveOrder: (order) async => savedOrder = order,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appEnvProvider.overrideWithValue(
                const AppEnv.forTesting(goongApiKey: ''),
              ),
              currentOrderAuthorProvider.overrideWithValue(
                const OrderAuthor(uid: 'uid-tin', displayName: 'Tín'),
              ),
              zaloParserProvider.overrideWithValue(mockZaloParser),
              goongPlacesServiceProvider.overrideWithValue(mockGoongPlaces),
              createOrderRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CreateOrderScreen(initialSharedText: sharedText),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ghim từ link Zalo'), findsOneWidget);
        expect(find.text('12.23880, 109.19670'), findsOneWidget);
        expect(
          find.byKey(const Key('create_order_map_pin_icon')),
          findsOneWidget,
        );

        final addressField = tester.widget<TextFormField>(
          find.byKey(const Key('create_order_address_field')),
        );
        final phoneField = tester.widget<TextFormField>(
          find.byKey(const Key('create_order_phone_field')),
        );
        expect(addressField.controller?.text, '23 Trần Phú, Nha Trang');
        expect(phoneField.controller?.text, '0905888777');

        // Mark as paid transfer and save -> coordinates & ZALO_LINK persist.
        final paidBtn = find.byKey(const Key('payment_status_PAID_TRANSFER'));
        await tester.ensureVisible(paidBtn);
        await tester.tap(paidBtn);
        await tester.pumpAndSettle();

        final submitBtn = find.byKey(const Key('create_order_submit_button'));
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(savedOrder, isNotNull);
        expect(savedOrder!.lat, closeTo(12.2388, 1e-6));
        expect(savedOrder!.lng, closeTo(109.1967, 1e-6));
        expect(savedOrder!.coordSource, CoordSource.zaloLink);
      },
    );

    testWidgets(
      'shows gentle warning when Zalo link is outside allowlist while keeping phone & note',
      (tester) async {
        const sharedText = '0905123456 50 Lê Lợi https://evil.example/track';

        when(() => mockZaloParser.parse(any())).thenAnswer(
          (_) async => const ZaloParseResult(
            rawText: sharedText,
            phone: '0905123456',
            location: null,
            cleanedNote: '50 Lê Lợi',
            linkErrorCode: UrlAllowlistErrorCode.disallowedHost,
            warningMessage:
                'Liên kết không thuộc Google Maps hợp lệ nên đã bị chặn.',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appEnvProvider.overrideWithValue(
                const AppEnv.forTesting(goongApiKey: ''),
              ),
              zaloParserProvider.overrideWithValue(mockZaloParser),
              goongPlacesServiceProvider.overrideWithValue(mockGoongPlaces),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CreateOrderScreen(initialSharedText: sharedText),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('create_order_zalo_warning_banner')),
          findsOneWidget,
        );
        expect(
          find.textContaining('không thuộc Google Maps hợp lệ'),
          findsOneWidget,
        );

        final phoneField = tester.widget<TextFormField>(
          find.byKey(const Key('create_order_phone_field')),
        );
        final addressField = tester.widget<TextFormField>(
          find.byKey(const Key('create_order_address_field')),
        );
        expect(phoneField.controller?.text, '0905123456');
        expect(addressField.controller?.text, '50 Lê Lợi');
      },
    );

    testWidgets(
      'searches saved_places + Goong suggestions, fills fields on tap, and supports manual map pin',
      (tester) async {
        const savedSuggestion = PlaceSuggestion(
          id: 'saved-abc',
          source: PlaceSuggestionSource.savedPlace,
          title: 'Nhà hàng Tiệc cưới ABC',
          subtitle: '23 Trần Phú, Nha Trang',
          phone: '0905123456',
          note: 'Giao cổng phụ bên hông',
          location: LatLng(12.2388, 109.1967),
          coordSource: CoordSource.savedPlace,
        );
        const goongSuggestion = PlaceSuggestion(
          id: 'goong-place-1',
          source: PlaceSuggestionSource.goongAutocomplete,
          title: '23 Trần Phú',
          subtitle: '23 Trần Phú, Lộc Thọ, Nha Trang',
          coordSource: CoordSource.mapSearch,
        );

        when(
          () => mockGoongPlaces.searchPlaces(
            any(),
            biasLocation: any(named: 'biasLocation'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer(
          (_) async => PlaceSearchResult(
            query: 'Trần Phú',
            suggestions: const <PlaceSuggestion>[
              savedSuggestion,
              goongSuggestion,
            ],
            status: GeoSearchStatus.ok,
          ),
        );

        when(
          () => mockGoongPlaces.resolveSuggestion(savedSuggestion),
        ).thenAnswer(
          (_) async => const PlaceDetailResult(
            detail: PlaceDetail(
              placeId: 'saved-abc',
              name: 'Nhà hàng Tiệc cưới ABC',
              formattedAddress: '23 Trần Phú, Nha Trang',
              location: LatLng(12.2388, 109.1967),
              coordSource: CoordSource.savedPlace,
            ),
            status: GeoSearchStatus.ok,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appEnvProvider.overrideWithValue(
                const AppEnv.forTesting(goongApiKey: ''),
              ),
              zaloParserProvider.overrideWithValue(mockZaloParser),
              goongPlacesServiceProvider.overrideWithValue(mockGoongPlaces),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CreateOrderScreen(),
            ),
          ),
        );

        final searchField = find.byKey(
          const Key('create_order_place_search_field'),
        );
        await tester.ensureVisible(searchField);
        await tester.enterText(searchField, 'Trần Phú');
        // Wait for 280ms debounce timer to trigger searchPlaces.
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('create_order_place_suggestions_list')),
          findsOneWidget,
        );
        expect(find.text('Khách quen'), findsOneWidget);
        expect(find.text('Goong'), findsOneWidget);

        // Tap saved place suggestion -> populates address, phone, recipient, note & pin.
        await tester.tap(find.byKey(const Key('place_suggestion_saved-abc')));
        await tester.pumpAndSettle();

        expect(find.text('Từ Kho địa điểm quen'), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('create_order_address_field')),
              )
              .controller
              ?.text,
          '23 Trần Phú, Nha Trang',
        );
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('create_order_phone_field')),
              )
              .controller
              ?.text,
          '0905123456',
        );

        // Tap mini-map to manually adjust pin -> switches to MANUAL_PIN.
        // FlutterMap waits kDoubleTapTimeout (300ms) before dispatching onTap.
        final miniMap = find.byKey(const Key('create_order_flutter_map'));
        await tester.ensureVisible(miniMap);
        await tester.pumpAndSettle();
        await tester.tap(miniMap);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(find.text('Chấm ghim tay trên bản đồ'), findsOneWidget);

        // Tap clear pin button -> removes marker.
        await tester.tap(
          find.byKey(const Key('create_order_clear_pin_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('create_order_map_pin_icon')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'FlowerShipApp routes cold-start and warm-start Zalo shares into CreateOrderScreen',
      (tester) async {
        final shareStream =
            StreamController<List<SharedMediaFile>>.broadcast();
        addTearDown(shareStream.close);

        ReceiveSharingIntent.setMockValues(
          initialMedia: <SharedMediaFile>[
            SharedMediaFile(
              path: '0905777666 15 Yersin https://maps.app.goo.gl/cold',
              type: SharedMediaType.text,
              mimeType: 'text/plain',
            ),
          ],
          mediaStream: shareStream.stream,
        );

        when(() => mockZaloParser.parse(any())).thenAnswer(
          (invocation) async {
            final raw = invocation.positionalArguments.first as String;
            return ZaloParseResult(
              rawText: raw,
              phone: raw.contains('0905777666') ? '0905777666' : '0905444333',
              location: const LatLng(12.245, 109.190),
              cleanedNote: raw.contains('15 Yersin') ? '15 Yersin' : '99 Lê Lợi',
            );
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appEnvProvider.overrideWithValue(
                const AppEnv.forTesting(goongApiKey: ''),
              ),
              authStatusProvider.overrideWithValue(AuthStatus.authenticated),
              zaloParserProvider.overrideWithValue(mockZaloParser),
              goongPlacesServiceProvider.overrideWithValue(mockGoongPlaces),
            ],
            child: const FlowerShipApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Cold-start share routed automatically into CreateOrderScreen.
        expect(find.text('Tạo đơn hoa'), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('create_order_phone_field')),
              )
              .controller
              ?.text,
          '0905777666',
        );

        // Warm-start share while app is already open updates CreateOrderScreen.
        shareStream.add(<SharedMediaFile>[
          SharedMediaFile(
            path: '0905444333 99 Lê Lợi https://maps.app.goo.gl/warm',
            type: SharedMediaType.text,
            mimeType: 'text/plain',
          ),
        ]);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('create_order_phone_field')),
              )
              .controller
              ?.text,
          '0905444333',
        );
      },
    );

    testWidgets(
      'preserves Zalo share when unauthenticated, shows banner on LoginScreen, and auto-fills after login',
      (tester) async {
        final shareStream =
            StreamController<List<SharedMediaFile>>.broadcast();
        addTearDown(shareStream.close);

        ReceiveSharingIntent.setMockValues(
          initialMedia: <SharedMediaFile>[
            SharedMediaFile(
              path: '0905222333 12 Nguyễn Trãi https://maps.app.goo.gl/unauth',
              type: SharedMediaType.text,
              mimeType: 'text/plain',
            ),
          ],
          mediaStream: shareStream.stream,
        );

        when(() => mockZaloParser.parse(any())).thenAnswer(
          (_) async => const ZaloParseResult(
            rawText:
                '0905222333 12 Nguyễn Trãi https://maps.app.goo.gl/unauth',
            phone: '0905222333',
            location: LatLng(12.241, 109.188),
            cleanedNote: '12 Nguyễn Trãi',
          ),
        );

        final authTestProvider = NotifierProvider<_TestAuthNotifier, AuthStatus>(
          () => _TestAuthNotifier(AuthStatus.unauthenticated),
        );

        final container = ProviderContainer(
          overrides: [
            appEnvProvider.overrideWithValue(
              const AppEnv.forTesting(goongApiKey: ''),
            ),
            authStatusProvider.overrideWith((ref) => ref.watch(authTestProvider)),
            zaloParserProvider.overrideWithValue(mockZaloParser),
            goongPlacesServiceProvider.overrideWithValue(mockGoongPlaces),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const FlowerShipApp(),
          ),
        );
        await tester.pumpAndSettle();

        // While unauthenticated: stays on LoginScreen and shows Zalo share banner.
        expect(find.text('Đăng nhập'), findsOneWidget);
        expect(
          find.byKey(const Key('login_pending_zalo_banner')),
          findsOneWidget,
        );

        // User signs in -> lands directly on CreateOrderScreen with auto-filled fields.
        container.read(authTestProvider.notifier).set(AuthStatus.authenticated);
        await tester.pumpAndSettle();

        expect(find.text('Tạo đơn hoa'), findsOneWidget);
        expect(find.text('Ghim từ link Zalo'), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('create_order_phone_field')),
              )
              .controller
              ?.text,
          '0905222333',
        );
      },
    );

    test(
      'clears stale coordinates when a subsequent Zalo share has a disallowed link',
      () async {
        when(() => mockZaloParser.parse('good')).thenAnswer(
          (_) async => const ZaloParseResult(
            rawText: 'good',
            phone: '0905111222',
            location: LatLng(12.2388, 109.1967),
            cleanedNote: '23 Trần Phú',
          ),
        );
        when(() => mockZaloParser.parse('bad')).thenAnswer(
          (_) async => const ZaloParseResult(
            rawText: 'bad',
            phone: '0905999888',
            location: null,
            cleanedNote: '99 Lê Lợi',
            linkErrorCode: UrlAllowlistErrorCode.disallowedHost,
            warningMessage: 'Liên kết ngoài allowlist đã bị chặn.',
          ),
        );

        final container = ProviderContainer(
          overrides: [
            zaloParserProvider.overrideWithValue(mockZaloParser),
            goongPlacesServiceProvider.overrideWithValue(mockGoongPlaces),
          ],
        );
        addTearDown(container.dispose);

        final controller = container.read(
          createOrderControllerProvider.notifier,
        );
        await controller.applyZaloSharedText('good');
        expect(container.read(createOrderControllerProvider).hasLocation, isTrue);

        await controller.applyZaloSharedText('bad');
        final state = container.read(createOrderControllerProvider);
        expect(state.hasLocation, isFalse);
        expect(state.coordSource, isNull);
        expect(state.zaloWarningMessage, contains('allowlist'));
      },
    );
  });
}

class _TestAuthNotifier extends Notifier<AuthStatus> {
  _TestAuthNotifier(this._initial);

  final AuthStatus _initial;

  @override
  AuthStatus build() => _initial;

  void set(AuthStatus status) => state = status;
}
