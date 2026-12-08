import 'package:cached_network_image/cached_network_image.dart';
import 'package:flower_ship_app/core/location/nearest_neighbor.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:material_ui/material_ui.dart';

/// Elder-friendly active delivery stop card (`>= 16sp`, `>= 48dp` targets)
/// showing numbered route stop `1, 2, 3...`, red alert banner on mid-delivery
/// edits, flower thumbnail, banner text, and Directions / Complete / Return actions.
class DeliveryStopCard extends StatelessWidget {
  const DeliveryStopCard({
    super.key,
    required this.stop,
    required this.isSelected,
    required this.isBusy,
    required this.onTapCard,
    required this.onOpenDirections,
    required this.onCompleteDelivery,
    required this.onReturnToPending,
    required this.onAcknowledgeAlert,
  });

  final RoutedStop stop;
  final bool isSelected;
  final bool isBusy;
  final VoidCallback onTapCard;
  final VoidCallback onOpenDirections;
  final VoidCallback onCompleteDelivery;
  final VoidCallback onReturnToPending;
  final VoidCallback onAcknowledgeAlert;

  @override
  Widget build(BuildContext context) {
    final order = stop.order;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final flowerPalette = context.flowerTypePalette(order.flowerType);

    final alertMessage = (order.lastAlertMessage ?? '').trim();
    final hasAlert = alertMessage.isNotEmpty;
    final hasBanner = (order.bannerText ?? '').trim().isNotEmpty;
    final hasNote = (order.note ?? '').trim().isNotEmpty;
    final hasPhone = (order.recipientPhone ?? '').trim().isNotEmpty;
    final hasRecipient = (order.recipientName ?? '').trim().isNotEmpty;

    return Card(
      key: Key('delivery_stop_card_${order.id}'),
      elevation: isSelected || hasAlert ? 4 : 1.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: hasAlert
              ? const Color(0xFFB71C1C)
              : isSelected
                  ? colorScheme.primary
                  : flowerPalette.border,
          width: hasAlert || isSelected ? 2.5 : 1.4,
        ),
      ),
      color: AppTheme.cardSurface,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTapCard,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Prominent RED alert banner when seller edited banner/address/time
              if (hasAlert) ...<Widget>[
                Container(
                  key: Key('delivery_order_red_alert_${order.id}'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFB71C1C),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Icon(
                            Icons.notification_important_rounded,
                            color: Color(0xFFFFEB3B),
                            size: 26,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              alertMessage,
                              style: textTheme.bodyLarge?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          key: Key('delivery_order_ack_alert_${order.id}'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(
                              color: Colors.white,
                              width: 1.5,
                            ),
                          ),
                          onPressed: isBusy ? null : onAcknowledgeAlert,
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Đã xem cảnh báo'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // Header row: Stop Number Circle + Distance + Flower Type Badge
              Row(
                children: <Widget>[
                  Container(
                    key: Key('delivery_stop_number_${stop.stopNumber}_${order.id}'),
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: hasAlert
                          ? const Color(0xFFB71C1C)
                          : flowerPalette.foreground,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '${stop.stopNumber}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: flowerPalette.background,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: flowerPalette.border,
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                flowerPalette.icon,
                                color: flowerPalette.foreground,
                                size: 18,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                order.flowerType.label,
                                style: TextStyle(
                                  fontSize: kMinBodyFontSize,
                                  fontWeight: FontWeight.w700,
                                  color: flowerPalette.foreground,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (stop.legDistanceMeters != null)
                          Text(
                            stop.stopNumber == 1
                                ? 'Cách bạn ${formatDistance(stop.legDistanceMeters!)}'
                                : '+${formatDistance(stop.legDistanceMeters!)}',
                            style: textTheme.titleSmall?.copyWith(
                              color: colorScheme.primary,
                            ),
                          )
                        else
                          const Text(
                            'Chưa có ghim bản đồ',
                            style: TextStyle(
                              fontSize: kMinBodyFontSize,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF8D4E00),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Middle row: Flower thumbnail + Address, time, recipient, COD
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _DeliveryFlowerThumbnail(
                    photoUrl: order.flowerPhotoUrl,
                    palette: flowerPalette,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${formatShortScheduledTime(order.scheduledAt)} • ${order.deliveryTimeMode.label}',
                          style: textTheme.titleSmall?.copyWith(
                            color: colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          order.addressText,
                          style: textTheme.titleMedium,
                        ),
                        if (hasRecipient || hasPhone) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            <String>[
                              if (hasRecipient) order.recipientName!.trim(),
                              if (hasPhone) order.recipientPhone!.trim(),
                            ].join(' • '),
                            style: textTheme.bodyMedium,
                          ),
                        ],
                        const SizedBox(height: 8),
                        _DeliveryPaymentChip(order: order),
                      ],
                    ),
                  ),
                ],
              ),

              if (hasBanner) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: flowerPalette.background.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: flowerPalette.border,
                      width: 1.2,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.campaign_rounded,
                        color: flowerPalette.foreground,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Băng chữ: ${order.bannerText!.trim()}',
                          style: textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.highContrastInk,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (hasNote) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  'Ghi chú: ${order.note!.trim()}',
                  style: textTheme.bodyMedium,
                ),
              ],

