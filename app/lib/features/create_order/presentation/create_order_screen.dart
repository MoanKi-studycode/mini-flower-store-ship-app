import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:flower_ship_app/features/create_order/presentation/create_order_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// Elder-friendly 15-second order creation (and edit shell) screen.
class CreateOrderScreen extends ConsumerStatefulWidget {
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
  ConsumerState<CreateOrderScreen> createState() => _CreateOrderScreenState();
}

class _CreateOrderScreenState extends ConsumerState<CreateOrderScreen> {
  final _formKey = GlobalKey<FormState>();
  final _bannerController = TextEditingController();
  final _codController = TextEditingController();
  final _addressController = TextEditingController();
  final _phoneController = TextEditingController();
  final _recipientNameController = TextEditingController();
  final _noteController = TextEditingController();
  bool _isLocalSubmitting = false;

  @override
  void dispose() {
    _bannerController.dispose();
    _codController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _recipientNameController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _pickCustomDateTime(DateTime? currentCustom) async {
    final now = DateTime.now();
    final initial = currentCustom ?? now.add(const Duration(hours: 1));

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 14)),
      helpText: 'Chọn ngày giao hoa',
    );
    if (pickedDate == null || !mounted) {
      return;
    }

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: 'Chọn giờ giao hoa',
    );
    if (pickedTime == null || !mounted) {
      return;
    }

    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );

    ref.read(createOrderControllerProvider.notifier).selectDeliveryTimeMode(
      DeliveryTimeMode.custom,
      customScheduledAt: combined,
    );
  }

  void _applyQuickCodAmount(int amountVnd) {
    final formatted = formatVndDigits(amountVnd);
    _codController.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    ref.read(createOrderControllerProvider.notifier).clearError();
  }

  Future<void> _handleSubmit() async {
    if (_isLocalSubmitting) {
      return;
    }
    FocusScope.of(context).unfocus();
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      return;
    }

    _isLocalSubmitting = true;
    try {
      final created = await ref
          .read(createOrderControllerProvider.notifier)
          .submitOrder(
            addressText: _addressController.text,
            bannerText: _bannerController.text,
            recipientName: _recipientNameController.text,
            recipientPhone: _phoneController.text,
            rawCodAmount: _codController.text,
            note: _noteController.text,
          );

      if (!mounted || created == null) {
        return;
      }

      _bannerController.clear();
      _codController.clear();
      _addressController.clear();
      _phoneController.clear();
      _recipientNameController.clear();
      _noteController.clear();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã tạo đơn ${created.flowerType.label} thành công!',
          ),
        ),
      );
    } finally {
      _isLocalSubmitting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(createOrderControllerProvider);
    final controller = ref.read(createOrderControllerProvider.notifier);
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'Sửa đơn hoa' : 'Tạo đơn hoa'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (widget.isEditing) ...<Widget>[
                  _InfoCallout(
                    icon: Icons.edit_note_rounded,
                    text: 'Đang chỉnh sửa đơn #${widget.orderId}',
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.initialSharedText != null &&
                    widget.initialSharedText!.trim().isNotEmpty) ...<Widget>[
                  _InfoCallout(
                    icon: Icons.share_location_rounded,
                    text: 'Tin nhắn Zalo: ${widget.initialSharedText}',
                  ),
                  const SizedBox(height: 12),
                ],
                if (state.errorMessage != null) ...<Widget>[
                  _CreateOrderErrorBanner(message: state.errorMessage!),
                  const SizedBox(height: 14),
                ],

                // 1. 4 Flower Types
                _SectionHeader(
                  title: '1. Loại hoa',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _FlowerTypeSelector(
                  selected: state.flowerType,
                  enabled: !state.isSubmitting,
                  onSelected: controller.selectFlowerType,
                ),
                const SizedBox(height: 20),

                // 2. Banner text
                _SectionHeader(
                  title: '2. Băng chữ (tùy chọn)',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('create_order_banner_field'),
                  controller: _bannerController,
                  enabled: !state.isSubmitting,
                  minLines: 2,
                  maxLines: 3,
                  textInputAction: TextInputAction.next,
                  style: textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung băng chữ',
                    hintText: 'Ví dụ: Công ty XYZ kính viếng / Chúc mừng khai trương',
                    prefixIcon: Icon(Icons.campaign_outlined),
                  ),
                ),
                const SizedBox(height: 20),

                // 3. Flower sample photo (<= 250KB WebP)
                _SectionHeader(
                  title: '3. Ảnh mẫu hoa (nén ≤ 250KB)',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _FlowerPhotoSection(
                  state: state,
                  onPickCamera: () =>
                      controller.pickAndCompressPhoto(ImageSource.camera),
                  onPickGallery: () =>
                      controller.pickAndCompressPhoto(ImageSource.gallery),
                  onRemove: controller.removePhoto,
                ),
                const SizedBox(height: 20),

                // 4. Delivery time presets
                _SectionHeader(
                  title: '4. Thời gian giao',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _DeliveryTimeSelector(
                  selectedMode: state.deliveryTimeMode,
                  customScheduledAt: state.customScheduledAt,
                  enabled: !state.isSubmitting,
                  onSelectMode: (mode) {
                    if (mode == DeliveryTimeMode.custom) {
                      _pickCustomDateTime(state.customScheduledAt);
                    } else {
                      controller.selectDeliveryTimeMode(mode);
                    }
                  },
                ),
                const SizedBox(height: 20),

                // 5. Payment status & COD VND (int)
                _SectionHeader(
                  title: '5. Thanh toán',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _PaymentSection(
                  paymentStatus: state.paymentStatus,
                  codController: _codController,
                  enabled: !state.isSubmitting,
                  onSelectStatus: (status) {
                    controller.selectPaymentStatus(status);
                    if (status == PaymentStatus.paidTransfer) {
                      _codController.clear();
                    }
                  },
                  onQuickAmountTap: _applyQuickCodAmount,
                  onCodChanged: (_) => controller.clearError(),
                ),
                const SizedBox(height: 20),

                // 6. Delivery address & recipient
                _SectionHeader(
                  title: '6. Địa chỉ & người nhận',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('create_order_address_field'),
                  controller: _addressController,
                  enabled: !state.isSubmitting,
                  minLines: 2,
                  maxLines: 3,
                  textInputAction: TextInputAction.next,
                  style: textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    labelText: 'Địa chỉ giao hoa *',
                    hintText: 'Ví dụ: 23 Trần Phú, Nha Trang',
                    prefixIcon: Icon(Icons.location_on_outlined),
                  ),
                  onChanged: (_) => controller.clearError(),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Vui lòng nhập địa chỉ giao hoa.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('create_order_phone_field'),
                  controller: _phoneController,
                  enabled: !state.isSubmitting,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  style: textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    labelText: 'SĐT người nhận (tùy chọn)',
                    hintText: 'Nhập số điện thoại người nhận',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('create_order_recipient_field'),
                  controller: _recipientNameController,
                  enabled: !state.isSubmitting,
                  textInputAction: TextInputAction.next,
                  style: textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    labelText: 'Tên người nhận (tùy chọn)',
                    hintText: 'Ví dụ: Chú Bảy',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('create_order_note_field'),
                  controller: _noteController,
                  enabled: !state.isSubmitting,
                  minLines: 2,
                  maxLines: 3,
                  textInputAction: TextInputAction.done,
                  style: textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    labelText: 'Ghi chú giao hàng (tùy chọn)',
                    hintText: 'Ví dụ: Gọi trước khi tới 5 phút',
                    prefixIcon: Icon(Icons.sticky_note_2_outlined),
                  ),
                ),
                const SizedBox(height: 24),

                // Primary Save Button (>= 52dp)
                FilledButton.icon(
                  key: const Key('create_order_submit_button'),
                  onPressed: (state.isSubmitting || state.isCompressingPhoto)
                      ? null
                      : _handleSubmit,
                  icon: state.isSubmitting
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_outline_rounded),
                  label: Text(
                    state.isSubmitting
                        ? 'Đang lưu đơn hoa...'
                        : 'Tạo đơn & báo người nhà',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.style});

  final String title;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Text(title, style: style);
  }
}

