import 'package:flower_ship_app/core/models/saved_place.dart';
import 'package:flower_ship_app/core/navigation/gmaps_launcher.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/features/create_order/presentation/widgets/order_mini_map.dart';
import 'package:flower_ship_app/features/saved_places/data/saved_places_repository.dart';
import 'package:flower_ship_app/features/saved_places/presentation/saved_places_controller.dart';
import 'package:flower_ship_app/features/saved_places/presentation/widgets/saved_place_form_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Screen for searching, creating, editing, and deleting long-term saved
/// customer phones and verified coordinates in `saved_places` (exempt from TTL).
class SavedPlacesScreen extends ConsumerStatefulWidget {
  const SavedPlacesScreen({super.key});

  @override
  ConsumerState<SavedPlacesScreen> createState() => _SavedPlacesScreenState();
}

class _SavedPlacesScreenState extends ConsumerState<SavedPlacesScreen> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(savedPlacesSearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openCreateDialog() async {
    final draft = await showDialog<SavedPlaceDraft>(
      context: context,
      builder: (_) => const SavedPlaceFormDialog(),
    );
    if (draft == null || !mounted) {
      return;
    }
    await ref
        .read(savedPlacesActionControllerProvider.notifier)
        .createPlace(draft);
  }

  Future<void> _openEditDialog(SavedPlace place) async {
    final draft = await showDialog<SavedPlaceDraft>(
      context: context,
      builder: (_) => SavedPlaceFormDialog(existing: place),
    );
    if (draft == null || !mounted) {
      return;
    }
    await ref
        .read(savedPlacesActionControllerProvider.notifier)
        .updatePlace(existing: place, draft: draft);
  }

  Future<void> _confirmDeletePlace(SavedPlace place) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('saved_place_delete_confirm_dialog'),
          title: const Text('Xóa địa điểm quen?'),
          content: Text(
            'Bạn có chắc muốn xóa "${place.placeName}" (${place.addressText}) khỏi Kho địa điểm quen?',
            style: Theme.of(dialogContext).textTheme.bodyLarge,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Hủy'),
            ),
            FilledButton.icon(
              key: const Key('saved_place_delete_confirm_btn'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB71C1C),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Xóa địa điểm'),
            ),
          ],
        );
      },
    );
    if (confirmed == true && mounted) {
      await ref
          .read(savedPlacesActionControllerProvider.notifier)
          .deletePlace(place);
    }
  }

  Future<void> _openDirections(SavedPlace place) async {
    final result = await ref
        .read(gmapsLauncherProvider)
        .launchNavigation(lat: place.lat, lng: place.lng);
    if (!result.launched && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              result.errorMessage ?? 'Không thể mở Google Maps lúc này.',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalCount =
        ref.watch(savedPlacesStreamProvider).asData?.value.length ?? 0;
    final filteredAsync = ref.watch(filteredSavedPlacesProvider);
    final query = ref.watch(savedPlacesSearchQueryProvider);
    final filteredCount = filteredAsync.asData?.value.length ?? 0;
    final actionState = ref.watch(savedPlacesActionControllerProvider);
    final actionNotifier = ref.read(
      savedPlacesActionControllerProvider.notifier,
    );
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kho địa điểm quen'),
        actions: <Widget>[
          TextButton.icon(
            key: const Key('saved_places_add_btn'),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: actionState.isSubmitting ? null : _openCreateDialog,
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('Thêm mới'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (actionState.errorMessage != null)
            _SavedPlacesBanner(
              key: const Key('saved_places_error_banner'),
              message: actionState.errorMessage!,
              isError: true,
              onDismiss: actionNotifier.clearMessages,
            ),
          if (actionState.infoMessage != null)
            _SavedPlacesBanner(
              key: const Key('saved_places_info_banner'),
              message: actionState.infoMessage!,
              isError: false,
              onDismiss: actionNotifier.clearMessages,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const Key('saved_places_search_field'),
                  controller: _searchController,
                  onChanged: (value) => ref
                      .read(savedPlacesSearchQueryProvider.notifier)
                      .setQuery(value),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Tìm theo SĐT, tên quán, địa chỉ...',
                    suffixIcon: query.isNotEmpty
                        ? IconButton(
                            key: const Key('saved_places_clear_search_btn'),
                            tooltip: 'Xóa tìm kiếm',
                            onPressed: () {
                              _searchController.clear();
                              ref
                                  .read(savedPlacesSearchQueryProvider.notifier)
                                  .clear();
                            },
                            icon: const Icon(Icons.close_rounded),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.verified_outlined,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        query.trim().isNotEmpty
                            ? 'Hiển thị $filteredCount / $totalCount địa điểm quen'
                            : 'Lưu lâu dài ($totalCount địa điểm) — không bị xóa sau 15 ngày',
                        key: const Key('saved_places_count_label'),
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: filteredAsync.when(
              loading: () => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(
                      'Đang tải kho địa điểm quen...',
                      style: textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
              error: (error, stackTrace) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 56,
                        color: colorScheme.error,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Không thể tải Kho địa điểm quen. Vui lòng thử lại.',
                        style: textTheme.bodyLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const Key('saved_places_retry_btn'),
                        onPressed: () =>
                            ref.invalidate(savedPlacesStreamProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (places) {
                if (places.isEmpty) {
                  final hasQuery = query.trim().isNotEmpty;
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            hasQuery
                                ? Icons.search_off_rounded
                                : Icons.bookmark_border_rounded,
                            size: 64,
                            color: colorScheme.primary.withValues(alpha: 0.65),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            hasQuery
                                ? 'Không tìm thấy địa điểm khớp với "${query.trim()}".'
                                : 'Chưa có địa điểm khách quen nào được lưu.',
                            key: const Key('saved_places_empty_text'),
                            style: textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          if (hasQuery)
                            OutlinedButton.icon(
                              onPressed: () {
                                _searchController.clear();
                                ref
                                    .read(
                                      savedPlacesSearchQueryProvider.notifier,
                                    )
                                    .clear();
                              },
                              icon: const Icon(Icons.clear_all_rounded),
                              label: const Text('Xóa bộ lọc tìm kiếm'),
                            )
                          else
                            FilledButton.icon(
                              key: const Key('saved_places_empty_add_btn'),
                              onPressed: _openCreateDialog,
                              icon: const Icon(Icons.add_location_alt_rounded),
                              label: const Text('Thêm địa điểm đầu tiên'),
                            ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  key: const Key('saved_places_list_view'),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: places.length,
                  itemBuilder: (context, index) {
                    final place = places[index];
                    return _SavedPlaceCard(
                      key: ValueKey<String>(place.id),
                      place: place,
                      isDeleting: actionState.isDeleting(place.id),
                      onOpenDirections: () => _openDirections(place),
                      onEdit: () => _openEditDialog(place),
                      onDelete: () => _confirmDeletePlace(place),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SavedPlaceCard extends StatelessWidget {
  const _SavedPlaceCard({
    super.key,
    required this.place,
    required this.isDeleting,
    required this.onOpenDirections,
    required this.onEdit,
    required this.onDelete,
  });

  final SavedPlace place;
  final bool isDeleting;
  final VoidCallback onOpenDirections;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    final hasPhone = (place.phone ?? '').trim().isNotEmpty;
    final hasNote = (place.note ?? '').trim().isNotEmpty;

    return Card(
      key: Key('saved_place_card_${place.id}'),
      color: AppTheme.cardSurface,
      elevation: 1.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outline.withValues(alpha: 0.45),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.place_rounded,
                  color: colorScheme.primary,
                  size: 28,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        place.placeName,
                        style: textTheme.titleMedium,
                      ),
                      if (hasPhone) ...<Widget>[
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.phone_rounded,
                              size: 18,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              place.phone!.trim(),
                              style: textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              place.addressText,
              style: textTheme.bodyLarge,
            ),
            const SizedBox(height: 6),
            Text(
              '${place.coordSource != null ? coordSourceDisplayLabel(place.coordSource!) : 'Đã lưu tọa độ'} • ${place.lat.toStringAsFixed(5)}, ${place.lng.toStringAsFixed(5)}',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (hasNote) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                'Ghi chú: ${place.note!.trim()}',
                style: textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: Key('saved_place_directions_btn_${place.id}'),
                  onPressed: isDeleting ? null : onOpenDirections,
                  icon: const Icon(Icons.directions_rounded),
                  label: const Text('Chỉ đường'),
                ),
                OutlinedButton.icon(
                  key: Key('saved_place_edit_btn_${place.id}'),
                  onPressed: isDeleting ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Sửa'),
                ),
                TextButton.icon(
                  key: Key('saved_place_delete_btn_${place.id}'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFB71C1C),
                  ),
                  onPressed: isDeleting ? null : onDelete,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Xóa'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedPlacesBanner extends StatelessWidget {
  const _SavedPlacesBanner({
    super.key,
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final bgColor = isError
        ? const Color(0xFFFFEBEE)
        : const Color(0xFFE8F5E9);
    final fgColor = isError
        ? const Color(0xFF7F0000)
        : const Color(0xFF1B5E20);

    return Container(
      width: double.infinity,
      color: bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: <Widget>[
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline,
            color: fgColor,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodyMedium?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Đóng thông báo',
            icon: const Icon(Icons.close_rounded),
            color: fgColor,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
