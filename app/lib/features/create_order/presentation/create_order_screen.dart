import 'package:material_ui/material_ui.dart';

/// Screen for creating a new order (15s flow) or editing an existing order.
class CreateOrderScreen extends StatelessWidget {
  const CreateOrderScreen({
    super.key,
    this.orderId,
    this.initialSharedText,
  });

  /// Non-null when editing an existing order (including `DELIVERING` orders).
  final String? orderId;

  /// Optional raw text shared from Zalo (`ACTION_SEND`).
  final String? initialSharedText;

  bool get isEditing => orderId != null && orderId!.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Sửa đơn hoa' : 'Tạo đơn hoa'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                isEditing
                    ? 'Đang chỉnh sửa đơn #$orderId'
                    : 'Màn hình tạo đơn hoa nhanh trong 15 giây.',
                style: textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
              if (initialSharedText != null &&
                  initialSharedText!.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  'Tin nhắn Zalo: $initialSharedText',
                  style: textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
