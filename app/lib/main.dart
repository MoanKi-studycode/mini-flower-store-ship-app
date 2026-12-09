import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flower_ship_app/core/firebase/firebase.dart';
import 'package:flower_ship_app/core/router/router.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/core/zalo/zalo.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AndroidNotificationChannelService().ensureChannelsCreated();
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

class FlowerShipApp extends ConsumerStatefulWidget {
  const FlowerShipApp({super.key});

  @override
  ConsumerState<FlowerShipApp> createState() => _FlowerShipAppState();
}

class _FlowerShipAppState extends ConsumerState<FlowerShipApp> {
  StreamSubscription<RemoteMessage>? _foregroundFcmSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final shareService = ref.read(zaloShareIntentServiceProvider);
      unawaited(shareService.start(onSharedText: _handleIncomingZaloShare));

      final bootstrap = ref.read(firebaseBootstrapResultProvider);
      if (bootstrap.initialized) {
        _foregroundFcmSub = FirebaseMessaging.onMessage.listen(
          _handleForegroundFcmMessage,
          onError: (Object _) {
            // Ignore transient foreground messaging stream errors.
          },
        );
      }
    });
  }

  @override
  void dispose() {
    unawaited(_foregroundFcmSub?.cancel());
    super.dispose();
  }

  void _handleForegroundFcmMessage(RemoteMessage message) {
    final title = (message.notification?.title ?? '').trim();
    final body =
        (message.notification?.body ?? message.data['alertMessage']?.toString() ?? '')
            .trim();
    if (title.isEmpty && body.isEmpty) {
      return;
    }
    final channelId = resolveOrderNotificationChannelId(message.data);
    final notificationService = ref.read(
      androidNotificationChannelServiceProvider,
    );
    unawaited(
      notificationService.showForegroundNotification(
        title: title.isNotEmpty ? title : 'Thông báo đơn hoa',
        body: body,
        channelId: channelId,
      ),
    );
  }

  void _handleIncomingZaloShare(String rawText) {
    if (!mounted) {
      return;
    }
    final payload = ref
        .read(pendingZaloShareProvider.notifier)
        .enqueueSharedText(rawText);
    if (payload == null) {
      return;
    }

    // Route to CreateOrder cleanly (passing `/orders/create` avoids bloating
    // `/login?from=...` with long Zalo text when unauthenticated; the full
    // payload is held safely in `pendingZaloShareProvider`).
    final router = ref.read(appRouterProvider);
    router.go(AppRoutes.createOrder);
  }

  @override
  Widget build(BuildContext context) {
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
