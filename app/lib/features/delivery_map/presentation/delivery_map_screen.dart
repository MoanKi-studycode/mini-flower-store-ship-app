import 'package:material_ui/material_ui.dart';

/// Screen displaying Goong Map tiles and Near-to-Far active delivery route.
class DeliveryMapScreen extends StatelessWidget {
  const DeliveryMapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Bản đồ giao hàng')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Tuyến giao hoa Gần → Xa trên nền Goong Map sẽ hiển thị tại đây.',
            style: textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
