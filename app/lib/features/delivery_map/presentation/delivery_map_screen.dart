import 'dart:async';

import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/media/pending_upload_queue.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/router/app_router.dart';
import 'package:flower_ship_app/features/delivery_map/presentation/delivery_map_controller.dart';
import 'package:flower_ship_app/features/delivery_map/presentation/widgets/complete_delivery_dialog.dart';
import 'package:flower_ship_app/features/delivery_map/presentation/widgets/delivery_order_card.dart';
import 'package:flower_ship_app/features/delivery_map/presentation/widgets/goong_route_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Screen displaying Goong Map tiles, numbered `1, 2, 3...` Near -> Far active
/// delivery stops (recalculated from latest GPS every time the app reopens),
/// urgent red edit/cancel banners, Google Maps navigation, return-to-pending,
/// and offline-resilient POD completion.
class DeliveryMapScreen extends ConsumerStatefulWidget {
  const DeliveryMapScreen({super.key});

  @override
  ConsumerState<DeliveryMapScreen> createState() => _DeliveryMapScreenState();
}

class _DeliveryMapScreenState extends ConsumerState<DeliveryMapScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final bootstrap = ref.read(firebaseBootstrapResultProvider);
      if (bootstrap.initialized) {
        ref.read(pendingUploadQueueProvider).startListening();
      }
      unawaited(ref.read(shipperOriginProvider.notifier).refreshLocation());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // Automatically recalculate Near -> Far from freshest GPS on app resume.
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(ref.read(shipperOriginProvider.notifier).refreshLocation());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _confirmReturnToPending(Order order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('delivery_return_confirm_dialog'),
          title: const Text('Trả lại danh sách chờ?'),
          content: Text(
            'Đơn "${order.addressText}" sẽ được đưa về danh sách chờ để người nhà khác nhận giao.',
            style: Theme.of(dialogContext).textTheme.bodyLarge,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Giữ lại'),
            ),
            FilledButton.icon(
              key: const Key('delivery_return_confirm_btn'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.undo_rounded),
              label: const Text('Trả lại chờ'),
            ),
          ],
        );
      },
    );
    if (confirmed == true && mounted) {
      await ref
          .read(deliveryActionControllerProvider.notifier)
          .returnToPending(order);
    }
  }

  Future<void> _openCompleteDeliveryDialog(Order order) async {
    final originState = ref.read(shipperOriginProvider);
    final hasDoorstepCoord = originState.hasLiveGps || order.hasCoordinates;
    final submission = await showDialog<CompleteDeliverySubmission>(
      context: context,
      builder: (dialogContext) {
        return CompleteDeliveryDialog(
          order: order,
          hasAvailableDoorstepCoord: hasDoorstepCoord,
          pickPodPhoto: ref.read(podPhotoPickerProvider),
        );
      },
    );
    if (submission == null || !mounted) {
      return;
    }

    await ref
        .read(deliveryActionControllerProvider.notifier)
        .completeDelivery(
          order: order,
          podPhotoFile: submission.podPhotoFile,
          saveDoorstepToSavedPlaces: submission.saveDoorstepToSavedPlaces,
          customPlaceName: submission.customPlaceName,
        );
  }

  @override
  Widget build(BuildContext context) {
    final ordersAsync = ref.watch(assignedOrdersStreamProvider);
    final originState = ref.watch(shipperOriginProvider);
    final route = ref.watch(plannedDeliveryRouteProvider);
    final actionState = ref.watch(deliveryActionControllerProvider);
    final actionNotifier = ref.read(deliveryActionControllerProvider.notifier);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final snapshot = ordersAsync.asData?.value;
    final cancelledAlerts = (snapshot?.cancelledAlertOrders ?? const <Order>[])
        .where(
          (order) =>
              !actionState.locallyDismissedCancelledIds.contains(order.id),
        )
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bản đồ giao hàng'),
        actions: <Widget>[
          TextButton.icon(
            key: const Key('delivery_appbar_refresh_gps_btn'),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: originState.isLocating
                ? null
                : () => ref
                    .read(shipperOriginProvider.notifier)
                    .refreshLocation(),
            icon: const Icon(Icons.my_location_rounded),
            label: const Text('Sắp lại'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (actionState.errorMessage != null)
            _FeedbackBanner(
              key: const Key('delivery_error_banner'),
              message: actionState.errorMessage!,
              isError: true,
              onDismiss: actionNotifier.clearMessages,
            ),
          if (actionState.infoMessage != null)
            _FeedbackBanner(
              key: const Key('delivery_info_banner'),
              message: actionState.infoMessage!,
              isError: false,
              onDismiss: actionNotifier.clearMessages,
            ),
          Expanded(
            child: ordersAsync.when(
              loading: () => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(
                      'Đang tải tuyến giao hàng của bạn...',
                      style: textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
              error: (error, stackTrace) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 56,
                        color: colorScheme.error,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Không thể tải danh sách đơn đang giao.',
                        style: textTheme.bodyLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const Key('delivery_retry_btn'),
                        onPressed: () =>
                            ref.invalidate(assignedOrdersStreamProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (_) {
                if (route.stops.isEmpty && cancelledAlerts.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.two_wheeler_rounded,
                            size: 64,
                            color: colorScheme.primary.withValues(alpha: 0.65),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Bạn chưa nhận đơn hoa nào để giao.',
                            key: const Key('delivery_empty_text'),
                            style: textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Hãy vào mục Đơn chờ, tích chọn các đơn muốn chở rồi bấm "Bắt đầu giao (Gần → Xa)".',
                            style: textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            key: const Key('delivery_go_order_list_btn'),
                            onPressed: () =>
                                GoRouter.maybeOf(context)?.go(AppRoutes.orderList),
                            icon: const Icon(Icons.list_alt_rounded),
                            label: const Text('Xem đơn chờ giao'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return Column(
                  children: <Widget>[
                    if (route.stops.isNotEmpty)
                      GoongRouteMap(
                        route: route,
                        hasLiveGps: originState.hasLiveGps,
                        isLocating: originState.isLocating,
                        selectedStopOrderId: actionState.selectedStopOrderId,
                        onSelectStop: actionNotifier.selectStop,
                        onRefreshGps: () => ref
                            .read(shipperOriginProvider.notifier)
                            .refreshLocation(),
                      ),
                    if (originState.locationWarning != null &&
                        route.stops.isNotEmpty)
                      Container(
                        key: const Key('delivery_gps_warning_bar'),
                        width: double.infinity,
                        color: const Color(0xFFFFF8E1),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Text(
                          originState.locationWarning!,
                          style: textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF6B3A00),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        key: const Key('delivery_stops_list_view'),
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                        children: <Widget>[
                          for (final cancelled in cancelledAlerts)
                            CancelledDeliveryAlertCard(
                              key: ValueKey<String>(
                                'cancelled_${cancelled.id}',
                              ),
                              order: cancelled,
                              isBusy: actionState.isOrderBusy(cancelled.id),
                              onDismiss: () => actionNotifier
                                  .dismissCancelledOrder(cancelled),
                            ),
                          for (final stop in route.stops)
                            DeliveryStopCard(
                              key: ValueKey<String>(stop.order.id),
                              stop: stop,
                              isSelected:
                                  actionState.selectedStopOrderId ==
                                  stop.order.id,
                              isBusy: actionState.isOrderBusy(stop.order.id),
                              onTapCard: () =>
                                  actionNotifier.selectStop(stop.order.id),
                              onOpenDirections: () =>
                                  actionNotifier.openDirections(stop.order),
                              onCompleteDelivery: () =>
                                  _openCompleteDeliveryDialog(stop.order),
                              onReturnToPending: () =>
                                  _confirmReturnToPending(stop.order),
                              onAcknowledgeAlert: () =>
                                  actionNotifier.acknowledgeAlert(stop.order),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({
    super.key,
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final bgColor = isError
        ? const Color(0xFFFFEBEE)
        : const Color(0xFFE8F5E9);
    final fgColor = isError
        ? const Color(0xFF7F0000)
        : const Color(0xFF1B5E20);

    return Container(
      width: double.infinity,
      color: bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: <Widget>[
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline,
            color: fgColor,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodyMedium?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Đóng thông báo',
            icon: const Icon(Icons.close_rounded),
            color: fgColor,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
