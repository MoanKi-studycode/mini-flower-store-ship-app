import 'package:flower_ship_app/core/firebase/firebase.dart';
import 'package:flower_ship_app/core/router/router.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bootstrapResult = await FirebaseBootstrap.initializeSafely();
  runApp(
    ProviderScope(
      overrides: [
        firebaseBootstrapResultProvider.overrideWithValue(bootstrapResult),
      ],
      child: const FlowerShipApp(),
    ),
  );
}

class FlowerShipApp extends ConsumerWidget {
  const FlowerShipApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'Giao Hoa Gia Đình',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: router,
      builder: (context, child) {
        return MediaQuery.withClampedTextScaling(
          minScaleFactor: kMinAppTextScale,
          maxScaleFactor: kMaxAppTextScale,
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
