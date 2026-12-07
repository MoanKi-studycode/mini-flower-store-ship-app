import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/geo_search/goong_places_service.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/models/order.dart';
import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/zalo/zalo_parser.dart';
import 'package:flower_ship_app/features/auth/presentation/auth_controller.dart';
import 'package:flower_ship_app/features/create_order/data/create_order_repository.dart';
import 'package:flower_ship_app/features/create_order/data/order_form_helpers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

/// Authenticated family member metadata stamped on newly created orders.
@immutable
class OrderAuthor {
  const OrderAuthor({
    required this.uid,
    required this.displayName,
  });

  final String uid;
  final String displayName;
}

/// Resolved place selection applied to text fields in [CreateOrderScreen].
@immutable
class PlaceSelectionOutcome {
  const PlaceSelectionOutcome({
    required this.addressText,
    required this.location,
    required this.coordSource,
    this.phone,
    this.note,
    this.recipientName,
  });

  final String addressText;
  final LatLng location;
  final CoordSource coordSource;
  final String? phone;
  final String? note;
  final String? recipientName;
}

/// Injectable image picker callback for testing without platform channels.
typedef FlowerPhotoPicker = Future<File?> Function(ImageSource source);

Future<File?> _defaultPickFlowerPhoto(ImageSource source) async {
  final picked = await ImagePicker().pickImage(source: source);
  if (picked == null || picked.path.trim().isEmpty) {
    return null;
  }
  return File(picked.path);
}

/// Resolves the currently signed-in family member creating an order.
final currentOrderAuthorProvider = Provider<OrderAuthor?>((ref) {
  final loggedInMember = ref.watch(
    loginControllerProvider.select((state) => state.member),
  );
  if (loggedInMember != null) {
    return OrderAuthor(
      uid: loggedInMember.uid,
      displayName: loggedInMember.displayName,
    );
  }

  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  if (!bootstrap.initialized) {
    return null;
  }

  final user = ref.watch(firebaseAuthProvider).currentUser;
  if (user == null) {
    return null;
  }
  final name = (user.displayName ?? '').trim();
  return OrderAuthor(
    uid: user.uid,
    displayName: name.isNotEmpty ? name : 'Người nhà',
  );
});

/// Riverpod provider for picking flower sample photos from camera or gallery.
final flowerPhotoPickerProvider = Provider<FlowerPhotoPicker>(
  (ref) => _defaultPickFlowerPhoto,
);

/// Riverpod provider for [CreateOrderRepository].
final createOrderRepositoryProvider = Provider<CreateOrderRepository>((ref) {
  return CreateOrderRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
    storage: ref.watch(firebaseStorageProvider),
    imageCompressor: ref.watch(imageCompressorProvider),
  );
});

/// Immutable UI state for [CreateOrderController] and [CreateOrderScreen].
@immutable
class CreateOrderState {
  const CreateOrderState({
    this.flowerType = FlowerType.bouquet,
    this.deliveryTimeMode = DeliveryTimeMode.in15m,
    this.customScheduledAt,
    this.paymentStatus = PaymentStatus.unpaid,
    this.photoBytes,
    this.photoSizeBytes,
    this.isCompressingPhoto = false,
    this.lat,
    this.lng,
    this.coordSource,
    this.isParsingZalo = false,
    this.zaloWarningMessage,
    this.isSearchingPlaces = false,
    this.isResolvingPlaceDetail = false,
    this.placeSuggestions = const <PlaceSuggestion>[],
    this.placeSearchWarning,
    this.isSubmitting = false,
    this.errorMessage,
    this.lastCreatedOrder,
  });

  final FlowerType flowerType;
  final DeliveryTimeMode deliveryTimeMode;
  final DateTime? customScheduledAt;
  final PaymentStatus paymentStatus;

  /// Compressed WebP photo bytes (`<= 250KB`) ready for preview and upload.
  final Uint8List? photoBytes;
  final int? photoSizeBytes;
  final bool isCompressingPhoto;

  /// Selected delivery coordinates and origin (`ZALO_LINK`, `SAVED_PLACE`,
  /// `MAP_SEARCH`, or `MANUAL_PIN`).
  final double? lat;
  final double? lng;
  final CoordSource? coordSource;

