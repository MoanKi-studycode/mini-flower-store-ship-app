import 'dart:math' as math;

import 'package:flower_ship_app/core/models/order.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// Mean Earth radius in meters used by the spherical Haversine formula.
const double kEarthRadiusMeters = 6371000.0;

/// Computes great-circle distance in meters between [a] and [b] using Haversine.
double haversineDistanceMeters(LatLng a, LatLng b) {
  if (a.latitude == b.latitude && a.longitude == b.longitude) {
    return 0.0;
  }

  final dLat = _degreesToRadians(b.latitude - a.latitude);
  final dLng = _degreesToRadians(b.longitude - a.longitude);
  final lat1 = _degreesToRadians(a.latitude);
  final lat2 = _degreesToRadians(b.latitude);

  final sinHalfLat = math.sin(dLat / 2);
  final sinHalfLng = math.sin(dLng / 2);

  final h =
      sinHalfLat * sinHalfLat +
      math.cos(lat1) * math.cos(lat2) * sinHalfLng * sinHalfLng;
  final clampedH = h.clamp(0.0, 1.0);
  final c = 2 * math.atan2(math.sqrt(clampedH), math.sqrt(1.0 - clampedH));

  return kEarthRadiusMeters * c;
}

/// Computes great-circle distance in kilometers between [a] and [b].
double haversineDistanceKm(LatLng a, LatLng b) =>
    haversineDistanceMeters(a, b) / 1000.0;

/// Formats distance for large-font delivery cards (e.g. `450 m` or `2.4 km`).
String formatDistance(double meters) {
  final safeMeters = meters.isFinite && meters > 0 ? meters : 0.0;
  if (safeMeters.round() < 1000) {
    return '${safeMeters.round()} m';
  }
  return '${(safeMeters / 1000.0).toStringAsFixed(1)} km';
}

/// One stop along a Nearest Neighbor delivery route.
@immutable
class RoutedStop {
  const RoutedStop({
    required this.order,
    required this.stopNumber,
    this.legDistanceMeters,
    this.cumulativeDistanceMeters,
  });

  final Order order;

  /// 1-based stop pin number (`1, 2, 3...`) rendered on Goong Map.
  final int stopNumber;

  /// Distance in meters from previous stop (or shipper GPS for stop 1).
  /// `null` when [order] has no coordinates.
  final double? legDistanceMeters;

  /// Cumulative route distance in meters from shipper origin.
  /// `null` when [order] has no coordinates.
  final double? cumulativeDistanceMeters;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is RoutedStop &&
            order == other.order &&
            stopNumber == other.stopNumber &&
            legDistanceMeters == other.legDistanceMeters &&
            cumulativeDistanceMeters == other.cumulativeDistanceMeters;
  }

  @override
  int get hashCode =>
      Object.hash(order, stopNumber, legDistanceMeters, cumulativeDistanceMeters);

  @override
  String toString() =>
      'RoutedStop(stopNumber: $stopNumber, orderId: ${order.id}, '
      'legDistanceMeters: $legDistanceMeters)';
}

/// Complete delivery route computed offline via Haversine + Nearest Neighbor.
@immutable
class PlannedDeliveryRoute {
  PlannedDeliveryRoute({
    required this.origin,
    required List<RoutedStop> stops,
    required this.totalDistanceMeters,
    required this.unlocatedCount,
  }) : stops = List<RoutedStop>.unmodifiable(stops);

  final LatLng origin;
  final List<RoutedStop> stops;
  final double totalDistanceMeters;
  final int unlocatedCount;

  List<Order> get orderedOrders =>
      stops.map((RoutedStop s) => s.order).toList(growable: false);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlannedDeliveryRoute &&
            origin == other.origin &&
            listEquals(stops, other.stops) &&
            totalDistanceMeters == other.totalDistanceMeters &&
            unlocatedCount == other.unlocatedCount;
  }

  @override
  int get hashCode => Object.hash(
    origin,
    Object.hashAll(stops),
    totalDistanceMeters,
    unlocatedCount,
  );

  @override
  String toString() =>
      'PlannedDeliveryRoute(stops: ${stops.length}, '
      'totalDistanceMeters: ${totalDistanceMeters.toStringAsFixed(1)}, '
      'unlocatedCount: $unlocatedCount)';
}

