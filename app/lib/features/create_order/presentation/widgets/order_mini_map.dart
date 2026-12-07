import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// Default map center (Nha Trang, matching `ARCHITECTURE.md` examples) used
/// before a location pin is chosen.
const LatLng kDefaultShopCenter = LatLng(12.2388, 109.1967);

/// Builds the Goong Map raster tile URL template from the compile-time
/// `GOONG_API_KEY` (`--dart-define=GOONG_API_KEY=...`).
String buildGoongRasterTileUrl(String apiKey) {
  final encodedKey = Uri.encodeQueryComponent(apiKey.trim());
  return 'https://tiles.goong.io/assets/goong_map_web/{z}/{x}/{y}.png?api_key=$encodedKey';
}

/// Friendly Vietnamese label describing where the order coordinates came from.
String coordSourceDisplayLabel(CoordSource source) {
  switch (source) {
    case CoordSource.zaloLink:
      return 'Ghim từ link Zalo';
    case CoordSource.savedPlace:
      return 'Từ Kho địa điểm quen';
    case CoordSource.mapSearch:
      return 'Từ tìm kiếm Goong Map';
    case CoordSource.shipperVerified:
      return 'Tọa độ cửa nhà đã chốt';
    case CoordSource.manualPin:
      return 'Chấm ghim tay trên bản đồ';
  }
}

/// Interactive mini `flutter_map` (Goong Map tiles) for verifying an extracted
/// delivery pin or dropping/adjusting a manual pin with 1 tap.
class OrderMiniMap extends ConsumerStatefulWidget {
  const OrderMiniMap({
    super.key,
    required this.selectedLocation,
    required this.coordSource,
    required this.enabled,
    required this.onManualPin,
    required this.onClearPin,
    this.initialCenter = kDefaultShopCenter,
  });

  final LatLng? selectedLocation;
  final CoordSource? coordSource;
  final bool enabled;
  final ValueChanged<LatLng> onManualPin;
  final VoidCallback onClearPin;
  final LatLng initialCenter;

  @override
  ConsumerState<OrderMiniMap> createState() => _OrderMiniMapState();
}

class _OrderMiniMapState extends ConsumerState<OrderMiniMap> {
  final MapController _mapController = MapController();

  @override
  void didUpdateWidget(covariant OrderMiniMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.selectedLocation;
    if (next != null && next != oldWidget.selectedLocation) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        try {
          _mapController.move(next, 16);
        } catch (_) {
          // Ignore if MapController is not yet attached to a laid-out FlutterMap.
        }
      });
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final env = ref.watch(appEnvProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final pin = widget.selectedLocation;

    return Card(
      key: const Key('create_order_mini_map_card'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 210,
            child: Stack(
              children: <Widget>[
                FlutterMap(
                  key: const Key('create_order_flutter_map'),
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: pin ?? widget.initialCenter,
                    initialZoom: pin != null ? 16 : 13.5,
                    minZoom: 5,
                    maxZoom: 19,
                    backgroundColor: const Color(0xFFE8F2EA),
                    onTap: widget.enabled
                        ? (tapPosition, point) => widget.onManualPin(point)
                        : null,
                  ),
                  children: <Widget>[
                    if (env.hasGoongApiKey)
                      TileLayer(
                        urlTemplate: buildGoongRasterTileUrl(env.goongApiKey),
                        userAgentPackageName: 'com.flowershop.shipapp',
                        maxZoom: 19,
                      ),
                    if (pin != null)
                      MarkerLayer(
                        markers: <Marker>[
                          Marker(
                            point: pin,
                            width: 48,
                            height: 48,
                            alignment: Alignment.topCenter,
                            child: Icon(
                              Icons.location_pin,
                              key: const Key('create_order_map_pin_icon'),
                              size: 46,
                              color: colorScheme.error,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                Positioned(
                  left: 10,
                  top: 10,
                  right: 10,
                  child: IgnorePointer(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colorScheme.outline.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Text(
                          env.hasGoongApiKey
                              ? 'Chạm lên bản đồ Goong để chấm hoặc dời ghim'
                              : 'Chạm lên bản đồ để chấm ghim tay (cần GOONG_API_KEY để tải nền)',
                          style: textTheme.labelSmall?.copyWith(
                            color: AppTheme.highContrastInk,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: pin != null
                ? Row(
                    children: <Widget>[
                      Icon(
                        Icons.my_location_rounded,
                        color: colorScheme.primary,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              widget.coordSource != null
                                  ? coordSourceDisplayLabel(widget.coordSource!)
                                  : 'Đã chọn tọa độ giao hoa',
                              key: const Key('create_order_coord_source_label'),
                              style: textTheme.titleSmall?.copyWith(
                                color: colorScheme.primary,
                              ),
                            ),
                            Text(
                              '${pin.latitude.toStringAsFixed(5)}, ${pin.longitude.toStringAsFixed(5)}',
                              key: const Key('create_order_coord_value_label'),
                              style: textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('create_order_clear_pin_button'),
                        onPressed: widget.enabled ? widget.onClearPin : null,
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Xóa ghim'),
                      ),
                    ],
                  )
                : Row(
                    children: <Widget>[
                      Icon(
                        Icons.touch_app_outlined,
                        color: colorScheme.outline,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Chưa có tọa độ ghim. Tìm địa chỉ phía trên hoặc chạm trực tiếp lên bản đồ.',
                          style: textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
