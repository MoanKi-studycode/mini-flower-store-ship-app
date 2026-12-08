import 'dart:io';

import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/location/nearest_neighbor.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/media/pending_upload_queue.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/navigation/gmaps_launcher.dart';
import 'package:flower_ship_app/features/create_order/presentation/widgets/order_mini_map.dart';
import 'package:flower_ship_app/features/delivery_map/data/delivery_repository.dart';
import 'package:flower_ship_app/features/delivery_map/data/shipper_location_service.dart';
import 'package:flower_ship_app/features/order_list/presentation/order_list_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

/// Injectable camera/gallery POD photo picker for testing without platform channels.
typedef PodPhotoPicker = Future<File?> Function(ImageSource source);

Future<File?> _defaultPickPodPhoto(ImageSource source) async {
  final picked = await ImagePicker().pickImage(source: source);
  if (picked == null || picked.path.trim().isEmpty) {
    return null;
  }
  return File(picked.path);
}

/// Riverpod provider for picking Proof-of-Delivery (POD) photos.
final podPhotoPickerProvider = Provider<PodPhotoPicker>(
  (ref) => _defaultPickPodPhoto,
);

/// Riverpod provider for foreground GPS location lookup. Override in tests.
final shipperLocationFetcherProvider = Provider<ShipperLocationFetcher>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  if (!bootstrap.initialized) {
    return () async => null;
  }
  final service = ShipperLocationService();
  return service.getCurrentLocation;
});

/// Riverpod provider for [DeliveryRepository]. Override in tests.
final deliveryRepositoryProvider = Provider<DeliveryRepository>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  return DeliveryRepository(
    firestore: bootstrap.initialized
        ? ref.watch(firebaseFirestoreProvider)
        : null,
    pendingUploadQueue: bootstrap.initialized
        ? ref.watch(pendingUploadQueueProvider)
        : null,
    imageCompressor: ref.watch(imageCompressorProvider),
  );
});

/// Realtime stream of active `DELIVERING` and unacknowledged mid-delivery
/// `CANCELLED` orders assigned to the signed-in shipper.
final assignedOrdersStreamProvider = StreamProvider<AssignedDeliverySnapshot>((
  ref,
) {
  final member = ref.watch(currentClaimingMemberProvider);
  final shipperUid = member?.uid.trim() ?? '';
  if (shipperUid.isEmpty) {
    return Stream<AssignedDeliverySnapshot>.value(
      AssignedDeliverySnapshot(
        deliveringOrders: const <Order>[],
        cancelledAlertOrders: const <Order>[],
      ),
    );
  }

  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  final repo = ref.watch(deliveryRepositoryProvider);
  if (!bootstrap.initialized && !repo.hasCustomStream) {
    return Stream<AssignedDeliverySnapshot>.value(
      AssignedDeliverySnapshot(
        deliveringOrders: const <Order>[],
        cancelledAlertOrders: const <Order>[],
      ),
    );
  }

  return repo.watchAssignedOrders(shipperUid);
});

/// Current foreground GPS origin used for Nearest Neighbor **Gần → Xa** sorting.
@immutable
class ShipperOriginState {
  const ShipperOriginState({
    this.gpsLocation,
    this.isLocating = false,
    this.hasAttemptedLocation = false,
    this.lastUpdatedAt,
    this.locationWarning,
  });

  final LatLng? gpsLocation;
  final bool isLocating;
  final bool hasAttemptedLocation;
  final DateTime? lastUpdatedAt;
  final String? locationWarning;

  /// Effective origin used when GPS is unavailable (falls back to shop center).
  LatLng get effectiveOrigin => gpsLocation ?? kDefaultShopCenter;

  bool get hasLiveGps => gpsLocation != null;

  ShipperOriginState copyWith({
    LatLng? gpsLocation,
    bool? isLocating,
    bool? hasAttemptedLocation,
    DateTime? lastUpdatedAt,
    String? locationWarning,
    bool clearWarning = false,
  }) {
    return ShipperOriginState(
      gpsLocation: gpsLocation ?? this.gpsLocation,
      isLocating: isLocating ?? this.isLocating,
      hasAttemptedLocation: hasAttemptedLocation ?? this.hasAttemptedLocation,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      locationWarning: clearWarning
          ? null
          : (locationWarning ?? this.locationWarning),
    );
  }
}

/// Manages shipper GPS refresh on screen mount, app resume (`resumed`), and
/// manual "Sắp lại Gần → Xa" taps.
class ShipperOriginNotifier extends Notifier<ShipperOriginState> {
  @override
  ShipperOriginState build() => const ShipperOriginState();