/// Orders [orders] from **Near -> Far** starting from shipper [origin] using
/// chained Haversine Nearest Neighbor (`O(N^2)`, fully offline).
///
/// Orders lacking coordinates are preserved at the end (sorted by `scheduledAt`)
/// so no delivery is ever dropped.
PlannedDeliveryRoute buildNearestNeighborRoute(
  LatLng origin,
  List<Order> orders,
) {
  if (orders.isEmpty) {
    return PlannedDeliveryRoute(
      origin: origin,
      stops: const <RoutedStop>[],
      totalDistanceMeters: 0.0,
      unlocatedCount: 0,
    );
  }

  const double tieEpsilonMeters = 1e-6;

  final remaining = <Order>[];
  final unlocated = <Order>[];

  for (final order in orders) {
    final lat = order.lat;
    final lng = order.lng;
    if (_isValidCoordinate(lat, lng)) {
      remaining.add(order);
    } else {
      unlocated.add(order);
    }
  }

  final stops = <RoutedStop>[];
  var current = origin;
  var cumulativeMeters = 0.0;

  while (remaining.isNotEmpty) {
    var bestIndex = 0;
    var bestDistance = double.infinity;

    for (var i = 0; i < remaining.length; i++) {
      final candidate = remaining[i];
      final candidatePos = LatLng(candidate.lat!, candidate.lng!);
      final distance = haversineDistanceMeters(current, candidatePos);

      final diff = distance - bestDistance;
      if (diff < -tieEpsilonMeters) {
        bestDistance = distance;
        bestIndex = i;
      } else if (diff.abs() <= tieEpsilonMeters &&
          _compareOrderTieBreak(candidate, remaining[bestIndex]) < 0) {
        bestDistance = distance;
        bestIndex = i;
      }
    }

    final chosen = remaining.removeAt(bestIndex);
    cumulativeMeters += bestDistance;
    stops.add(
      RoutedStop(
        order: chosen,
        stopNumber: stops.length + 1,
        legDistanceMeters: bestDistance,
        cumulativeDistanceMeters: cumulativeMeters,
      ),
    );
    current = LatLng(chosen.lat!, chosen.lng!);
  }

  unlocated.sort(_compareOrderTieBreak);
  for (final order in unlocated) {
    stops.add(
      RoutedStop(
        order: order,
        stopNumber: stops.length + 1,
      ),
    );
  }

  return PlannedDeliveryRoute(
    origin: origin,
    stops: stops,
    totalDistanceMeters: cumulativeMeters,
    unlocatedCount: unlocated.length,
  );
}

/// Returns [orders] sorted **Near -> Far** from [origin] via Nearest Neighbor.
///
/// Matches `ARCHITECTURE.md` Section 4.3 (`sortNearestToFarthest`).
List<Order> sortNearestToFarthest(LatLng origin, List<Order> orders) =>
    buildNearestNeighborRoute(origin, orders).orderedOrders;

double _degreesToRadians(double degrees) => degrees * (math.pi / 180.0);

bool _isValidCoordinate(double? lat, double? lng) =>
    lat != null &&
    lng != null &&
    lat.isFinite &&
    lng.isFinite &&
    lat >= -90 &&
    lat <= 90 &&
    lng >= -180 &&
    lng <= 180;

int _compareOrderTieBreak(Order a, Order b) {
  final timeCmp = a.scheduledAt.toUtc().compareTo(b.scheduledAt.toUtc());
  if (timeCmp != 0) {
    return timeCmp;
  }
  return a.id.compareTo(b.id);
}
