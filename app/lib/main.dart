import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const ProviderScope(child: FlowerShipApp()));
}

class FlowerShipApp extends StatelessWidget {
  const FlowerShipApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Giao Hoa Gia Đình',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E7D32)),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(fontSize: 18),
          bodyMedium: TextStyle(fontSize: 16),
          titleMedium: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          labelLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      home: const _BootstrapHomePage(),
    );
  }
}

class _BootstrapHomePage extends StatelessWidget {
  const _BootstrapHomePage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Giao Hoa Gia Đình')),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Ứng dụng quản lý & giao hoa gia đình đã sẵn sàng.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