class _InfoCallout extends StatelessWidget {
  const _InfoCallout({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.primary, width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, color: colorScheme.primary, size: 24),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _CreateOrderErrorBanner extends StatelessWidget {
  const _CreateOrderErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    const alertColors = FlowerTypeColors.urgentAlertSoft;

    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('create_order_error_banner'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: alertColors.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: alertColors.border, width: 1.5),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.error_outline_rounded,
              color: alertColors.foreground,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: textTheme.bodyMedium?.copyWith(
                  color: alertColors.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FlowerTypeSelector extends StatelessWidget {
  const _FlowerTypeSelector({
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  final FlowerType selected;
  final bool enabled;
  final ValueChanged<FlowerType> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: FlowerType.values.map((type) {
        final palette = context.flowerTypePalette(type);
        final isSelected = type == selected;
        return ChoiceChip(
          key: Key('flower_type_chip_${type.firestoreValue}'),
          selected: isSelected,
          onSelected: enabled ? (_) => onSelected(type) : null,
          showCheckmark: true,
          checkmarkColor: Colors.white,
          avatar: isSelected
              ? null
              : Icon(palette.icon, color: palette.foreground, size: 22),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              type.label,
              style: TextStyle(
                fontSize: kMinBodyFontSize,
                fontWeight: FontWeight.w700,
                color: isSelected ? Colors.white : palette.foreground,
              ),
            ),
          ),
          backgroundColor: palette.background,
          selectedColor: palette.badge,
          side: BorderSide(
            color: isSelected ? palette.badge : palette.border,
            width: isSelected ? 2 : 1.5,
          ),
        );
      }).toList(growable: false),
    );
  }
}

class _FlowerPhotoSection extends StatelessWidget {
  const _FlowerPhotoSection({
    required this.state,
    required this.onPickCamera,
    required this.onPickGallery,
    required this.onRemove,
  });

  final CreateOrderState state;
  final VoidCallback onPickCamera;
  final VoidCallback onPickGallery;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    if (state.isCompressingPhoto) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              const SizedBox(width: 14),
              Text('Đang nén ảnh mẫu hoa ≤ 250KB...', style: textTheme.bodyMedium),
            ],
          ),
        ),
      );
    }

    if (state.hasPhoto) {
      final sizeKb = ((state.photoSizeBytes ?? state.photoBytes!.length) / 1024)
          .ceil();
      return Card(
        key: const Key('create_order_photo_preview_card'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 180,
                  child: Image.memory(
                    state.photoBytes!,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) {
                      return ColoredBox(
                        color: colorScheme.primaryContainer,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.photo_rounded,
                                size: 48,
                                color: colorScheme.primary,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Ảnh mẫu hoa sẵn sàng tải lên',
                                style: textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Icon(
                    Icons.check_circle_rounded,
                    color: colorScheme.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Đã nén WebP: $sizeKb KB (≤ 250 KB)',
                      key: const Key('create_order_photo_size_label'),
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('create_order_retake_photo_button'),
                      onPressed: state.isSubmitting ? null : onPickCamera,
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('Chụp lại'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('create_order_remove_photo_button'),
                      onPressed: state.isSubmitting ? null : onRemove,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Xóa ảnh'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('create_order_camera_button'),
            onPressed: state.isSubmitting ? null : onPickCamera,
            icon: const Icon(Icons.camera_alt_rounded),
            label: const Text('Chụp ảnh mẫu'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('create_order_gallery_button'),
            onPressed: state.isSubmitting ? null : onPickGallery,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Chọn từ máy'),
          ),
        ),
      ],
    );
  }
}

class _DeliveryTimeSelector extends StatelessWidget {
  const _DeliveryTimeSelector({
    required this.selectedMode,
    required this.customScheduledAt,
    required this.enabled,
    required this.onSelectMode,
  });

  final DeliveryTimeMode selectedMode;
  final DateTime? customScheduledAt;
  final bool enabled;
  final ValueChanged<DeliveryTimeMode> onSelectMode;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: DeliveryTimeMode.values.map((mode) {
            final isSelected = mode == selectedMode;
            return ChoiceChip(
              key: Key('delivery_time_chip_${mode.firestoreValue}'),
              selected: isSelected,
              onSelected: enabled ? (_) => onSelectMode(mode) : null,
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  mode.label,
                  style: TextStyle(
                    fontSize: kMinBodyFontSize,
                    fontWeight: FontWeight.w700,
                    color: isSelected
                        ? colorScheme.onPrimary
                        : colorScheme.onSurface,
                  ),
                ),
              ),
              selectedColor: colorScheme.primary,
            );
          }).toList(growable: false),
        ),
        if (selectedMode == DeliveryTimeMode.custom &&
            customScheduledAt != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            'Giờ giao đã chọn: ${formatShortScheduledTime(customScheduledAt!)}',
            key: const Key('create_order_custom_time_label'),
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
  }
}

