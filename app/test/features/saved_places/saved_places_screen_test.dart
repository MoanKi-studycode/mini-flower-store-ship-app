import 'dart:async';

import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/core/navigation/gmaps_launcher.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/saved_places/saved_places.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  group('SavedPlacesScreen', () {
    testWidgets(
      'supports instant phone/name search, create, edit, delete, and Google Maps launch',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final streamController = StreamController<List<SavedPlace>>.broadcast();
        addTearDown(streamController.close);

        final now = DateTime.utc(2026, 12, 8, 12, 0);
        final store = <SavedPlace>[
          SavedPlace.create(
            id: 'p-1',
            placeName: 'Nhà hàng Tiệc cưới ABC',
            addressText: '23 Trần Phú, Nha Trang',
            phone: '0905123456',
            note: 'Giao cổng phụ',
            lat: 12.2388,
            lng: 109.1967,
            coordSource: CoordSource.shipperVerified,
            updatedAt: now,
          ),
          SavedPlace.create(
            id: 'p-2',
            placeName: 'Chùa Long Sơn',
            addressText: '22 Đường 23/10, Nha Trang',
            phone: '0914222333',
            lat: 12.2510,
            lng: 109.1805,
            coordSource: CoordSource.zaloLink,
            updatedAt: now.subtract(const Duration(hours: 2)),
          ),
        ];

        final launchedUris = <Uri>[];
        var idCounter = 3;

        final repo = SavedPlacesRepository(
          clock: () => now,
          idGenerator: () => 'p-${idCounter++}',
          watchRawSavedPlaces: () => streamController.stream,
          writeSavedPlace: (place) async {
            store.removeWhere((item) => item.id == place.id);
            store.add(place);
            streamController.add(List<SavedPlace>.from(store));
          },
          deleteSavedPlace: (placeId) async {
            store.removeWhere((item) => item.id == placeId);
            streamController.add(List<SavedPlace>.from(store));
          },
        );

        final launcher = GmapsLauncher(
          canLaunch: (_) async => true,
          launch: (uri, {mode = LaunchMode.platformDefault}) async {
            launchedUris.add(uri);
            return true;
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              savedPlacesRepositoryProvider.overrideWithValue(repo),
              gmapsLauncherProvider.overrideWithValue(launcher),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const SavedPlacesScreen(),
            ),
          ),
        );

        streamController.add(List<SavedPlace>.from(store));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('saved_place_card_p-1')), findsOneWidget);
        expect(find.byKey(const Key('saved_place_card_p-2')), findsOneWidget);

        // 1. Instant search by accentless Vietnamese name.
        await tester.enterText(
          find.byKey(const Key('saved_places_search_field')),
          'tiec cuoi',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved_place_card_p-1')), findsOneWidget);
        expect(find.byKey(const Key('saved_place_card_p-2')), findsNothing);

        // Search by phone number.
        await tester.enterText(
          find.byKey(const Key('saved_places_search_field')),
          '0914222333',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved_place_card_p-1')), findsNothing);
        expect(find.byKey(const Key('saved_place_card_p-2')), findsOneWidget);

        // Clear search filter.
        await tester.tap(
          find.byKey(const Key('saved_places_clear_search_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved_place_card_p-1')), findsOneWidget);
        expect(find.byKey(const Key('saved_place_card_p-2')), findsOneWidget);

        // 2. Open Directions via Google Maps.
        await tester.tap(
          find.byKey(const Key('saved_place_directions_btn_p-1')),
        );
        await tester.pumpAndSettle();
        expect(launchedUris.single.toString(), 'google.navigation:q=12.2388,109.1967');

        // 3. Create new saved place with manual pin on Goong mini-map.
        await tester.tap(find.byKey(const Key('saved_places_add_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved_place_form_dialog')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('saved_place_name_field')),
          'Khách sạn Mường Thanh',
        );
        await tester.enterText(
          find.byKey(const Key('saved_place_phone_field')),
          '0905666777',
        );
        await tester.enterText(
          find.byKey(const Key('saved_place_address_field')),
          '60 Trần Phú, Nha Trang',
        );
        // Tap on the Goong mini-map to drop manual coordinate pin.
        // FlutterMap waits kDoubleTapTimeout (300ms) before dispatching onTap.
        final miniMapFinder = find.byKey(
          const Key('create_order_flutter_map'),
        );
        await tester.ensureVisible(miniMapFinder);
        await tester.pumpAndSettle();
        await tester.tap(miniMapFinder);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('create_order_map_pin_icon')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('saved_place_save_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved_place_card_p-3')), findsOneWidget);
        expect(find.text('Khách sạn Mường Thanh'), findsOneWidget);

        // 4. Edit existing saved place.
        await tester.tap(find.byKey(const Key('saved_place_edit_btn_p-1')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('saved_place_name_field')),
          'Nhà hàng ABC (Cổng mới)',
        );
        await tester.tap(find.byKey(const Key('saved_place_save_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Nhà hàng ABC (Cổng mới)'), findsOneWidget);

        // 5. Delete saved place with confirmation dialog.
        await tester.tap(find.byKey(const Key('saved_place_delete_btn_p-2')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('saved_place_delete_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('saved_place_delete_confirm_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved_place_card_p-2')), findsNothing);
      },
    );
  });
}