  /// Refreshes foreground GPS and updates [ShipperOriginState].
  ///
  /// Preserves the last known [ShipperOriginState.gpsLocation] if a subsequent
  /// lookup fails (e.g., entering an underground basement / weak GPS signal).
  Future<LatLng?> refreshLocation() async {
    if (state.isLocating) {
      return state.gpsLocation;
    }

    state = state.copyWith(isLocating: true, clearWarning: true);
    try {
      final fetcher = ref.read(shipperLocationFetcherProvider);
      final latest = await fetcher();
      if (latest != null) {
        state = ShipperOriginState(
          gpsLocation: latest,
          isLocating: false,
          hasAttemptedLocation: true,
          lastUpdatedAt: DateTime.now().toUtc(),
        );
        return latest;
      }

      state = state.copyWith(
        isLocating: false,
        hasAttemptedLocation: true,
        locationWarning: state.gpsLocation == null
            ? 'Chưa lấy được vị trí GPS hiện tại. Đang tạm sắp từ vị trí tiệm hoa.'
            : 'Chưa cập nhật được GPS mới, đang giữ vị trí gần nhất.',
      );
      return state.gpsLocation;
    } catch (_) {
      state = state.copyWith(
        isLocating: false,
        hasAttemptedLocation: true,
        locationWarning:
            'Không thể đọc vị trí GPS. Đang tạm sắp từ vị trí mặc định.',
      );
      return state.gpsLocation;
    }
  }
}

final shipperOriginProvider =
    NotifierProvider<ShipperOriginNotifier, ShipperOriginState>(
      ShipperOriginNotifier.new,
    );

/// Derived Near -> Far [PlannedDeliveryRoute] computed offline via Haversine +
/// Nearest Neighbor whenever active orders or shipper GPS updates.
final plannedDeliveryRouteProvider = Provider<PlannedDeliveryRoute>((ref) {
  final originState = ref.watch(shipperOriginProvider);
  final snapshot = ref.watch(assignedOrdersStreamProvider).asData?.value;
  final activeOrders = snapshot?.deliveringOrders ?? const <Order>[];

  return buildNearestNeighborRoute(originState.effectiveOrigin, activeOrders);
});

/// UI state for delivery actions (directions, return to pending, POD complete).
@immutable
class DeliveryActionState {
  const DeliveryActionState({
    this.busyOrderId,
    this.selectedStopOrderId,
    this.errorMessage,
    this.infoMessage,
    this.locallyDismissedCancelledIds = const <String>{},
  });

  final String? busyOrderId;
  final String? selectedStopOrderId;
  final String? errorMessage;
  final String? infoMessage;
  final Set<String> locallyDismissedCancelledIds;

  bool isOrderBusy(String orderId) => busyOrderId == orderId;

  DeliveryActionState copyWith({
    String? busyOrderId,
    bool clearBusyOrderId = false,
    String? selectedStopOrderId,
    bool clearSelectedStop = false,
    String? errorMessage,
    bool clearError = false,
    String? infoMessage,
    bool clearInfo = false,
    Set<String>? locallyDismissedCancelledIds,
  }) {
    return DeliveryActionState(
      busyOrderId: clearBusyOrderId ? null : (busyOrderId ?? this.busyOrderId),
      selectedStopOrderId: clearSelectedStop
          ? null
          : (selectedStopOrderId ?? this.selectedStopOrderId),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      infoMessage: clearInfo ? null : (infoMessage ?? this.infoMessage),
      locallyDismissedCancelledIds:
          locallyDismissedCancelledIds ?? this.locallyDismissedCancelledIds,
    );
  }
}

/// Coordinates user actions on `DeliveryMapScreen`.
class DeliveryActionController extends Notifier<DeliveryActionState> {
  @override
  DeliveryActionState build() => const DeliveryActionState();

  void selectStop(String orderId) {
    state = state.copyWith(selectedStopOrderId: orderId);
  }

  void clearMessages() {
    if (state.errorMessage != null || state.infoMessage != null) {
      state = state.copyWith(clearError: true, clearInfo: true);
    }
  }

  /// Launches Google Maps turn-by-turn navigation directly to [order]'s `lat,lng`.
  Future<GmapsLaunchResult> openDirections(Order order) async {
    final launcher = ref.read(gmapsLauncherProvider);
    final result = await launcher.launchToOrder(order);
    if (!result.launched) {
      state = state.copyWith(
        errorMessage:
            result.errorMessage ?? 'Không thể mở Google Maps cho đơn này.',
        clearInfo: true,
      );
    } else {
      state = state.copyWith(clearError: true);
    }
    return result;
  }