  /// Zalo Share parsing status & non-blocking warning (e.g. non-allowlist link).
  final bool isParsingZalo;
  final String? zaloWarningMessage;

  /// Combined `saved_places` + Goong Places search state.
  final bool isSearchingPlaces;
  final bool isResolvingPlaceDetail;
  final List<PlaceSuggestion> placeSuggestions;
  final String? placeSearchWarning;

  final bool isSubmitting;
  final String? errorMessage;
  final Order? lastCreatedOrder;

  bool get hasPhoto => photoBytes != null && photoBytes!.isNotEmpty;

  bool get hasLocation => lat != null && lng != null;

  LatLng? get selectedLatLng =>
      (lat != null && lng != null) ? LatLng(lat!, lng!) : null;

  CreateOrderState copyWith({
    FlowerType? flowerType,
    DeliveryTimeMode? deliveryTimeMode,
    DateTime? customScheduledAt,
    bool clearCustomScheduledAt = false,
    PaymentStatus? paymentStatus,
    Uint8List? photoBytes,
    int? photoSizeBytes,
    bool clearPhoto = false,
    bool? isCompressingPhoto,
    double? lat,
    double? lng,
    CoordSource? coordSource,
    bool clearLocation = false,
    bool? isParsingZalo,
    String? zaloWarningMessage,
    bool clearZaloWarning = false,
    bool? isSearchingPlaces,
    bool? isResolvingPlaceDetail,
    List<PlaceSuggestion>? placeSuggestions,
    String? placeSearchWarning,
    bool clearPlaceSearchWarning = false,
    bool? isSubmitting,
    String? errorMessage,
    bool clearError = false,
    Order? lastCreatedOrder,
    bool clearLastCreatedOrder = false,
  }) {
    return CreateOrderState(
      flowerType: flowerType ?? this.flowerType,
      deliveryTimeMode: deliveryTimeMode ?? this.deliveryTimeMode,
      customScheduledAt: clearCustomScheduledAt
          ? null
          : (customScheduledAt ?? this.customScheduledAt),
      paymentStatus: paymentStatus ?? this.paymentStatus,
      photoBytes: clearPhoto ? null : (photoBytes ?? this.photoBytes),
      photoSizeBytes: clearPhoto
          ? null
          : (photoSizeBytes ?? this.photoSizeBytes),
      isCompressingPhoto: isCompressingPhoto ?? this.isCompressingPhoto,
      lat: clearLocation ? null : (lat ?? this.lat),
      lng: clearLocation ? null : (lng ?? this.lng),
      coordSource: clearLocation ? null : (coordSource ?? this.coordSource),
      isParsingZalo: isParsingZalo ?? this.isParsingZalo,
      zaloWarningMessage: clearZaloWarning
          ? null
          : (zaloWarningMessage ?? this.zaloWarningMessage),
      isSearchingPlaces: isSearchingPlaces ?? this.isSearchingPlaces,
      isResolvingPlaceDetail:
          isResolvingPlaceDetail ?? this.isResolvingPlaceDetail,
      placeSuggestions: placeSuggestions ?? this.placeSuggestions,
      placeSearchWarning: clearPlaceSearchWarning
          ? null
          : (placeSearchWarning ?? this.placeSearchWarning),
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastCreatedOrder: clearLastCreatedOrder
          ? null
          : (lastCreatedOrder ?? this.lastCreatedOrder),
    );
  }
}

/// Manages the Create Order 15-second form state, Zalo Share parsing,
/// `saved_places` + Goong Places search, manual map pin, `<= 250KB` photo
/// compression, and Firestore order persistence.
class CreateOrderController extends Notifier<CreateOrderState> {
  bool _submitInFlight = false;
  CancelToken? _activeSearchCancelToken;

  @override
  CreateOrderState build() {
    ref.onDispose(() {
      _activeSearchCancelToken?.cancel('disposed');
      _activeSearchCancelToken = null;
    });
    return const CreateOrderState();
  }

  void selectFlowerType(FlowerType type) {
    if (state.isSubmitting) {
      return;
    }
    state = state.copyWith(flowerType: type, clearError: true);
  }