class _PaymentSection extends StatelessWidget {
  const _PaymentSection({
    required this.paymentStatus,
    required this.codController,
    required this.enabled,
    required this.onSelectStatus,
    required this.onQuickAmountTap,
    required this.onCodChanged,
  });

  final PaymentStatus paymentStatus;
  final TextEditingController codController;
  final bool enabled;
  final ValueChanged<PaymentStatus> onSelectStatus;
  final ValueChanged<int> onQuickAmountTap;
  final ValueChanged<String> onCodChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isUnpaid = paymentStatus == PaymentStatus.unpaid;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: PaymentStatus.values.map((status) {
            final isSelected = status == paymentStatus;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  right: status == PaymentStatus.paidTransfer ? 6 : 0,
                  left: status == PaymentStatus.unpaid ? 6 : 0,
                ),
                child: isSelected
                    ? FilledButton.icon(
                        key: Key('payment_status_${status.firestoreValue}'),
                        onPressed: enabled ? () => onSelectStatus(status) : null,
                        icon: Icon(
                          status == PaymentStatus.paidTransfer
                              ? Icons.account_balance_rounded
                              : Icons.payments_rounded,
                        ),
                        label: Text(status.label),
                      )
                    : OutlinedButton.icon(
                        key: Key('payment_status_${status.firestoreValue}'),
                        onPressed: enabled ? () => onSelectStatus(status) : null,
                        icon: Icon(
                          status == PaymentStatus.paidTransfer
                              ? Icons.account_balance_outlined
                              : Icons.payments_outlined,
                        ),
                        label: Text(status.label),
                      ),
              ),
            );
          }).toList(growable: false),
        ),
        const SizedBox(height: 12),
        if (isUnpaid) ...<Widget>[
          TextFormField(
            key: const Key('create_order_cod_field'),
            controller: codController,
            enabled: enabled,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            inputFormatters: const <TextInputFormatter>[
              VndThousandsInputFormatter(),
            ],
            style: textTheme.titleMedium,
            decoration: const InputDecoration(
              labelText: 'Số tiền thu hộ (VND) *',
              hintText: 'Ví dụ: 800.000',
              prefixIcon: Icon(Icons.payments_outlined),
              suffixText: 'đ',
            ),
            onChanged: onCodChanged,
            validator: (value) {
              if (!isUnpaid) {
                return null;
              }
              final parsed = parseVndInput(value ?? '');
              if (parsed == null || parsed <= 0) {
                return 'Vui lòng nhập số tiền thu hộ > 0đ (hoặc chọn Đã CK).';
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: kQuickCodAmountsVnd.map((amount) {
              return ActionChip(
                key: Key('quick_cod_$amount'),
                onPressed: enabled ? () => onQuickAmountTap(amount) : null,
                label: Text(formatVndAmount(amount)),
              );
            }).toList(growable: false),
          ),
        ] else
          Container(
            key: const Key('create_order_paid_transfer_note'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFE8F5E9),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colorScheme.primary, width: 1.2),
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.verified_rounded, color: colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Khách đã chuyển khoản — Không thu tiền mặt (0đ).',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
