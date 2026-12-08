import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flower_ship_app/core/location/nearest_neighbor.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/presentation/widgets/order_mini_map.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// Interactive Goong Map (`flutter_map`) displaying the shipper's GPS origin,
/// a route polyline, and numbered `1, 2, 3...` delivery stop pins sorted
/// **Near -> Far**.
class GoongRouteMap extends ConsumerStatefulWidget {
  const GoongRouteMap({
    super.key,
    required this.route,
    required this.hasLiveGps,
    required this.isLocating,
    required this.selectedStopOrderId,
    required this.onSelectStop,
    required this.onRefreshGps,
  });

  final PlannedDeliveryRoute route;
  final bool hasLiveGps;
  final bool isLocating;
  final String? selectedStopOrderId;
  final ValueChanged<String> onSelectStop;
  final VoidCallback onRefreshGps;

  @override
  ConsumerState<GoongRouteMap> createState() => _GoongRouteMapState();
}

class _GoongRouteMapState extends ConsumerState<GoongRouteMap> {
  final MapController _mapController = MapController();

  @override
  void didUpdateWidget(covariant GoongRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectedId = widget.selectedStopOrderId;
    if (selectedId != null && selectedId != oldWidget.selectedStopOrderId) {
      for (final stop in widget.route.stops) {
        if (stop.order.id == selectedId && stop.order.hasCoordinates) {
          _safeMoveTo(LatLng(stop.order.lat!, stop.order.lng!), 16);
          break;
        }
      }
    } else if (widget.route.origin != oldWidget.route.origin) {
      final points = <LatLng>[
        widget.route.origin,
        for (final stop in widget.route.stops)
          if (stop.order.hasCoordinates)
            LatLng(stop.order.lat!, stop.order.lng!),
      ];
      if (points.length >= 2) {
        _safeFitBounds(points);
      } else {
        _safeMoveTo(widget.route.origin, 14);
      }
    }
  }

  void _safeFitBounds(List<LatLng> points) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      try {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(points),
            padding: const EdgeInsets.all(44),
            maxZoom: 16,
          ),
        );
      } catch (_) {
        // Ignore if MapController is not yet attached.
      }
    });
  }

  void _safeMoveTo(LatLng target, double zoom) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      try {
        _mapController.move(target, zoom);
      } catch (_) {
        // Ignore if MapController is not yet attached.
      }
    });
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
    final route = widget.route;

    final locatedStops = route.stops
        .where((stop) => stop.order.hasCoordinates)
        .toList(growable: false);

    final polylinePoints = <LatLng>[
      route.origin,
      for (final stop in locatedStops) LatLng(stop.order.lat!, stop.order.lng!),
    ];

    final initialCenter = locatedStops.isNotEmpty && !widget.hasLiveGps
        ? LatLng(locatedStops.first.order.lat!, locatedStops.first.order.lng!)
        : route.origin;

    final CameraFit? initialCameraFit = polylinePoints.length >= 2
        ? CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(polylinePoints),
            padding: const EdgeInsets.all(44),
            maxZoom: 16,
          )
        : null;

    return SizedBox(
      key: const Key('delivery_goong_map_container'),
      height: 250,
      child: Stack(
        children: <Widget>[
          FlutterMap(
            key: const Key('delivery_flutter_map'),
            mapController: _mapController,
            options: MapOptions(
              initialCenter: initialCenter,
              initialZoom: 13.8,
              initialCameraFit: initialCameraFit,
              minZoom: 5,
              maxZoom: 19,
              backgroundColor: const Color(0xFFE8F2EA),
            ),
            children: <Widget>[
              if (env.hasGoongApiKey)
                TileLayer(
                  urlTemplate: buildGoongRasterTileUrl(env.goongApiKey),
                  userAgentPackageName: 'com.flowershop.shipapp',
                  maxZoom: 19,
                ),
              if (polylinePoints.length >= 2)
                PolylineLayer(
                  polylines: <Polyline>[
                    Polyline(
                      points: polylinePoints,
                      color: colorScheme.primary.withValues(alpha: 0.8),
                      strokeWidth: 4.5,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: <Marker>[
                  // Shipper current GPS (or default shop center) marker
                  Marker(
                    point: route.origin,
                    width: 36,
                    height: 36,
                    child: Container(
                      key: const Key('delivery_map_origin_marker'),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1565C0),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: Color(0x44000000),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.navigation_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                  // Numbered 1, 2, 3... stop pins sorted Near -> Far
                  for (final stop in locatedStops)
                    _buildNumberedStopMarker(
                      context: context,
                      stop: stop,
                      isSelected: widget.selectedStopOrderId == stop.order.id,
                    ),
                ],
              ),
            ],
          ),
          // Top-left route distance summary chip
          Positioned(
            left: 10,
            top: 10,
            child: Container(
              key: const Key('delivery_map_summary_chip'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.35),
                ),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                locatedStops.isEmpty
                    ? 'Tuyến Gần → Xa (${route.stops.length} đơn)'
                    : 'Gần → Xa: ${route.stops.length} điểm • ${formatDistance(route.totalDistanceMeters)}',
                style: textTheme.labelLarge?.copyWith(
                  color: AppTheme.highContrastInk,
                ),
              ),
            ),
          ),
          // Bottom-right GPS refresh button (>= 48dp touch target)
          Positioned(
            right: 10,
            bottom: 10,
            child: FilledButton.icon(
              key: const Key('delivery_map_refresh_gps_btn'),
              onPressed: widget.isLocating ? null : widget.onRefreshGps,
              icon: widget.isLocating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.my_location_rounded),
              label: Text(widget.isLocating ? 'Đang định vị...' : 'Sắp lại GPS'),
            ),
          ),
        ],
      ),
    );
  }

  Marker _buildNumberedStopMarker({
    required BuildContext context,
    required RoutedStop stop,
    required bool isSelected,
  }) {
    final palette = context.flowerTypePalette(stop.order.flowerType);
    final hasAlert = (stop.order.lastAlertMessage ?? '').trim().isNotEmpty;
    final size = isSelected ? 48.0 : 40.0;

    return Marker(
      point: LatLng(stop.order.lat!, stop.order.lng!),
      width: size,
      height: size,
      child: GestureDetector(
        key: Key('delivery_map_pin_${stop.stopNumber}_${stop.order.id}'),
        onTap: () => widget.onSelectStop(stop.order.id),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: hasAlert ? const Color(0xFFB71C1C) : palette.foreground,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? const Color(0xFFFFD600) : Colors.white,
                  width: isSelected ? 3.5 : 2.5,
                ),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                '${stop.stopNumber}',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isSelected ? 18 : 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (hasAlert)
              const Positioned(
                top: -3,
                right: -3,
                child: Icon(
                  Icons.warning_rounded,
                  color: Color(0xFFFFD600),
                  size: 18,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
