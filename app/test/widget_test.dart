import 'package:flower_ship_app/core/router/router.dart';
import 'package:flower_ship_app/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('FlowerShipApp renders Auth branch cleanly by default', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: FlowerShipApp()));
    await tester.pumpAndSettle();

    expect(find.text('Đăng nhập'), findsOneWidget);
    expect(find.text('Giao Hoa Gia Đình'), findsOneWidget);
  });

  testWidgets('FlowerShipApp renders Main branch when authenticated', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStatusProvider.overrideWithValue(AuthStatus.authenticated),
        ],
        child: const FlowerShipApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Đơn chờ giao'), findsOneWidget);
    expect(find.text('Đơn chờ'), findsOneWidget);
    expect(find.text('Tạo đơn'), findsOneWidget);
    expect(find.text('Đang giao'), findsOneWidget);
    expect(find.text('Địa điểm'), findsOneWidget);
  });
}
