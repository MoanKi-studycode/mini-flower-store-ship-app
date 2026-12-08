import 'dart:io';

import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/features/delivery_map/presentation/delivery_map_controller.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// User inputs collected in [CompleteDeliveryDialog].
@immutable
class CompleteDeliverySubmission {
  const CompleteDeliverySubmission({
    this.podPhotoFile,
    required this.saveDoorstepToSavedPlaces,
    this.customPlaceName,
  });

  final File? podPhotoFile;
  final bool saveDoorstepToSavedPlaces;
  final String? customPlaceName;
}

/// Elder-friendly modal dialog for marking an order as `DELIVERED`, capturing
/// an optional Proof-of-Delivery (POD) photo (queued offline-safe via
/// `pending_upload_queue`), and optionally saving verified doorstep coordinates
/// into `saved_places`.
class CompleteDeliveryDialog extends StatefulWidget {
  const CompleteDeliveryDialog({
    super.key,
    required this.order,
    required this.hasAvailableDoorstepCoord,
    required this.pickPodPhoto,
  });

  final Order order;
  final bool hasAvailableDoorstepCoord;
  final PodPhotoPicker pickPodPhoto;

  @override
  State<CompleteDeliveryDialog> createState() => _CompleteDeliveryDialogState();
}

class _CompleteDeliveryDialogState extends State<CompleteDeliveryDialog> {
  File? _podFile;
  bool _isPickingPhoto = false;
  bool _saveDoorstep = false;
  late final TextEditingController _placeNameController;

  @override
  void initState() {
    super.initState();
    final defaultName = (widget.order.recipientName ?? '').trim().isNotEmpty
        ? widget.order.recipientName!.trim()
        : widget.order.addressText.trim();
    _placeNameController = TextEditingController(text: defaultName);
  }

  @override
  void dispose() {
    _placeNameController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    if (_isPickingPhoto) {
      return;
    }
    setState(() => _isPickingPhoto = true);
    try {
      final picked = await widget.pickPodPhoto(source);
      if (!mounted) {
        return;
      }
      if (picked != null) {
        setState(() => _podFile = picked);
      }
    } finally {
      if (mounted) {
        setState(() => _isPickingPhoto = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      key: const Key('complete_delivery_dialog'),
      title: const Text('Xác nhận đã giao xong'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              widget.order.addressText,
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: 12),

            // POD Photo capture controls
            Text(
              'Ảnh bằng chứng giao xong (tùy chọn):',
              style: textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('pod_camera_btn'),
                  onPressed: _isPickingPhoto
                      ? null
                      : () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_rounded),
                  label: const Text('Chụp ảnh POD'),
                ),
                OutlinedButton.icon(
                  key: const Key('pod_gallery_btn'),
                  onPressed: _isPickingPhoto
                      ? null
                      : () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Chọn từ máy'),
                ),
              ],
            ),
            if (_podFile != null) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                key: const Key('pod_selected_file_badge'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF1B5E20),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Đã chọn ảnh POD (sẽ tự nén ≤ 250KB & đồng bộ)',
                        style: textTheme.bodyMedium?.copyWith(
                          color: const Color(0xFF1B5E20),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Bỏ ảnh đã chọn',
                      onPressed: () => setState(() => _podFile = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Mất sóng 4G vẫn giao xong bình thường; ảnh POD sẽ tự tải lên ngay khi có mạng lại.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),

            const Divider(height: 24),

            // Optional doorstep coordinate save to saved_places (UC-04)
            CheckboxListTile(
              key: const Key('pod_save_doorstep_checkbox'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _saveDoorstep,
              onChanged: widget.hasAvailableDoorstepCoord
                  ? (value) => setState(() => _saveDoorstep = value ?? false)
                  : null,
              title: const Text(
                'Cập nhật tọa độ cửa nhà vào Kho địa điểm quen',
              ),
              subtitle: widget.hasAvailableDoorstepCoord
                  ? null
                  : const Text(
                      'Cần có GPS hoặc tọa độ đơn hàng để lưu vào kho.',
                    ),
            ),
            if (_saveDoorstep) ...<Widget>[
              const SizedBox(height: 8),
              TextField(
                key: const Key('pod_saved_place_name_field'),
                controller: _placeNameController,
                decoration: const InputDecoration(
                  labelText: 'Tên địa điểm quen',
                  hintText: 'VD: Nhà hàng Tiệc cưới ABC',
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('pod_cancel_btn'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton.icon(
          key: const Key('pod_confirm_complete_btn'),
          onPressed: () {
            Navigator.of(context).pop(
              CompleteDeliverySubmission(
                podPhotoFile: _podFile,
                saveDoorstepToSavedPlaces: _saveDoorstep,
                customPlaceName: _saveDoorstep
                    ? _placeNameController.text.trim()
                    : null,
              ),
            );
          },
          icon: const Icon(Icons.check_circle_rounded),
          label: const Text('Đã giao xong'),
        ),
      ],
    );
  }
}
