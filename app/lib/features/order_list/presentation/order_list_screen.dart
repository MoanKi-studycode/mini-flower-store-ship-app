import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/router/app_router.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/order_list/data/claim_orders_service.dart';
import 'package:flower_ship_app/features/order_list/presentation/order_list_controller.dart';
import 'package:flower_ship_app/features/order_list/presentation/widgets/pending_order_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Main tab displaying realtime `PENDING` orders (`expireAt > now`, sorted by
/// `scheduledAt ASC`) with multi-select checkboxes and transactional claim bar.
class OrderListScreen extends ConsumerWidget {
  const OrderListScreen({
    super.key,
    this.onStartDelivery,
    this.onOrdersClaimed,
  });

  /// Optional override callback invoked instead of the default claim flow when
  /// tapping "Bắt đầu giao (Gần → Xa)".
  final void Function(List<Order> selectedOrders)? onStartDelivery;

  /// Optional callback invoked after [OrderClaimController.claimOrders] locks
  /// one or more orders into `DELIVERING`.
  final void Function(ClaimOrdersResult result)? onOrdersClaimed;

  Future<void> _handleStartDelivery(
    BuildContext context,
    WidgetRef ref,
    List<Order> selectedOrders,
  ) async {
    final overrideHandler = onStartDelivery;
    if (overrideHandler != null) {
      overrideHandler(selectedOrders);
      return;
    }

    final memberUid = ref.read(currentClaimingMemberProvider)?.uid;
    final result = await ref
        .read(orderClaimControllerProvider.notifier)
        .claimOrders(selectedOrders);
    if (!context.mounted) {
      return;
    }

    if (result == null) {
      final errorMessage = ref.read(orderClaimControllerProvider).errorMessage;
      if (errorMessage != null && errorMessage.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(errorMessage)));
      }
      return;
    }

    if (result.isTotalConflict) {
      final message = result.buildConflictMessage(currentMemberUid: memberUid);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      return;
    }

    if (result.hasClaimedOrders) {
      onOrdersClaimed?.call(result);

      if (result.hasConflicts) {
        final conflictMessage = result.buildConflictMessage(
          currentMemberUid: memberUid,
        );
        final shouldOpenMap = await showDialog<bool>(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              key: const Key('order_list_partial_claim_dialog'),
              title: const Text('Một số đơn đã có người nhận'),
              content: Text(
                conflictMessage,
                style: Theme.of(dialogContext).textTheme.bodyLarge,
              ),
              actions: <Widget>[
                FilledButton.icon(
                  key: const Key('order_list_partial_claim_continue_btn'),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  icon: const Icon(Icons.map_rounded),
                  label: Text(
                    'Mở bản đồ (${result.claimedOrders.length} đơn)',
                  ),
                ),
              ],
            );
          },
        );
        if (!context.mounted) {
          return;
        }
        if (shouldOpenMap ?? true) {
          GoRouter.maybeOf(context)?.go(AppRoutes.deliveryMap);
        }
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Đã nhận ${result.claimedOrders.length} đơn! Đang mở bản đồ Gần → Xa.',
            ),
          ),
        );
      GoRouter.maybeOf(context)?.go(AppRoutes.deliveryMap);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(pendingOrdersStreamProvider);
    final selection = ref.watch(orderSelectionProvider);
    final selectionNotifier = ref.read(orderSelectionProvider.notifier);
    final claimState = ref.watch(orderClaimControllerProvider);
    final claimNotifier = ref.read(orderClaimControllerProvider.notifier);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final currentOrders = ordersAsync.asData?.value ?? const <Order>[];
    final selectedOrders = currentOrders
        .where((order) => selection.isSelected(order.id))
        .toList(growable: false);
    final allSelected =
        currentOrders.isNotEmpty &&
        selectedOrders.length == currentOrders.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Đơn chờ giao'),
        actions: <Widget>[
          if (currentOrders.isNotEmpty)
            TextButton(
              key: const Key('order_list_toggle_select_all_btn'),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: claimState.isClaiming
                  ? null
                  : () {
                      claimNotifier.clearError();
                      if (allSelected) {
                        selectionNotifier.clearSelection();
                      } else {
                        selectionNotifier.selectAll(currentOrders);
                      }
                    },
              child: Text(allSelected ? 'Bỏ chọn' : 'Chọn hết'),
            ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (claimState.hasError)
            _ClaimErrorBanner(
              message: claimState.errorMessage!,
              isOffline:
                  claimState.errorCode == ClaimOrdersErrorCode.networkRequired,
              onDismiss: claimNotifier.clearError,
            ),
          if (selection.syncNotice != null)
            _SelectionSyncNoticeBanner(
              message: selection.syncNotice!,
              onDismiss: selectionNotifier.dismissNotice,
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
                      'Đang tải danh sách đơn chờ...',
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
                        'Không thể tải danh sách đơn chờ. Vui lòng kiểm tra mạng và thử lại.',
                        style: textTheme.bodyLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        key: const Key('order_list_retry_btn'),
                        onPressed: () =>
                            ref.invalidate(pendingOrdersStreamProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (orders) {
                if (orders.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.local_florist_outlined,
                            size: 64,
                            color: colorScheme.primary.withValues(alpha: 0.65),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Hiện chưa có đơn hoa nào đang chờ giao.',
                            key: const Key('order_list_empty_text'),
                            style: textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Khi có đơn mới được tạo, danh sách sẽ tự động cập nhật ngay tại đây.',
                            style: textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  key: const Key('pending_orders_list_view'),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                  itemCount: orders.length,
                  itemBuilder: (context, index) {
                    final order = orders[index];
                    return PendingOrderCard(
                      key: ValueKey<String>(order.id),
                      order: order,
                      isSelected: selection.isSelected(order.id),
                      onToggleSelected: () {
                        if (claimState.isClaiming) {
                          return;
                        }
                        claimNotifier.clearError();
                        selectionNotifier.toggle(order.id);
                      },
                      onEditTap: () {
                        if (claimState.isClaiming) {
                          return;
                        }
                        final router = GoRouter.maybeOf(context);
                        if (router != null) {
                          router.push(AppRoutes.editOrderPath(order.id));
                        }
                      },
                    );
                  },
                );
              },
            ),
          ),
          if (selectedOrders.isNotEmpty)
            _SelectedOrdersBottomBar(
              selectedOrders: selectedOrders,
              isClaiming: claimState.isClaiming,
              onClear: selectionNotifier.clearSelection,
              onStartDelivery: (selected) =>
                  _handleStartDelivery(context, ref, selected),
            ),
        ],
      ),
    );
  }
}

