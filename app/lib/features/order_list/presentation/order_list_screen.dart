import 'package:material_ui/material_ui.dart';

/// Main tab displaying realtime pending orders with multi-select checkboxes.
class OrderListScreen extends StatelessWidget {
  const OrderListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Đơn chờ giao')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Danh sách đơn hoa đang chờ sẽ hiển thị tại đây.',
            style: textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