  void selectDeliveryTimeMode(
    DeliveryTimeMode mode, {
    DateTime? customScheduledAt,
  }) {
    if (state.isSubmitting) {
      return;
    }
    state = state.copyWith(
      deliveryTimeMode: mode,
      customScheduledAt: mode == DeliveryTimeMode.custom
          ? (customScheduledAt ?? state.customScheduledAt)
          : null,
      clearCustomScheduledAt: mode != DeliveryTimeMode.custom,
      clearError: true,
    );
  }

  void selectPaymentStatus(PaymentStatus status) {
    if (state.isSubmitting) {
      return;
    }
    state = state.copyWith(paymentStatus: status, clearError: true);
  }

  /// Parses raw text shared from Zalo via [ZaloParser], updating coordinates
  /// (`CoordSource.zaloLink`) when found and surfacing a gentle warning when
  /// the link is outside the allowlist or lacks coordinates.
  Future<ZaloParseResult?> applyZaloSharedText(String rawText) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || state.isSubmitting) {
      return null;
    }

    state = state.copyWith(
      isParsingZalo: true,
      clearZaloWarning: true,
      clearError: true,
    );

    try {
      final parser = ref.read(zaloParserProvider);
      final result = await parser.parse(trimmed);

      if (result.hasLocation) {
        state = state.copyWith(
          isParsingZalo: false,
          lat: result.lat,
          lng: result.lng,
          coordSource: CoordSource.zaloLink,
          zaloWarningMessage: result.warningMessage,
          clearZaloWarning: result.warningMessage == null,
        );
      } else {
        // Clear any stale pin from a previous order/share so an invalid or
        // non-allowlist link can never inherit an old delivery location.
        state = state.copyWith(
          isParsingZalo: false,
          clearLocation: true,
          zaloWarningMessage: result.warningMessage ??
              'Không trích xuất được tọa độ từ tin nhắn Zalo. Bạn có thể tìm địa chỉ hoặc chấm ghim tay trên bản đồ.',
        );
      }
      return result;
    } catch (_) {
      state = state.copyWith(
        isParsingZalo: false,
        clearLocation: true,
        zaloWarningMessage:
            'Không thể đọc link từ tin nhắn Zalo. Vui lòng tìm địa chỉ hoặc chấm ghim tay trên bản đồ.',
      );
      return null;
    }
  }

  /// Searches `saved_places` first, then Goong Place Autocomplete.
  Future<void> searchPlaces(String query) async {
    final trimmed = query.trim();
    _activeSearchCancelToken?.cancel('superseded');
    _activeSearchCancelToken = null;

    if (trimmed.isEmpty) {
      state = state.copyWith(
        isSearchingPlaces: false,
        placeSuggestions: const <PlaceSuggestion>[],
        clearPlaceSearchWarning: true,
      );
      return;
    }

    final cancelToken = CancelToken();
    _activeSearchCancelToken = cancelToken;

    state = state.copyWith(
      isSearchingPlaces: true,
      clearPlaceSearchWarning: true,
    );

    try {
      final service = ref.read(goongPlacesServiceProvider);
      final result = await service.searchPlaces(
        trimmed,
        biasLocation: state.selectedLatLng,
        cancelToken: cancelToken,
      );

      if (cancelToken.isCancelled || _activeSearchCancelToken != cancelToken) {
        return;
      }

      state = state.copyWith(
        isSearchingPlaces: false,
        placeSuggestions: result.suggestions,
        placeSearchWarning: result.warningMessage,
        clearPlaceSearchWarning: result.warningMessage == null,
      );
    } catch (_) {
      if (cancelToken.isCancelled) {
        return;
      }
      state = state.copyWith(
        isSearchingPlaces: false,
        placeSearchWarning:
            'Không tìm được gợi ý địa chỉ. Bạn có thể gõ trực tiếp hoặc chấm ghim tay.',
      );
    }
  }

  /// Resolves a tapped suggestion (`saved_places` or Goong Place Detail) and
  /// updates the map pin and `coordSource`.
  Future<PlaceSelectionOutcome?> selectPlaceSuggestion(
    PlaceSuggestion suggestion,
  ) async {
    if (state.isSubmitting) {
      return null;
    }

    state = state.copyWith(
      isResolvingPlaceDetail: true,
      clearPlaceSearchWarning: true,
      clearZaloWarning: true,
    );

    try {
      final service = ref.read(goongPlacesServiceProvider);
      final detailResult = await service.resolveSuggestion(suggestion);
      final detail = detailResult.detail;

      if (detail == null) {
        state = state.copyWith(
          isResolvingPlaceDetail: false,
          placeSearchWarning: detailResult.warningMessage ??
              'Không lấy được tọa độ địa điểm. Vui lòng chấm ghim tay trên bản đồ.',
        );
        return null;
      }

      final resolvedAddress = detail.formattedAddress.trim().isNotEmpty
          ? detail.formattedAddress.trim()
          : (suggestion.subtitle.trim().isNotEmpty
                ? suggestion.subtitle.trim()
                : suggestion.title.trim());

      state = state.copyWith(
        isResolvingPlaceDetail: false,
        lat: detail.location.latitude,
        lng: detail.location.longitude,
        coordSource: detail.coordSource,
        placeSuggestions: const <PlaceSuggestion>[],
        clearPlaceSearchWarning: true,
        clearZaloWarning: true,
      );

      return PlaceSelectionOutcome(
        addressText: resolvedAddress,
        location: detail.location,
        coordSource: detail.coordSource,
        phone: suggestion.phone,
        note: suggestion.note,
        recipientName: suggestion.isSavedPlace ? suggestion.title : null,
      );
    } catch (_) {
      state = state.copyWith(
        isResolvingPlaceDetail: false,
        placeSearchWarning:
            'Không lấy được tọa độ địa điểm. Vui lòng chấm ghim tay trên bản đồ.',
      );
      return null;
    }
  }

  /// Places or moves the delivery pin manually on the mini-map.
  void setManualPin(LatLng point) {
    if (state.isSubmitting) {
      return;
    }
    if (!point.latitude.isFinite ||
        !point.longitude.isFinite ||
        point.latitude < -90 ||
        point.latitude > 90 ||
        point.longitude < -180 ||
        point.longitude > 180) {
      return;
    }
    state = state.copyWith(
      lat: point.latitude,
      lng: point.longitude,
      coordSource: CoordSource.manualPin,
      clearZaloWarning: true,
      clearError: true,
    );
  }

  void clearLocation() {
    if (state.isSubmitting) {
      return;
    }
    state = state.copyWith(clearLocation: true);
  }

  void clearPlaceSuggestions() {
    _activeSearchCancelToken?.cancel('cleared');
    _activeSearchCancelToken = null;
    state = state.copyWith(
      isSearchingPlaces: false,
      placeSuggestions: const <PlaceSuggestion>[],
      clearPlaceSearchWarning: true,
    );
  }

  void clearZaloWarning() {
    if (state.zaloWarningMessage != null) {
      state = state.copyWith(clearZaloWarning: true);
    }
  }

  /// Picks a flower sample photo from [source] and immediately compresses it
  /// to `<= 250KB` WebP so the seller sees the compressed size before saving.
  Future<void> pickAndCompressPhoto(ImageSource source) async {
    if (state.isSubmitting || state.isCompressingPhoto) {
      return;
    }

    state = state.copyWith(isCompressingPhoto: true, clearError: true);

    try {
      final picker = ref.read(flowerPhotoPickerProvider);
      final file = await picker(source);
      if (file == null) {
        state = state.copyWith(isCompressingPhoto: false);
        return;
      }

      final compressor = ref.read(imageCompressorProvider);
      final compressed = await compressor.compressFileToBytes(
        file,
        maxBytes: kMaxCompressedImageBytes,
        format: CompressFormat.webp,
      );

      state = state.copyWith(
        photoBytes: compressed.bytes,
        photoSizeBytes: compressed.sizeBytes,
        isCompressingPhoto: false,
        clearError: true,
      );
    } on ImageCompressionException catch (error) {
      state = state.copyWith(
        isCompressingPhoto: false,
        errorMessage:
            'Không thể nén ảnh mẫu hoa xuống dưới 250KB: ${error.message}',
      );
    } catch (_) {
      state = state.copyWith(
        isCompressingPhoto: false,
        errorMessage: 'Không thể chọn hoặc xử lý ảnh mẫu hoa. Vui lòng thử lại.',
      );
    }
  }

  void removePhoto() {
    if (state.isSubmitting) {
      return;
    }
    state = state.copyWith(clearPhoto: true, clearError: true);
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }

  /// Validates and creates the order with `expireAt = createdAt + 15 days`.
  ///
  /// Uses a synchronous [_submitInFlight] lock in addition to [state.isSubmitting]
  /// so rapid double-taps within the same frame can never create duplicate orders.
  Future<Order?> submitOrder({
    required String addressText,
    String? bannerText,
    String? recipientName,
    String? recipientPhone,
    String? rawCodAmount,
    String? note,
    double? lat,
    double? lng,
    CoordSource? coordSource,
    DateTime? nowOverride,
  }) async {
    if (_submitInFlight || state.isSubmitting || state.isCompressingPhoto) {
      return null;
    }

    final trimmedAddress = addressText.trim();
    if (trimmedAddress.isEmpty) {
      state = state.copyWith(errorMessage: 'Vui lòng nhập địa chỉ giao hoa.');
      return null;
    }

    var codAmount = 0;
    if (state.paymentStatus == PaymentStatus.unpaid) {
      final rawCod = (rawCodAmount ?? '').trim();
      if (rawCod.isEmpty) {
        state = state.copyWith(
          errorMessage: 'Vui lòng nhập số tiền cần thu hộ (VND).',
        );
        return null;
      }
      final parsedCod = parseVndInput(rawCod);
      if (parsedCod == null || parsedCod <= 0) {
        state = state.copyWith(
          errorMessage:
              'Số tiền thu hộ phải lớn hơn 0đ (tối đa 500.000.000đ), hoặc chọn "Đã CK".',
        );
        return null;
      }
      codAmount = parsedCod;
    }

    final author = ref.read(currentOrderAuthorProvider);
    if (author == null || author.uid.trim().isEmpty) {
      state = state.copyWith(
        errorMessage: 'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
      return null;
    }

    _submitInFlight = true;
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearLastCreatedOrder: true,
    );

    try {
      final now = nowOverride ?? DateTime.now();
      final scheduledAt = resolveScheduledAt(
        mode: state.deliveryTimeMode,
        now: now,
        customScheduledAt: state.customScheduledAt,
      );

      final resolvedLat = lat ?? state.lat;
      final resolvedLng = lng ?? state.lng;
      final resolvedCoordSource = coordSource ?? state.coordSource;

      final repo = ref.read(createOrderRepositoryProvider);
      final order = await repo.createOrder(
        draft: CreateOrderDraft(
          flowerType: state.flowerType,
          bannerText: bannerText,
          precompressedPhotoBytes: state.photoBytes,
          recipientName: recipientName,
          recipientPhone: recipientPhone,
          addressText: trimmedAddress,
          lat: resolvedLat,
          lng: resolvedLng,
          coordSource: resolvedCoordSource,
          deliveryTimeMode: state.deliveryTimeMode,
          scheduledAt: scheduledAt,
          paymentStatus: state.paymentStatus,
          codAmount: codAmount,
          note: note,
        ),
        createdByUid: author.uid,
        createdByName: author.displayName,
      );

      state = CreateOrderState(lastCreatedOrder: order);
      return order;
    } on CreateOrderException catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: error.message,
      );
      return null;
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Không thể tạo đơn hoa lúc này. Vui lòng thử lại.',
      );
      return null;
    } finally {
      _submitInFlight = false;
    }
  }

  /// Resets the form back to its default quick-create state.
  void resetForm() {
    _activeSearchCancelToken?.cancel('reset');
    _activeSearchCancelToken = null;
    state = const CreateOrderState();
  }
}

/// Riverpod notifier provider for [CreateOrderController].
final createOrderControllerProvider =
    NotifierProvider<CreateOrderController, CreateOrderState>(
      CreateOrderController.new,
    );