class _ClaimErrorBanner extends StatelessWidget {
  const _ClaimErrorBanner({
    required this.message,
    required this.isOffline,
    required this.onDismiss,
  });

  final String message;
  final bool isOffline;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      key: const Key('order_list_claim_error_banner'),
      width: double.infinity,
      color: const Color(0xFFFFEBEE),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isOffline ? Icons.wifi_off_rounded : Icons.warning_amber_rounded,
            color: const Color(0xFFB71C1C),
            size: 26,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodyLarge?.copyWith(
                color: const Color(0xFF7F0000),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            key: const Key('order_list_claim_error_dismiss_btn'),
            tooltip: 'Đóng cảnh báo',
            icon: const Icon(Icons.close_rounded),
            color: const Color(0xFF7F0000),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

class _SelectionSyncNoticeBanner extends StatelessWidget {
  const _SelectionSyncNoticeBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      key: const Key('order_list_sync_notice_banner'),
      width: double.infinity,
      color: const Color(0xFFFFF8E1),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.info_outline_rounded,
            color: Color(0xFF8D4E00),
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodyMedium?.copyWith(
                color: const Color(0xFF6B3A00),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Đóng thông báo',
            icon: const Icon(Icons.close_rounded),
            color: const Color(0xFF6B3A00),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

class _SelectedOrdersBottomBar extends StatelessWidget {
  const _SelectedOrdersBottomBar({
    required this.selectedOrders,
    required this.isClaiming,
    required this.onClear,
    required this.onStartDelivery,
  });

  final List<Order> selectedOrders;
  final bool isClaiming;
  final VoidCallback onClear;
  final ValueChanged<List<Order>> onStartDelivery;

  @override
  Widget build(BuildContext context) {
    final count = selectedOrders.length;
    if (count == 0) {
      return const SizedBox.shrink();
    }

    return Material(
      key: const Key('order_list_selection_bar'),
      elevation: 8,
      color: AppTheme.cardSurface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Row(
            children: <Widget>[
              IconButton.outlined(
                key: const Key('order_list_clear_selection_btn'),
                tooltip: 'Bỏ chọn tất cả',
                onPressed: isClaiming ? null : onClear,
                icon: const Icon(Icons.close_rounded),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('order_list_start_delivery_btn'),
                  onPressed:
                      isClaiming ? null : () => onStartDelivery(selectedOrders),
                  icon: isClaiming
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.two_wheeler_rounded),
                  label: Text(
                    isClaiming
                        ? 'Đang nhận $count đơn...'
                        : 'Bắt đầu giao $count đơn (Gần → Xa)',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
