import 'package:cached_network_image/cached_network_image.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:material_ui/material_ui.dart';

/// Elder-friendly card displaying a single `PENDING` order with:
/// - Multi-select [Checkbox] (`>= 48dp` target) + full-card tap toggle
/// - Flower sample thumbnail via [CachedNetworkImage]
/// - Distinct high-contrast color badge for all 4 [FlowerType] values
/// - Prominent `bannerText`, scheduled time, address, COD/payment, and Edit action
class PendingOrderCard extends StatelessWidget {
  const PendingOrderCard({
    super.key,
    required this.order,
    required this.isSelected,
    required this.onToggleSelected,
    required this.onEditTap,
  });

  final Order order;
  final bool isSelected;
  final VoidCallback onToggleSelected;
  final VoidCallback onEditTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final flowerPalette = context.flowerTypePalette(order.flowerType);

    final hasBanner = (order.bannerText ?? '').trim().isNotEmpty;
    final hasNote = (order.note ?? '').trim().isNotEmpty;
    final hasPhone = (order.recipientPhone ?? '').trim().isNotEmpty;
    final hasRecipient = (order.recipientName ?? '').trim().isNotEmpty;

    return Card(
      key: Key('pending_order_card_${order.id}'),
      elevation: isSelected ? 3 : 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected ? colorScheme.primary : flowerPalette.border,
          width: isSelected ? 2.5 : 1.4,
        ),
      ),
      color: isSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.28)
          : AppTheme.cardSurface,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggleSelected,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Top row: Checkbox + Flower Type Color Badge + Scheduled Time + Edit
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: kMinTouchTargetSize,
                    height: kMinTouchTargetSize,
                    child: Checkbox(
                      key: Key('pending_order_checkbox_${order.id}'),
                      value: isSelected,
                      onChanged: (_) => onToggleSelected(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Container(
                      key: Key('pending_order_flower_badge_${order.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: flowerPalette.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: flowerPalette.border,
                          width: 1.4,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            flowerPalette.icon,
                            color: flowerPalette.foreground,
                            size: 20,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              order.flowerType.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kMinBodyFontSize,
                                fontWeight: FontWeight.w700,
                                color: flowerPalette.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: Key('pending_order_edit_btn_${order.id}'),
                    tooltip: 'Sửa hoặc hủy đơn',
                    icon: const Icon(Icons.edit_outlined),
                    color: colorScheme.primary,
                    onPressed: onEditTap,
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Middle row: Thumbnail (CachedNetworkImage) + Address, Time, Payment
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _FlowerSampleThumbnail(
                    photoUrl: order.flowerPhotoUrl,
                    palette: flowerPalette,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.schedule_rounded,
                              size: 20,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${formatShortScheduledTime(order.scheduledAt)} • ${order.deliveryTimeMode.label}',
                                style: textTheme.titleSmall?.copyWith(
                                  color: colorScheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          order.addressText,
                          style: textTheme.titleMedium,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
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
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: <Widget>[
                            _PaymentBadge(order: order),
                            if (!order.hasCoordinates)
                              _MissingCoordinatesBadge(orderId: order.id),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // Banner text callout (highlighted for wreaths/stands/baskets)
              if (hasBanner) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  key: Key('pending_order_banner_${order.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: flowerPalette.background.withValues(alpha: 0.7),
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Icon(
                      Icons.sticky_note_2_outlined,
                      size: 20,
                      color: Color(0xFF4A5B4E),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Ghi chú: ${order.note!.trim()}',
                        style: textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FlowerSampleThumbnail extends StatelessWidget {
  const _FlowerSampleThumbnail({
    required this.photoUrl,
    required this.palette,
  });

  static const int _memCacheDimensionPx = 256;
  static const int _diskCacheDimensionPx = 320;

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
    final trimmedUrl = (photoUrl ?? '').trim();
    final hasValidHttpUrl = _isHttpUrl(trimmedUrl);

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 86,
        height: 86,
        decoration: BoxDecoration(
          color: palette.background,
          border: Border.all(color: palette.border, width: 1.2),
          borderRadius: BorderRadius.circular(12),
        ),
        child: hasValidHttpUrl
            ? CachedNetworkImage(
                imageUrl: trimmedUrl,
                fit: BoxFit.cover,
                memCacheWidth: _memCacheDimensionPx,
                memCacheHeight: _memCacheDimensionPx,
                maxWidthDiskCache: _diskCacheDimensionPx,
                maxHeightDiskCache: _diskCacheDimensionPx,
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
                  size: 36,
                ),
              ),
      ),
    );
  }
}

class _MissingCoordinatesBadge extends StatelessWidget {
  const _MissingCoordinatesBadge({required this.orderId});

  final String orderId;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('pending_order_no_coords_$orderId'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE6A700), width: 1),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.location_off_rounded,
            size: 18,
            color: Color(0xFF8D4E00),
          ),
          SizedBox(width: 6),
          Text(
            'Chưa có ghim bản đồ',
            style: TextStyle(
              fontSize: kMinBodyFontSize,
              fontWeight: FontWeight.w700,
              color: Color(0xFF8D4E00),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentBadge extends StatelessWidget {
  const _PaymentBadge({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final isPaid = order.paymentStatus == PaymentStatus.paidTransfer;
    final bgColor = isPaid
        ? const Color(0xFFE8F5E9)
        : const Color(0xFFFFF3E0);
    final fgColor = isPaid
        ? const Color(0xFF1B5E20)
        : const Color(0xFFB33200);
    final label = isPaid
        ? 'Đã chuyển khoản'
        : 'Thu tiền mặt: ${order.formattedCodAmount}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isPaid ? Icons.verified_rounded : Icons.payments_rounded,
            size: 18,
            color: fgColor,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: kMinBodyFontSize,
                fontWeight: FontWeight.w700,
                color: fgColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