  /// Returns [order] back to the pending list (`status = 'PENDING'`, `assignedTo = null`).
  Future<bool> returnToPending(Order order) async {
    final member = ref.read(currentClaimingMemberProvider);
    if (member == null || member.uid.trim().isEmpty) {
      state = state.copyWith(
        errorMessage: 'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
      return false;
    }
    if (state.busyOrderId != null) {
      return false;
    }

    state = state.copyWith(
      busyOrderId: order.id,
      clearError: true,
      clearInfo: true,
    );

    try {
      await ref
          .read(deliveryRepositoryProvider)
          .returnOrderToPending(order: order, shipperUid: member.uid);
      state = state.copyWith(
        clearBusyOrderId: true,
        infoMessage: 'Đã trả đơn "${order.addressText}" về danh sách chờ.',
      );
      return true;
    } catch (_) {
      state = state.copyWith(
        clearBusyOrderId: true,
        errorMessage: 'Chưa thể trả đơn về danh sách chờ. Vui lòng thử lại.',
      );
      return false;
    }
  }

  /// Acknowledges a mid-delivery edit alert banner (`lastAlertMessage = null`).
  Future<bool> acknowledgeAlert(Order order) async {
    final member = ref.read(currentClaimingMemberProvider);
    if (member == null || member.uid.trim().isEmpty) {
      return false;
    }
    if (state.busyOrderId != null) {
      return false;
    }

    state = state.copyWith(busyOrderId: order.id, clearError: true);
    try {
      await ref
          .read(deliveryRepositoryProvider)
          .acknowledgeOrderAlert(order: order, shipperUid: member.uid);
      state = state.copyWith(clearBusyOrderId: true);
      return true;
    } catch (_) {
      state = state.copyWith(
        clearBusyOrderId: true,
        errorMessage: 'Chưa thể xác nhận cảnh báo. Vui lòng thử lại.',
      );
      return false;
    }
  }

  /// Marks a cancelled mid-delivery order as acknowledged and hides it from route.
  Future<bool> dismissCancelledOrder(Order order) async {
    final member = ref.read(currentClaimingMemberProvider);
    if (member == null || member.uid.trim().isEmpty) {
      return false;
    }
    if (state.busyOrderId != null) {
      return false;
    }

    state = state.copyWith(busyOrderId: order.id, clearError: true);
    try {
      await ref
          .read(deliveryRepositoryProvider)
          .dismissCancelledOrder(order: order, shipperUid: member.uid);
      final dismissed = Set<String>.from(state.locallyDismissedCancelledIds)
        ..add(order.id);
      state = state.copyWith(
        clearBusyOrderId: true,
        locallyDismissedCancelledIds: Set<String>.unmodifiable(dismissed),
        infoMessage: 'Đã ẩn đơn bị hủy khỏi tuyến giao.',
      );
      return true;
    } catch (_) {
      state = state.copyWith(
        clearBusyOrderId: true,
        errorMessage: 'Chưa thể ẩn đơn bị hủy. Vui lòng thử lại.',
      );
      return false;
    }
  }

  /// Completes delivery for [order] with optional POD photo (enqueued via
  /// `pending_upload_queue`) and optional doorstep save to `saved_places`.
  Future<CompleteDeliveryResult?> completeDelivery({
    required Order order,
    File? podPhotoFile,
    bool saveDoorstepToSavedPlaces = false,
    String? customPlaceName,
  }) async {
    final member = ref.read(currentClaimingMemberProvider);
    if (member == null || member.uid.trim().isEmpty) {
      state = state.copyWith(
        errorMessage: 'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
      return null;
    }
    if (state.busyOrderId != null) {
      return null;
    }

    state = state.copyWith(
      busyOrderId: order.id,
      clearError: true,
      clearInfo: true,
    );

    try {
      final currentGps = ref.read(shipperOriginProvider).gpsLocation;
      final result = await ref
          .read(deliveryRepositoryProvider)
          .completeDelivery(
            order: order,
            shipperUid: member.uid,
            podPhotoFile: podPhotoFile,
            saveDoorstepToSavedPlaces: saveDoorstepToSavedPlaces,
            currentGps: currentGps,
            customPlaceName: customPlaceName,
          );

      final parts = <String>[
        result.queuedOffline
            ? 'Đang mất mạng: đã lưu giao xong đơn "${order.addressText}" và sẽ tự đồng bộ khi có sóng'
            : 'Đã hoàn thành giao đơn "${order.addressText}"',
      ];
      if (result.podQueued) {
        parts.add('ảnh POD đã lưu hàng đợi đồng bộ');
      }
      if (result.savedPlace != null) {
        parts.add('đã lưu tọa độ cửa nhà vào Kho địa điểm quen');
      } else if (result.savedPlaceFailed) {
        parts.add('chưa lưu được Kho địa điểm quen');
      }

      state = state.copyWith(
        clearBusyOrderId: true,
        infoMessage: '${parts.join(' • ')}.',
      );
      return result;
    } on ImageCompressionException catch (error) {
      state = state.copyWith(
        clearBusyOrderId: true,
        errorMessage:
            'Không thể nén ảnh POD xuống dưới 250KB (${error.message}). Vui lòng chụp lại ảnh khác.',
      );
      return null;
    } catch (_) {
      state = state.copyWith(
        clearBusyOrderId: true,
        errorMessage: 'Không thể cập nhật đã giao xong. Vui lòng thử lại.',
      );
      return null;
    }
  }
}

final deliveryActionControllerProvider =
    NotifierProvider<DeliveryActionController, DeliveryActionState>(
      DeliveryActionController.new,
    );
