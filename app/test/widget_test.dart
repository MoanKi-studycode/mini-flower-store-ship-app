import 'package:flower_ship_app/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('FlowerShipApp renders bootstrap screen cleanly', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: FlowerShipApp()));

    expect(find.text('Giao Hoa Gia Đình'), findsOneWidget);
    expect(
      find.text('Ứng dụng quản lý & giao hoa gia đình đã sẵn sàng.'),
      findsOneWidget,
    );
  });
}
