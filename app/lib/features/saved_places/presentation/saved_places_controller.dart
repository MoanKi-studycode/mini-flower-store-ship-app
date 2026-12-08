import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/features/saved_places/data/saved_places_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Riverpod provider for [SavedPlacesRepository]. Override in tests.
final savedPlacesRepositoryProvider = Provider<SavedPlacesRepository>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  return SavedPlacesRepository(
    firestore: bootstrap.initialized
        ? ref.watch(firebaseFirestoreProvider)
        : null,
  );
});

/// Realtime stream of all `saved_places` documents (no 15-day TTL).
///
/// Safely emits an empty list when Firebase is uninitialized in smoke tests
/// unless [savedPlacesRepositoryProvider] supplies a custom stream.
final savedPlacesStreamProvider = StreamProvider<List<SavedPlace>>((ref) {
  final bootstrap = ref.watch(firebaseBootstrapResultProvider);
  final repo = ref.watch(savedPlacesRepositoryProvider);
  if (!bootstrap.initialized && !repo.hasCustomStream) {
    return Stream<List<SavedPlace>>.value(const <SavedPlace>[]);
  }
  return repo.watchSavedPlaces();
});

/// Search query state for instant phone / name / address filtering.
class SavedPlacesSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String value) => state = value;

  void clear() => state = '';
}

final savedPlacesSearchQueryProvider =
    NotifierProvider<SavedPlacesSearchQueryNotifier, String>(
      SavedPlacesSearchQueryNotifier.new,
    );

/// Derived filtered & sorted list of saved places matching the search query.
final filteredSavedPlacesProvider = Provider<AsyncValue<List<SavedPlace>>>((
  ref,
) {
  final placesAsync = ref.watch(savedPlacesStreamProvider);
  final query = ref.watch(savedPlacesSearchQueryProvider);
  return placesAsync.whenData(
    (places) => filterAndSortSavedPlaces(places, query: query),
  );
});

/// UI state for Create / Update / Delete actions on `SavedPlacesScreen`.
@immutable
class SavedPlacesActionState {
  const SavedPlacesActionState({
    this.isSubmitting = false,
    this.deletingPlaceId,
    this.errorMessage,
    this.infoMessage,
  });

  final bool isSubmitting;
  final String? deletingPlaceId;
  final String? errorMessage;
  final String? infoMessage;

  bool isDeleting(String placeId) => deletingPlaceId == placeId;

  SavedPlacesActionState copyWith({
    bool? isSubmitting,
    String? deletingPlaceId,
    bool clearDeletingPlaceId = false,
    String? errorMessage,
    bool clearError = false,
    String? infoMessage,
    bool clearInfo = false,
  }) {
    return SavedPlacesActionState(
      isSubmitting: isSubmitting ?? this.isSubmitting,
      deletingPlaceId: clearDeletingPlaceId
          ? null
          : (deletingPlaceId ?? this.deletingPlaceId),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      infoMessage: clearInfo ? null : (infoMessage ?? this.infoMessage),
    );
  }
}

/// Coordinates CRUD operations for [SavedPlacesScreen].
class SavedPlacesActionController extends Notifier<SavedPlacesActionState> {
  @override
  SavedPlacesActionState build() => const SavedPlacesActionState();

  void clearMessages() {
    if (state.errorMessage != null || state.infoMessage != null) {
      state = state.copyWith(clearError: true, clearInfo: true);
    }
  }

  Future<SavedPlace?> createPlace(SavedPlaceDraft draft) async {
    if (state.isSubmitting) {
      return null;
    }
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearInfo: true,
    );
    try {
      final created = await ref
          .read(savedPlacesRepositoryProvider)
          .createSavedPlace(draft);
      state = state.copyWith(
        isSubmitting: false,
        infoMessage: 'Đã thêm "${created.placeName}" vào Kho địa điểm quen.',
      );
      return created;
    } on SavedPlacesException catch (error) {
      state = state.copyWith(isSubmitting: false, errorMessage: error.message);
      return null;
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Không thể lưu địa điểm mới. Vui lòng thử lại.',
      );
      return null;
    }
  }

  Future<SavedPlace?> updatePlace({
    required SavedPlace existing,
    required SavedPlaceDraft draft,
  }) async {
    if (state.isSubmitting) {
      return null;
    }
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearInfo: true,
    );
    try {
      final updated = await ref
          .read(savedPlacesRepositoryProvider)
          .updateSavedPlace(existing: existing, draft: draft);
      state = state.copyWith(
        isSubmitting: false,
        infoMessage: 'Đã cập nhật "${updated.placeName}".',
      );
      return updated;
    } on SavedPlacesException catch (error) {
      state = state.copyWith(isSubmitting: false, errorMessage: error.message);
      return null;
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Không thể cập nhật địa điểm. Vui lòng thử lại.',
      );
      return null;
    }
  }

  Future<bool> deletePlace(SavedPlace place) async {
    if (state.deletingPlaceId != null) {
      return false;
    }
    state = state.copyWith(
      deletingPlaceId: place.id,
      clearError: true,
      clearInfo: true,
    );
    try {
      await ref
          .read(savedPlacesRepositoryProvider)
          .deleteSavedPlace(place.id);
      state = state.copyWith(
        clearDeletingPlaceId: true,
        infoMessage: 'Đã xóa "${place.placeName}" khỏi Kho địa điểm quen.',
      );
      return true;
    } on SavedPlacesException catch (error) {
      state = state.copyWith(
        clearDeletingPlaceId: true,
        errorMessage: error.message,
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        clearDeletingPlaceId: true,
        errorMessage: 'Không thể xóa địa điểm lúc này. Vui lòng thử lại.',
      );
      return false;
    }
  }
}

final savedPlacesActionControllerProvider =
    NotifierProvider<SavedPlacesActionController, SavedPlacesActionState>(
      SavedPlacesActionController.new,
    );
