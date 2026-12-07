import 'dart:async';

import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/geo_search/goong_places_service.dart';
import 'package:flower_ship_app/core/models/firestore_parsing.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/core/zalo/zalo.dart';
import 'package:flower_ship_app/features/create_order/data/create_order_repository.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:flower_ship_app/features/create_order/presentation/create_order_controller.dart';
import 'package:flower_ship_app/features/create_order/presentation/widgets/order_mini_map.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

const List<String> _kQuickCancelReasons = <String>[
  'Khách báo hủy đơn',
  'Sai địa chỉ / không liên lạc được',
  'Khách đổi sang mẫu hoa khác',
];

/// Elder-friendly 15-second order creation (and edit shell) screen with
/// Zalo Share auto-fill, combined `saved_places` + Goong Places search, and
/// interactive mini Goong Map for checking or dropping manual pins.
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
  final _placeSearchController = TextEditingController();
  final _addressController = TextEditingController();
  final _phoneController = TextEditingController();
  final _recipientNameController = TextEditingController();
  final _noteController = TextEditingController();

  bool _isLocalSubmitting = false;
  Timer? _searchDebounceTimer;
  String? _lastConsumedRouteShareText;
  int? _lastConsumedPendingShareId;
  String? _loadedEditOrderId;
  CreateOrderController? _controllerRef;

  @override
  void initState() {
    super.initState();
    _controllerRef = ref.read(createOrderControllerProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (widget.isEditing) {
        unawaited(_loadEditingOrder(widget.orderId!.trim()));
      } else {
        if (ref.read(createOrderControllerProvider).isEditingMode) {
          ref.read(createOrderControllerProvider.notifier).resetForm();
        }
        _consumeIncomingZaloShares();
      }
    });
  }

  @override
  void didUpdateWidget(covariant CreateOrderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isEditing && widget.orderId != oldWidget.orderId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        unawaited(_loadEditingOrder(widget.orderId!.trim()));
      });
      return;
    }
    if (!widget.isEditing &&
        widget.initialSharedText != oldWidget.initialSharedText &&
        widget.initialSharedText != null &&
        widget.initialSharedText!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        _consumeIncomingZaloShares();
      });
    }
  }

  Future<void> _loadEditingOrder(String orderId) async {
    if (orderId.isEmpty || _loadedEditOrderId == orderId) {
      return;
    }
    // In uninitialized smoke/router tests without a repo override, skip
    // calling FirebaseFirestore.instance so the route shell renders cleanly.
    final bootstrap = ref.read(firebaseBootstrapResultProvider);
    final hasCustomRepo = _hasExplicitRepositoryOverride();
    if (!bootstrap.initialized && !hasCustomRepo) {
      return;
    }

    _loadedEditOrderId = orderId;
    final loaded = await ref
        .read(createOrderControllerProvider.notifier)
        .loadOrderForEdit(orderId);
    if (!mounted || loaded == null) {
      return;
    }
    _hydrateControllersFromOrder(loaded);
  }

  bool _hasExplicitRepositoryOverride() {
    try {
      ref.read(createOrderRepositoryProvider);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _hydrateControllersFromOrder(Order order) {
    _bannerController.text = order.bannerText ?? '';
    _addressController.text = order.addressText;
    _phoneController.text = order.recipientPhone ?? '';
    _recipientNameController.text = order.recipientName ?? '';
    _noteController.text = order.note ?? '';
    if (order.paymentStatus == PaymentStatus.unpaid && order.codAmount > 0) {
      _codController.text = formatVndDigits(order.codAmount);
    } else {
      _codController.clear();
    }
  }

  @override
  void dispose() {
    final editId = _loadedEditOrderId;
    final controller = _controllerRef;
    if (widget.isEditing && editId != null && controller != null) {
      Future<void>.microtask(() {
        try {
          controller.clearEditSessionIfMatching(editId);
        } catch (_) {
          // Safe no-op if ProviderScope was already disposed.
        }
      });
    }
    _searchDebounceTimer?.cancel();
    _bannerController.dispose();
    _codController.dispose();
    _placeSearchController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _recipientNameController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _consumeIncomingZaloShares() {
    if (widget.isEditing) {
      return;
    }
    final pending = ref.read(pendingZaloShareProvider);
    if (pending != null && pending.id != _lastConsumedPendingShareId) {
      _lastConsumedPendingShareId = pending.id;
      _lastConsumedRouteShareText = pending.rawText;
      ref.read(pendingZaloShareProvider.notifier).consume(pending.id);
      unawaited(_parseAndFillZaloText(pending.rawText));
      return;
    }

    final routeShared = widget.initialSharedText?.trim();
    if (routeShared != null &&
        routeShared.isNotEmpty &&
        routeShared != _lastConsumedRouteShareText) {
      _lastConsumedRouteShareText = routeShared;
      unawaited(_parseAndFillZaloText(routeShared));
    }
  }

  Future<void> _parseAndFillZaloText(String rawText) async {
    final result = await ref
        .read(createOrderControllerProvider.notifier)
        .applyZaloSharedText(rawText);
    if (!mounted || result == null) {
      return;
    }

    final extractedPhone = result.phone?.trim();
    if (extractedPhone != null && extractedPhone.isNotEmpty) {
      _phoneController.text = extractedPhone;
    }

    final cleanedNote = result.cleanedNote.trim();
    final isPhoneOnlyText =
        extractedPhone != null &&
        cleanedNote.replaceAll(RegExp(r'\D'), '') ==
            extractedPhone.replaceAll(RegExp(r'\D'), '');
    if (cleanedNote.isNotEmpty && !isPhoneOnlyText) {
      if (_addressController.text.trim().isEmpty) {
        _addressController.text = cleanedNote;
      } else if (_noteController.text.trim().isEmpty) {
        _noteController.text = cleanedNote;
      }
    }
  }

  void _onSearchQueryChanged(String value) {
    _searchDebounceTimer?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      ref.read(createOrderControllerProvider.notifier).clearPlaceSuggestions();
      return;
    }
    _searchDebounceTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) {
        return;
      }
      unawaited(
        ref.read(createOrderControllerProvider.notifier).searchPlaces(trimmed),
      );
    });
  }

  Future<void> _handleSelectSuggestion(PlaceSuggestion suggestion) async {
    FocusScope.of(context).unfocus();
    final outcome = await ref
        .read(createOrderControllerProvider.notifier)
        .selectPlaceSuggestion(suggestion);
    if (!mounted || outcome == null) {
      return;
    }

    _addressController.text = outcome.addressText;
    _placeSearchController.clear();

    if (outcome.phone != null &&
        outcome.phone!.trim().isNotEmpty &&
        _phoneController.text.trim().isEmpty) {
      _phoneController.text = outcome.phone!.trim();
    }
    if (outcome.recipientName != null &&
        outcome.recipientName!.trim().isNotEmpty &&
        _recipientNameController.text.trim().isEmpty) {
      _recipientNameController.text = outcome.recipientName!.trim();
    }
    if (outcome.note != null &&
        outcome.note!.trim().isNotEmpty &&
        _noteController.text.trim().isEmpty) {
      _noteController.text = outcome.note!.trim();
    }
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
      if (widget.isEditing) {
        final wasDelivering =
            ref.read(createOrderControllerProvider).isEditingDeliveringOrder;
        final updated = await ref
            .read(createOrderControllerProvider.notifier)
            .submitEditOrder(
              addressText: _addressController.text,
              bannerText: _bannerController.text,
              recipientName: _recipientNameController.text,
              recipientPhone: _phoneController.text,
              rawCodAmount: _codController.text,
              note: _noteController.text,
            );
        if (!mounted || updated == null) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              wasDelivering
                  ? 'Đã lưu thay đổi và gửi cảnh báo đỏ tới shipper!'
                  : 'Đã cập nhật đơn hoa thành công!',
            ),
          ),
        );
        return;
      }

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
      _placeSearchController.clear();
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

  Future<void> _handleOpenCancelDialog() async {
    final state = ref.read(createOrderControllerProvider);
    final order = state.editingOrder;
    if (order == null || !canModifyOrderStatus(order.status)) {
      return;
    }

    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _CancelOrderDialog(
        isDelivering: order.status == OrderStatus.delivering,
        assignedToName: order.assignedToName,
      ),
    );
    if (!mounted || reason == null || reason.trim().isEmpty) {
      return;
    }

    final cancelled = await ref
        .read(createOrderControllerProvider.notifier)
        .cancelEditingOrder(cancelReason: reason);
    if (!mounted || cancelled == null) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          order.status == OrderStatus.delivering
              ? 'Đã hủy đơn và bắn cảnh báo đỏ khẩn cấp tới shipper!'
              : 'Đã hủy đơn hoa thành công.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Handle warm-start Zalo shares arriving while this screen is already mounted.
    // Never steal a new Zalo share while editing an existing order.
    ref.listen<SharedZaloPayload?>(pendingZaloShareProvider, (previous, next) {
      if (widget.isEditing) {
        return;
      }
      if (next != null && next.id != _lastConsumedPendingShareId) {
        _lastConsumedPendingShareId = next.id;
        _lastConsumedRouteShareText = next.rawText;
        ref.read(pendingZaloShareProvider.notifier).consume(next.id);
        unawaited(_parseAndFillZaloText(next.rawText));
      }
    });

    final state = ref.watch(createOrderControllerProvider);
    final controller = ref.read(createOrderControllerProvider.notifier);
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final editingOrder = state.editingOrder;
    final isLockedTerminal =
        widget.isEditing &&
        editingOrder != null &&
        !canModifyOrderStatus(editingOrder.status);
    final inputsEnabled = !state.isBusy && !isLockedTerminal;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'Sửa đơn hoa' : 'Tạo đơn hoa'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 72),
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
                if (state.isLoadingOrder) ...<Widget>[
                  const _InlineProgressRow(
                    label: 'Đang tải thông tin đơn hoa...',
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.isEditing && state.isEditingDeliveringOrder) ...<Widget>[
                  _DeliveringUrgentAlertCallout(
                    assignedToName: editingOrder?.assignedToName,
                  ),
                  const SizedBox(height: 12),
                ],
                if (isLockedTerminal) ...<Widget>[
                  _TerminalOrderBanner(order: editingOrder),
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
                if (state.isParsingZalo) ...<Widget>[
                  const _InlineProgressRow(
                    label: 'Đang tách SĐT và tọa độ từ tin nhắn Zalo...',
                  ),
                  const SizedBox(height: 12),
                ],
                if (state.zaloWarningMessage != null) ...<Widget>[
                  _WarningBanner(
                    key: const Key('create_order_zalo_warning_banner'),
                    message: state.zaloWarningMessage!,
                    onDismiss: controller.clearZaloWarning,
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
                  enabled: inputsEnabled,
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
                  enabled: inputsEnabled,
                  minLines: 2,
                  maxLines: 3,
                  textInputAction: TextInputAction.next,
                  style: textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung băng chữ',
                    hintText:
                        'Ví dụ: Công ty XYZ kính viếng / Chúc mừng khai trương',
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
                  enabled: inputsEnabled,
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
                  enabled: inputsEnabled,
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

                // 6. Address search (saved_places + Goong) + Mini-map + Recipient
                _SectionHeader(
                  title: '6. Địa chỉ, bản đồ & người nhận',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('create_order_place_search_field'),
                  controller: _placeSearchController,
                  enabled: inputsEnabled,
                  textInputAction: TextInputAction.search,
                  style: textTheme.bodyLarge,
                  decoration: InputDecoration(
                    labelText: 'Tìm địa chỉ Goong hoặc Khách quen (SĐT / tên)',
                    hintText: 'Nhập tên đường, nhà hàng hoặc SĐT khách quen...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: state.isSearchingPlaces ||
                            state.isResolvingPlaceDetail
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2.5),
                            ),
                          )
                        : (_placeSearchController.text.isNotEmpty
                              ? IconButton(
                                  key: const Key('create_order_clear_search_btn'),
                                  tooltip: 'Xóa ô tìm kiếm',
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () {
                                    _placeSearchController.clear();
                                    controller.clearPlaceSuggestions();
                                    setState(() {});
                                  },
                                )
                              : null),
                  ),
                  onChanged: (value) {
                    setState(() {});
                    _onSearchQueryChanged(value);
                  },
                  onFieldSubmitted: (value) {
                    _searchDebounceTimer?.cancel();
                    unawaited(controller.searchPlaces(value));
                  },
                ),
                if (state.placeSearchWarning != null) ...<Widget>[
                  const SizedBox(height: 8),
                  _WarningBanner(
                    key: const Key('create_order_search_warning_banner'),
                    message: state.placeSearchWarning!,
                  ),
                ],
                if (state.placeSuggestions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  _PlaceSuggestionsList(
                    suggestions: state.placeSuggestions,
                    onTap: _handleSelectSuggestion,
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('create_order_address_field'),
                  controller: _addressController,
                  enabled: inputsEnabled,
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
                OrderMiniMap(
                  selectedLocation: state.selectedLatLng,
                  coordSource: state.coordSource,
                  enabled: inputsEnabled,
                  onManualPin: controller.setManualPin,
                  onClearPin: controller.clearLocation,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('create_order_phone_field'),
                  controller: _phoneController,
                  enabled: inputsEnabled,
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
                  enabled: inputsEnabled,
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
                  enabled: inputsEnabled,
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
                  onPressed: (!inputsEnabled || state.isParsingZalo)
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
                        : (widget.isEditing
                              ? (state.isEditingDeliveringOrder
                                    ? 'Lưu thay đổi & gửi cảnh báo đỏ'
                                    : 'Lưu thay đổi đơn')
                              : 'Tạo đơn & báo người nhà'),
                  ),
                ),
                if (widget.isEditing &&
                    state.canModifyEditingOrder) ...<Widget>[
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    key: const Key('edit_order_cancel_button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: FlowerTypeColors.urgentAlert.background,
                      side: BorderSide(
                        color: FlowerTypeColors.urgentAlert.background,
                        width: 1.8,
                      ),
                    ),
                    onPressed: state.isBusy ? null : _handleOpenCancelDialog,
                    icon: state.isCancelling
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          )
                        : const Icon(Icons.cancel_outlined),
                    label: Text(
                      state.isCancelling
                          ? 'Đang hủy đơn...'
                          : (state.isEditingDeliveringOrder
                                ? 'Hủy đơn khẩn (báo đỏ shipper)'
                                : 'Hủy đơn hoa'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeliveringUrgentAlertCallout extends StatelessWidget {
  const _DeliveringUrgentAlertCallout({this.assignedToName});

  final String? assignedToName;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    const alert = FlowerTypeColors.urgentAlert;
    final shipperLabel = (assignedToName ?? '').trim().isNotEmpty
        ? assignedToName!.trim()
        : 'người nhà';

    return Container(
      key: const Key('edit_order_delivering_warning'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: alert.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: alert.border, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.notifications_active_rounded,
            color: alert.foreground,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Đơn đang được $shipperLabel giao! Sửa băng chữ/địa chỉ/giờ giao hoặc hủy đơn sẽ bắn CẢNH BÁO ĐỎ khẩn cấp ngay tới máy shipper.',
              style: textTheme.bodyMedium?.copyWith(
                color: alert.foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TerminalOrderBanner extends StatelessWidget {
  const _TerminalOrderBanner({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final statusColors = FlowerTypeColors.forStatus(order.status);
    final message = order.status == OrderStatus.delivered
        ? 'Đơn hoa đã giao xong nên đã khóa chỉnh sửa và hủy đơn.'
        : 'Đơn hoa đã bị hủy${(order.cancelReason ?? '').isNotEmpty ? ' — Lý do: ${order.cancelReason}' : ''}. Không thể chỉnh sửa thêm.';

    return Container(
      key: const Key('edit_order_terminal_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: statusColors.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColors.border, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.lock_outline_rounded,
            color: statusColors.foreground,
            size: 26,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodyMedium?.copyWith(
                color: statusColors.foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CancelOrderDialog extends StatefulWidget {
  const _CancelOrderDialog({
    required this.isDelivering,
    this.assignedToName,
  });

  final bool isDelivering;
  final String? assignedToName;

  @override
  State<_CancelOrderDialog> createState() => _CancelOrderDialogState();
}

class _CancelOrderDialogState extends State<_CancelOrderDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reasonController = TextEditingController();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  void _confirm() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    Navigator.of(context).pop(_reasonController.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Xác nhận hủy đơn hoa'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (widget.isDelivering) ...<Widget>[
                Text(
                  'CẢNH BÁO: Đơn này đang được ${widget.assignedToName ?? 'shipper'} đi giao. Hủy đơn sẽ nổ chuông cảnh báo đỏ ngay lập tức!',
                  style: textTheme.bodyMedium?.copyWith(
                    color: FlowerTypeColors.urgentAlert.background,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _kQuickCancelReasons.map((preset) {
                  return ActionChip(
                    onPressed: () {
                      _reasonController.text = preset;
                    },
                    label: Text(preset),
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('cancel_order_reason_field'),
                controller: _reasonController,
                minLines: 2,
                maxLines: 3,
                autofocus: true,
                style: textTheme.bodyLarge,
                decoration: const InputDecoration(
                  labelText: 'Lý do hủy đơn *',
                  hintText: 'Nhập lý do hủy để báo cho shipper...',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Vui lòng nhập lý do hủy đơn hoa.';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          key: const Key('cancel_order_confirm_button'),
          style: FilledButton.styleFrom(
            backgroundColor: FlowerTypeColors.urgentAlert.background,
            foregroundColor: Colors.white,
          ),
          onPressed: _confirm,
          child: const Text('Xác nhận hủy đơn'),
        ),
      ],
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

class _InlineProgressRow extends StatelessWidget {
  const _InlineProgressRow({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    );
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

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({
    super.key,
    required this.message,
    this.onDismiss,
  });

  final String message;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFB300), width: 1.4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(
            Icons.warning_amber_rounded,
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
          if (onDismiss != null)
            IconButton(
              tooltip: 'Đóng thông báo',
              icon: const Icon(Icons.close_rounded, size: 20),
              color: const Color(0xFF6B3A00),
              onPressed: onDismiss,
            ),
        ],
      ),
    );
  }
}

class _PlaceSuggestionsList extends StatelessWidget {
  const _PlaceSuggestionsList({
    required this.suggestions,
    required this.onTap,
  });

  final List<PlaceSuggestion> suggestions;
  final ValueChanged<PlaceSuggestion> onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      key: const Key('create_order_place_suggestions_list'),
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: suggestions.length,
        separatorBuilder: (context, index) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = suggestions[index];
          return ListTile(
            key: Key('place_suggestion_${item.id}'),
            leading: Icon(
              item.isSavedPlace
                  ? Icons.bookmark_rounded
                  : Icons.location_on_rounded,
              color: item.isSavedPlace
                  ? colorScheme.primary
                  : const Color(0xFF1565C0),
              size: 28,
            ),
            title: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    item.title,
                    style: textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: item.isSavedPlace
                        ? const Color(0xFFE8F5E9)
                        : const Color(0xFFE3F2FD),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    item.isSavedPlace ? 'Khách quen' : 'Goong',
                    style: textTheme.labelSmall?.copyWith(
                      color: item.isSavedPlace
                          ? colorScheme.primary
                          : const Color(0xFF0D47A1),
                    ),
                  ),
                ),
              ],
            ),
            subtitle: Text(
              item.phone != null && item.phone!.trim().isNotEmpty
                  ? '${item.subtitle} • ${item.phone}'
                  : item.subtitle,
              style: textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => onTap(item),
          );
        },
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
              Text(
                'Đang nén ảnh mẫu hoa ≤ 250KB...',
                style: textTheme.bodyMedium,
              ),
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