              const SizedBox(height: 14),

              // Primary actions row (>= 48dp): Chỉ đường + Đã giao xong
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      key: Key('delivery_order_directions_btn_${order.id}'),
                      onPressed: isBusy ? null : onOpenDirections,
                      icon: const Icon(Icons.directions_rounded),
                      label: const Text('Chỉ đường'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: Key('delivery_order_complete_btn_${order.id}'),
                      onPressed: isBusy ? null : onCompleteDelivery,
                      icon: const Icon(Icons.check_circle_rounded),
                      label: const Text('Đã giao xong'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Secondary action (>= 48dp): Trả lại danh sách chờ
              TextButton.icon(
                key: Key('delivery_order_return_btn_${order.id}'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF7F0000),
                ),
                onPressed: isBusy ? null : onReturnToPending,
                icon: const Icon(Icons.undo_rounded),
                label: const Text('Trả lại danh sách chờ'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Urgent red alert card displayed when a seller cancels an order that the
/// shipper was already delivering (`PRD.md` UC-03).
class CancelledDeliveryAlertCard extends StatelessWidget {
  const CancelledDeliveryAlertCard({
    super.key,
    required this.order,
    required this.isBusy,
    required this.onDismiss,
  });

  final Order order;
  final bool isBusy;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reason = (order.cancelReason ?? '').trim().isNotEmpty
        ? order.cancelReason!.trim()
        : (order.lastAlertMessage ?? 'Người bán đã hủy đơn này.').trim();

    return Card(
      key: Key('delivery_cancelled_card_${order.id}'),
      color: const Color(0xFFFFEBEE),
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFB71C1C), width: 2.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(
                  Icons.cancel_rounded,
                  color: Color(0xFFB71C1C),
                  size: 28,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'KHẨN: ĐƠN ĐÃ BỊ HỦY',
                    style: textTheme.titleMedium?.copyWith(
                      color: const Color(0xFFB71C1C),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              order.addressText,
              style: textTheme.titleMedium?.copyWith(
                color: const Color(0xFF7F0000),
                decoration: TextDecoration.lineThrough,
                decorationColor: const Color(0xFFB71C1C),
                decorationThickness: 2.2,
              ),
            ),
            if ((order.bannerText ?? '').trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Băng chữ: ${order.bannerText!.trim()}',
                style: textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF7F0000),
                  decoration: TextDecoration.lineThrough,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Lý do hủy: $reason',
              style: textTheme.bodyLarge?.copyWith(
                color: const Color(0xFF7F0000),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: Key('delivery_cancelled_dismiss_btn_${order.id}'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB71C1C),
                foregroundColor: Colors.white,
              ),
              onPressed: isBusy ? null : onDismiss,
              icon: const Icon(Icons.check_rounded),
              label: const Text('Đã biết — Ẩn khỏi tuyến'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeliveryFlowerThumbnail extends StatelessWidget {
  const _DeliveryFlowerThumbnail({
    required this.photoUrl,
    required this.palette,
  });

  final String? photoUrl;
  final FlowerTypePalette palette;

  bool _isHttpUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority) {
      return false;
    }
    return uri.scheme == 'http' || uri.scheme == 'https';
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = (photoUrl ?? '').trim();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 82,
        height: 82,
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.border, width: 1.2),
        ),
        child: _isHttpUrl(trimmed)
            ? CachedNetworkImage(
                imageUrl: trimmed,
                fit: BoxFit.cover,
                memCacheWidth: 256,
                memCacheHeight: 256,
                maxWidthDiskCache: 320,
                maxHeightDiskCache: 320,
                placeholder: (context, url) => Center(
                  child: Icon(
                    palette.icon,
                    color: palette.foreground.withValues(alpha: 0.55),
                    size: 32,
                  ),
                ),
                errorWidget: (context, url, error) => Center(
                  child: Icon(
                    palette.icon,
                    color: palette.foreground,
                    size: 34,
                  ),
                ),
              )
            : Center(
                child: Icon(
                  palette.icon,
                  color: palette.foreground,
                  size: 34,
                ),
              ),
      ),
    );
  }
}

class _DeliveryPaymentChip extends StatelessWidget {
  const _DeliveryPaymentChip({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final isPaid = order.paymentStatus == PaymentStatus.paidTransfer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isPaid ? const Color(0xFFE8F5E9) : const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        isPaid ? 'Đã chuyển khoản' : 'Thu tiền mặt: ${order.formattedCodAmount}',
        style: TextStyle(
          fontSize: kMinBodyFontSize,
          fontWeight: FontWeight.w700,
          color: isPaid ? const Color(0xFF1B5E20) : const Color(0xFFB33200),
        ),
      ),
    );
  }
}
