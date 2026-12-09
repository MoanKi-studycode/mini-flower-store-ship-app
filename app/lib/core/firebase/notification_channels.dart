import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Method channel bridging Dart to Android `NotificationChannels.kt`.
const String kNotificationMethodChannelName =
    'com.flowershop.flower_ship_app/notifications';

/// Android notification channel ID for newly created flower orders.
///
/// Must stay in sync with `functions/src/constants.ts` (`NEW_ORDER_CHANNEL_ID`)
/// and `AndroidManifest.xml` (`default_notification_channel_id`).
const String kNewOrderChannelId = 'new_orders';

/// Android high-priority urgent notification channel ID for mid-delivery edit
/// and cancellation red alerts.
///
/// Must stay in sync with `functions/src/constants.ts` (`URGENT_ALERT_CHANNEL_ID`).
const String kUrgentAlertChannelId = 'urgent_order_alerts';

/// FCM `data.type` values emitted by Cloud Functions triggers.
abstract final class OrderNotificationTypes {
  static const String newOrder = 'NEW_ORDER';
  static const String orderUpdatedWhileDelivering =
      'ORDER_UPDATED_WHILE_DELIVERING';
  static const String orderCancelledWhileDelivering =
      'ORDER_CANCELLED_WHILE_DELIVERING';
}

/// Returns `true` when an FCM payload represents an urgent red alert while
/// delivering (`ORDER_UPDATED_WHILE_DELIVERING` or `ORDER_CANCELLED_WHILE_DELIVERING`).
bool isUrgentOrderFcmData(Map<String, dynamic> data) {
  final type = (data['type']?.toString() ?? '').trim();
  return type == OrderNotificationTypes.orderUpdatedWhileDelivering ||
      type == OrderNotificationTypes.orderCancelledWhileDelivering;
}

/// Resolves the target Android notification channel ID for an FCM data payload.
String resolveOrderNotificationChannelId(Map<String, dynamic> data) {
  return isUrgentOrderFcmData(data)
      ? kUrgentAlertChannelId
      : kNewOrderChannelId;
}

/// Invokes the native Android channel setup (`NotificationChannels.kt`) safely.
class AndroidNotificationChannelService {
  AndroidNotificationChannelService({
    MethodChannel? channel,
    TargetPlatform? platformOverride,
  }) : _channel = channel ?? const MethodChannel(kNotificationMethodChannelName),
       _platformOverride = platformOverride;

  final MethodChannel _channel;
  final TargetPlatform? _platformOverride;

  TargetPlatform get _platform => _platformOverride ?? defaultTargetPlatform;

  /// Ensures `new_orders` and `urgent_order_alerts` Android channels exist.
  ///
  /// Safely returns `false` on non-Android platforms or when running in tests
  /// without a registered platform channel handler.
  Future<bool> ensureChannelsCreated() async {
    if (kIsWeb || _platform != TargetPlatform.android) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>('ensureChannelsCreated');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Displays a heads-up Android notification when an FCM push arrives while
  /// the app is already open in the foreground (e.g., urgent red alert sound).
  Future<bool> showForegroundNotification({
    required String title,
    required String body,
    required String channelId,
    int? notificationId,
  }) async {
    if (kIsWeb || _platform != TargetPlatform.android) {
      return false;
    }
    if (title.trim().isEmpty && body.trim().isEmpty) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'showForegroundNotification',
        <String, dynamic>{
          'title': title.trim(),
          'body': body.trim(),
          'channelId': channelId,
          if (notificationId != null) 'notificationId': notificationId,
        },
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// Riverpod provider exposing [AndroidNotificationChannelService].
final androidNotificationChannelServiceProvider =
    Provider<AndroidNotificationChannelService>(
      (ref) => AndroidNotificationChannelService(),
    );
