import 'package:flower_ship_app/core/geo_search/goong_places_service.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/features/create_order/presentation/widgets/order_mini_map.dart';
import 'package:flower_ship_app/features/saved_places/data/saved_places_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// Elder-friendly dialog for adding or editing a long-term [SavedPlace] with
/// Goong Map pin selection and optional Goong address lookup.
class SavedPlaceFormDialog extends ConsumerStatefulWidget {
  const SavedPlaceFormDialog({
    super.key,
    this.existing,
  });

  final SavedPlace? existing;

  @override
  ConsumerState<SavedPlaceFormDialog> createState() =>
      _SavedPlaceFormDialogState();
}

class _SavedPlaceFormDialogState extends ConsumerState<SavedPlaceFormDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _addressController;
  late final TextEditingController _noteController;

  LatLng? _selectedLocation;
  CoordSource _coordSource = CoordSource.manualPin;
  String? _validationError;
  bool _isLookingUpAddress = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.placeName ?? '');
    _phoneController = TextEditingController(text: existing?.phone ?? '');
    _addressController = TextEditingController(
      text: existing?.addressText ?? '',
    );
    _noteController = TextEditingController(text: existing?.note ?? '');
    if (existing != null) {
      _selectedLocation = LatLng(existing.lat, existing.lng);
      _coordSource = existing.coordSource ?? CoordSource.savedPlace;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _lookupAddressOnGoong() async {
    final query = _addressController.text.trim();
    if (query.isEmpty) {
      setState(() {
        _validationError = 'Vui lòng nhập địa chỉ trước khi tìm tọa độ.';
      });
      return;
    }

    setState(() {
      _isLookingUpAddress = true;
      _validationError = null;
    });

    try {
      final service = ref.read(goongPlacesServiceProvider);
      final searchResult = await service.searchPlaces(query);
      if (!mounted) {
        return;
      }

      if (searchResult.suggestions.isEmpty) {
        setState(() {
          _isLookingUpAddress = false;
          _validationError =
              'Không tìm thấy tọa độ từ Goong. Bạn có thể chạm trực tiếp lên bản đồ để chấm ghim.';
        });
        return;
      }

      final first = searchResult.suggestions.first;
      if (first.location != null) {
        setState(() {
          _selectedLocation = first.location;
          _coordSource = first.coordSource;
          _isLookingUpAddress = false;
        });
        return;
      }

      final detailResult = await service.getPlaceDetail(first.id);
      if (!mounted) {
        return;
      }
      if (detailResult.detail != null) {
        setState(() {
          _selectedLocation = detailResult.detail!.location;
          _coordSource = CoordSource.mapSearch;
          _isLookingUpAddress = false;
        });
      } else {
        setState(() {
          _isLookingUpAddress = false;
          _validationError =
              'Chưa lấy được tọa độ chi tiết. Hãy chạm trực tiếp lên bản đồ để chấm ghim.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLookingUpAddress = false;
          _validationError =
              'Không thể kết nối Goong lúc này. Hãy chạm trực tiếp lên bản đồ để chấm ghim.';
        });
      }
    }
  }

  void _submit() {
    final placeName = _nameController.text.trim();
    final addressText = _addressController.text.trim();
    final pin = _selectedLocation;

    if (placeName.isEmpty) {
      setState(() {
        _validationError = 'Vui lòng nhập tên địa điểm hoặc tên khách quen.';
      });
      return;
    }
    if (addressText.isEmpty) {
      setState(() {
        _validationError = 'Vui lòng nhập địa chỉ chi tiết.';
      });
      return;
    }
    if (pin == null) {
      setState(() {
        _validationError =
            'Vui lòng chạm lên bản đồ để chấm ghim tọa độ giao hoa.';
      });
      return;
    }

    Navigator.of(context).pop(
      SavedPlaceDraft(
        placeName: placeName,
        addressText: addressText,
        phone: _phoneController.text.trim(),
        note: _noteController.text.trim(),
        lat: pin.latitude,
        lng: pin.longitude,
        coordSource: _coordSource,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      key: const Key('saved_place_form_dialog'),
      title: Text(
        _isEditing ? 'Sửa địa điểm quen' : 'Thêm địa điểm quen mới',
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_validationError != null) ...<Widget>[
                Container(
                  key: const Key('saved_place_form_error'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFEBEE),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _validationError!,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const Key('saved_place_name_field'),
                controller: _nameController,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Tên địa điểm / Khách quen *',
                  hintText: 'VD: Nhà hàng Tiệc cưới ABC',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('saved_place_phone_field'),
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Số điện thoại',
                  hintText: 'VD: 0905123456',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('saved_place_address_field'),
                controller: _addressController,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Địa chỉ chi tiết *',
                  hintText: 'VD: 23 Trần Phú, Nha Trang',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('saved_place_goong_lookup_btn'),
                onPressed: _isLookingUpAddress ? null : _lookupAddressOnGoong,
                icon: _isLookingUpAddress
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.search_rounded),
                label: Text(
                  _isLookingUpAddress
                      ? 'Đang tìm tọa độ...'
                      : 'Tìm tọa độ từ địa chỉ (Goong)',
                ),
              ),
              const SizedBox(height: 12),
              OrderMiniMap(
                selectedLocation: _selectedLocation,
                coordSource: _selectedLocation != null ? _coordSource : null,
                enabled: true,
                onManualPin: (point) {
                  setState(() {
                    _selectedLocation = point;
                    _coordSource = CoordSource.manualPin;
                    _validationError = null;
                  });
                },
                onClearPin: () {
                  setState(() {
                    _selectedLocation = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('saved_place_note_field'),
                controller: _noteController,
                minLines: 1,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Ghi chú giao hàng',
                  hintText: 'VD: Giao cổng phụ bên hông',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('saved_place_cancel_btn'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton.icon(
          key: const Key('saved_place_save_btn'),
          onPressed: _submit,
          icon: const Icon(Icons.save_rounded),
          label: Text(_isEditing ? 'Cập nhật' : 'Lưu địa điểm'),
        ),
      ],
    );
  }
}
