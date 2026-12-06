import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SharedPreferences key holding the serialized offline POD upload queue.
const String kPendingPodUploadQueueKey = 'pending_pod_upload_queue_v1';

/// Returns `true` when at least one active network interface is available.
bool hasNetworkConnection(List<ConnectivityResult> results) {
  return results.any((result) => result != ConnectivityResult.none);
}

/// Canonical Firebase Storage object path for a POD photo under `orders/`.
///
/// Matches the 15-day Storage Lifecycle prefix (`orders/`) in
/// `storage-lifecycle.json` and `ARCHITECTURE.md`.
String buildPodStoragePath({
  required String orderId,
  String contentType = 'image/webp',
}) {
  final extension = switch (contentType.toLowerCase()) {
    'image/jpeg' || 'image/jpg' => 'jpg',
    'image/png' => 'png',
    'image/heic' => 'heic',
    _ => 'webp',
  };
  return 'orders/$orderId/pod.$extension';
}

/// Infers MIME type from a local file path, defaulting to `image/webp`.
String inferImageContentType(String filePath) {
  final lower = filePath.toLowerCase();
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return 'image/jpeg';
  }
  if (lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.endsWith('.heic')) {
    return 'image/heic';
  }
  return 'image/webp';
}

/// A queued Proof-of-Delivery (POD) photo waiting to be uploaded when online.
@immutable
class PendingPodUpload {
  const PendingPodUpload({
    required this.orderId,
    required this.localFilePath,
    this.contentType = 'image/webp',
    required this.enqueuedAt,
    this.retryCount = 0,
    this.lastError,
    this.uploadedUrl,
  });

  factory PendingPodUpload.fromJson(Map<String, dynamic> json) {
    final orderId = json['orderId'];
    final localFilePath = json['localFilePath'];
    final contentType = json['contentType'];
    final enqueuedAtRaw = json['enqueuedAt'];
    final retryCountRaw = json['retryCount'];
    final lastErrorRaw = json['lastError'];
    final uploadedUrlRaw = json['uploadedUrl'];

    if (orderId is! String || orderId.trim().isEmpty) {
      throw const FormatException('Missing or invalid orderId.');
    }
    if (localFilePath is! String || localFilePath.trim().isEmpty) {
      throw const FormatException('Missing or invalid localFilePath.');
    }

    final parsedEnqueuedAt = enqueuedAtRaw is String
        ? DateTime.tryParse(enqueuedAtRaw)?.toUtc()
        : null;

    return PendingPodUpload(
      orderId: orderId.trim(),
      localFilePath: localFilePath.trim(),
      contentType: contentType is String && contentType.trim().isNotEmpty
          ? contentType.trim()
          : inferImageContentType(localFilePath),
      enqueuedAt:
          parsedEnqueuedAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      retryCount: retryCountRaw is int && retryCountRaw >= 0 ? retryCountRaw : 0,
      lastError: lastErrorRaw is String && lastErrorRaw.isNotEmpty
          ? lastErrorRaw
          : null,
      uploadedUrl: uploadedUrlRaw is String && uploadedUrlRaw.trim().isNotEmpty
          ? uploadedUrlRaw.trim()
          : null,
    );
  }

  final String orderId;
  final String localFilePath;
  final String contentType;
  final DateTime enqueuedAt;
  final int retryCount;
  final String? lastError;

  /// Persisted Storage download URL checkpoint once Storage upload succeeds,
  /// preventing redundant re-uploads if Firestore update fails on flaky 4G or
  /// if the OS later evicts the temporary local file.
  final String? uploadedUrl;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'orderId': orderId,
    'localFilePath': localFilePath,
    'contentType': contentType,
    'enqueuedAt': enqueuedAt.toUtc().toIso8601String(),
    'retryCount': retryCount,
    'lastError': lastError,
    'uploadedUrl': uploadedUrl,
  };

  PendingPodUpload copyWith({
    String? orderId,
    String? localFilePath,
    String? contentType,
    DateTime? enqueuedAt,
    int? retryCount,
    String? lastError,
    bool clearLastError = false,
    String? uploadedUrl,
    bool clearUploadedUrl = false,
  }) {
    return PendingPodUpload(
      orderId: orderId ?? this.orderId,
      localFilePath: localFilePath ?? this.localFilePath,
      contentType: contentType ?? this.contentType,
      enqueuedAt: enqueuedAt ?? this.enqueuedAt,
      retryCount: retryCount ?? this.retryCount,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      uploadedUrl: clearUploadedUrl ? null : (uploadedUrl ?? this.uploadedUrl),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PendingPodUpload &&
            orderId == other.orderId &&
            localFilePath == other.localFilePath &&
            contentType == other.contentType &&
            enqueuedAt.toUtc() == other.enqueuedAt.toUtc() &&
            retryCount == other.retryCount &&
            lastError == other.lastError &&
            uploadedUrl == other.uploadedUrl;
  }

  @override
  int get hashCode => Object.hash(
    orderId,
    localFilePath,
    contentType,
    enqueuedAt.toUtc(),
    retryCount,
    lastError,
    uploadedUrl,
  );
}

/// Outcome summary returned by [PendingUploadQueue.processQueue].
@immutable
class ProcessQueueReport {
  const ProcessQueueReport({
    this.uploadedOrderIds = const <String>[],
    this.failedOrderIds = const <String>[],
    this.droppedMissingFileOrderIds = const <String>[],
    this.skippedOffline = false,
    this.alreadyRunning = false,
  });

  const ProcessQueueReport.offline()
    : uploadedOrderIds = const <String>[],
      failedOrderIds = const <String>[],
      droppedMissingFileOrderIds = const <String>[],
      skippedOffline = true,
      alreadyRunning = false;

  const ProcessQueueReport.alreadyRunning()
    : uploadedOrderIds = const <String>[],
      failedOrderIds = const <String>[],
      droppedMissingFileOrderIds = const <String>[],
      skippedOffline = false,
      alreadyRunning = true;

  final List<String> uploadedOrderIds;
  final List<String> failedOrderIds;
  final List<String> droppedMissingFileOrderIds;
  final bool skippedOffline;
  final bool alreadyRunning;

  bool get hasFailures => failedOrderIds.isNotEmpty;
}

/// Uploads compressed POD photo bytes to Storage and returns its download URL.
typedef PodPhotoUploader =
    Future<String> Function({
      required String orderId,
      required Uint8List bytes,
      required String contentType,
    });

/// Updates the Firestore order document with the uploaded `podPhotoUrl`.
typedef OrderPodUrlUpdater =
    Future<void> Function({
      required String orderId,
      required String podPhotoUrl,
      required DateTime updatedAt,
    });

/// Persistent offline queue for Proof-of-Delivery (POD) photos.
///
/// When the shipper marks an order delivered offline, the compressed local
/// photo path + `orderId` are stored in [SharedPreferences]. Once
/// [Connectivity] reports network availability again, the queue uploads each
/// photo to Firebase Storage (`orders/{orderId}/pod.<ext>`) and updates
/// `podPhotoUrl` on `orders/{orderId}` in Cloud Firestore.
class PendingUploadQueue {
  PendingUploadQueue({
    Future<SharedPreferences> Function()? prefsProvider,
    Connectivity? connectivity,
    FirebaseStorage? storage,
    FirebaseFirestore? firestore,
    PodPhotoUploader? uploadPhoto,
    OrderPodUrlUpdater? updateOrderPodUrl,
    ImageCompressor? imageCompressor,
    DateTime Function()? clock,
    this.storageKey = kPendingPodUploadQueueKey,
    this.deleteLocalFileAfterUpload = false,
    this.retryBackoffBase = const Duration(seconds: 5),
    this.maxRetryBackoff = const Duration(minutes: 2),
    this.maxAutoRetryCount = 8,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _connectivity = connectivity ?? Connectivity(),
       _storage = storage,
       _firestore = firestore,
       _customUploadPhoto = uploadPhoto,
       _customUpdateOrderPodUrl = updateOrderPodUrl,
       _imageCompressor = imageCompressor ?? ImageCompressor(),
       _clock = clock ?? DateTime.now;

  final Future<SharedPreferences> Function() _prefsProvider;
  final Connectivity _connectivity;
  final FirebaseStorage? _storage;
  final FirebaseFirestore? _firestore;
  final PodPhotoUploader? _customUploadPhoto;
  final OrderPodUrlUpdater? _customUpdateOrderPodUrl;
  final ImageCompressor _imageCompressor;
  final DateTime Function() _clock;
  final String storageKey;
  final bool deleteLocalFileAfterUpload;
  final Duration retryBackoffBase;
  final Duration maxRetryBackoff;
  final int maxAutoRetryCount;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Timer? _retryTimer;
  bool _isProcessing = false;
  bool _rerunRequested = false;
  bool _disposed = false;

  bool get isListening => _connectivitySubscription != null;

  bool get isProcessing => _isProcessing;

  bool get hasScheduledRetry => _retryTimer?.isActive ?? false;

  /// Computes bounded exponential backoff delay for a given 1-based retry count.
  Duration computeRetryBackoff(int retryCount) {
    final exponent = math.max(0, math.min(retryCount - 1, 10));
    final scaledMs = retryBackoffBase.inMilliseconds * (1 << exponent);
    final cappedMs = math.min(scaledMs, maxRetryBackoff.inMilliseconds);
    return Duration(milliseconds: cappedMs);
  }

  /// Adds or replaces a pending POD upload for [orderId] in [SharedPreferences].
  Future<PendingPodUpload> enqueue({
    required String orderId,
    required String localFilePath,
    String? contentType,
  }) async {
    final trimmedOrderId = orderId.trim();
    final trimmedPath = localFilePath.trim();
    if (trimmedOrderId.isEmpty) {
      throw ArgumentError.value(orderId, 'orderId', 'Cannot be empty.');
    }
    if (trimmedPath.isEmpty) {
      throw ArgumentError.value(
        localFilePath,
        'localFilePath',
        'Cannot be empty.',
      );
    }

    final item = PendingPodUpload(
      orderId: trimmedOrderId,
      localFilePath: trimmedPath,
      contentType: contentType?.trim().isNotEmpty == true
          ? contentType!.trim()
          : inferImageContentType(trimmedPath),
      enqueuedAt: _clock().toUtc(),
    );

    final items = await getPendingItems();
    final updated = <PendingPodUpload>[
      for (final existing in items)
        if (existing.orderId != trimmedOrderId) existing,
      item,
    ];
    await _saveItems(updated);
    return item;
  }

  /// Returns all pending POD upload entries stored in [SharedPreferences].
  Future<List<PendingPodUpload>> getPendingItems() async {
    final prefs = await _prefsProvider();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <PendingPodUpload>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) {
        return const <PendingPodUpload>[];
      }
      final items = <PendingPodUpload>[];
      for (final entry in decoded) {
        if (entry is Map<String, dynamic>) {
          try {
            items.add(PendingPodUpload.fromJson(entry));
          } on FormatException {
            // Skip malformed item instead of breaking the whole queue.
          }
        }
      }
      return List<PendingPodUpload>.unmodifiable(items);
    } on FormatException {
      return const <PendingPodUpload>[];
    }
  }

  /// Removes a specific [orderId] from the pending queue.
  Future<void> removeOrder(String orderId) async {
    final trimmed = orderId.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final items = await getPendingItems();
    final remaining = items
        .where((item) => item.orderId != trimmed)
        .toList(growable: false);
    await _saveItems(remaining);
  }

  /// Clears all pending uploads from [SharedPreferences].
  Future<void> clear() async {
    final prefs = await _prefsProvider();
    await prefs.remove(storageKey);
  }

  /// Starts watching [Connectivity.onConnectivityChanged] and automatically
  /// flushes pending POD uploads whenever network connectivity returns.
  void startListening({bool syncImmediately = true}) {
    if (_disposed || _connectivitySubscription != null) {
      return;
    }
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      (results) {
        if (_disposed) {
          return;
        }
        if (hasNetworkConnection(results)) {
          unawaited(processQueue());
        }
      },
      onError: (Object _) {
        // Ignore transient platform connectivity stream errors.
      },
    );

    if (syncImmediately) {
      unawaited(processQueue());
    }
  }

  /// Stops listening to connectivity changes and cancels any pending retry timer.
  Future<void> stopListening() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
  }

  /// Releases resources and cancels the connectivity listener and timers.
  Future<void> dispose() async {
    _disposed = true;
    await stopListening();
  }

  /// Processes all queued POD uploads sequentially when online.
  ///
  /// - If a photo was already uploaded to Storage (`uploadedUrl != null`) and
  ///   only the Firestore update previously failed, skips re-uploading even if
  ///   the OS later evicted the local temp file.
  /// - Stops mid-batch if connectivity drops offline so remaining items do not
  ///   burn retry attempts.
  /// - Schedules an exponential backoff retry when failures occur while
  ///   [isListening] is active on a flaky connection.
  Future<ProcessQueueReport> processQueue() async {
    if (_disposed) {
      return const ProcessQueueReport();
    }
    if (_isProcessing) {
      _rerunRequested = true;
      return const ProcessQueueReport.alreadyRunning();
    }

    _retryTimer?.cancel();
    _retryTimer = null;
    _isProcessing = true;
    var shouldRerun = false;
    try {
      final connectivityResults = await _connectivity.checkConnectivity();
      if (!hasNetworkConnection(connectivityResults)) {
        return const ProcessQueueReport.offline();
      }

      final snapshot = await getPendingItems();
      if (snapshot.isEmpty) {
        return const ProcessQueueReport();
      }

      final uploaded = <String>[];
      final failed = <String>[];
      final droppedMissing = <String>[];
      var minFailedRetryCount = maxAutoRetryCount + 1;

      for (final item in snapshot) {
        if (_disposed) {
          break;
        }

        final file = File(item.localFilePath);
        try {
          var downloadUrl = item.uploadedUrl;

          if (downloadUrl == null) {
            if (!await file.exists()) {
              await _removeIfMatching(item);
              droppedMissing.add(item.orderId);
              continue;
            }

            final Uint8List rawBytes;
            try {
              rawBytes = await file.readAsBytes();
            } on PathNotFoundException {
              await _removeIfMatching(item);
              droppedMissing.add(item.orderId);
              continue;
            }

            if (rawBytes.isEmpty) {
              await _removeIfMatching(item);
              droppedMissing.add(item.orderId);
              continue;
            }

            var bytesToUpload = rawBytes;
            var contentType = item.contentType;
            if (bytesToUpload.length > kMaxCompressedImageBytes) {
              final compressed = await _imageCompressor.compressBytes(
                bytesToUpload,
                maxBytes: kMaxCompressedImageBytes,
                format: CompressFormat.webp,
              );
              bytesToUpload = compressed.bytes;
              contentType = compressed.mimeType;
            }

            downloadUrl = await _uploadPhotoBytes(
              orderId: item.orderId,
              bytes: bytesToUpload,
              contentType: contentType,
            );
            await _checkpointUploadedUrl(item, downloadUrl);
          }

          await _updateOrderPodPhotoUrl(
            orderId: item.orderId,
            podPhotoUrl: downloadUrl,
            updatedAt: _clock().toUtc(),
          );

          await _removeIfMatching(item);
          uploaded.add(item.orderId);

          if (deleteLocalFileAfterUpload) {
            await _tryDeleteFile(file);
          }
        } catch (error) {
          final nextRetryCount = item.retryCount + 1;
          await _recordFailure(item, error.toString());
          failed.add(item.orderId);
          if (nextRetryCount < minFailedRetryCount) {
            minFailedRetryCount = nextRetryCount;
          }

          // Re-check connectivity after an error: if the phone dropped offline
          // mid-batch, stop immediately instead of burning retries on others.
          final currentConnectivity = await _connectivity.checkConnectivity();
          if (!hasNetworkConnection(currentConnectivity)) {
            break;
          }
        }
      }

      if (failed.isNotEmpty &&
          isListening &&
          !_disposed &&
          minFailedRetryCount <= maxAutoRetryCount) {
        _scheduleRetry(minFailedRetryCount);
      }

      return ProcessQueueReport(
        uploadedOrderIds: List<String>.unmodifiable(uploaded),
        failedOrderIds: List<String>.unmodifiable(failed),
        droppedMissingFileOrderIds: List<String>.unmodifiable(droppedMissing),
      );
    } finally {
      shouldRerun = _rerunRequested && !_disposed && !hasScheduledRetry;
      _rerunRequested = false;
      _isProcessing = false;
      if (shouldRerun) {
        unawaited(processQueue());
      }
    }
  }

  void _scheduleRetry(int retryCount) {
    _retryTimer?.cancel();
    final delay = computeRetryBackoff(retryCount);
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!_disposed && isListening) {
        unawaited(processQueue());
      }
    });
  }

  Future<void> _checkpointUploadedUrl(
    PendingPodUpload target,
    String uploadedUrl,
  ) async {
    final current = await getPendingItems();
    final updated = current.map((entry) {
      if (entry.orderId == target.orderId &&
          entry.localFilePath == target.localFilePath &&
          entry.enqueuedAt.toUtc() == target.enqueuedAt.toUtc()) {
        return entry.copyWith(uploadedUrl: uploadedUrl);
      }
      return entry;
    }).toList(growable: false);
    await _saveItems(updated);
  }

  Future<String> _uploadPhotoBytes({
    required String orderId,
    required Uint8List bytes,
    required String contentType,
  }) async {
    final customUploader = _customUploadPhoto;
    if (customUploader != null) {
      return customUploader(
        orderId: orderId,
        bytes: bytes,
        contentType: contentType,
      );
    }

    final storage = _storage ?? FirebaseStorage.instance;
    final storagePath = buildPodStoragePath(
      orderId: orderId,
      contentType: contentType,
    );
    final ref = storage.ref().child(storagePath);
    await ref.putData(bytes, SettableMetadata(contentType: contentType));
    return ref.getDownloadURL();
  }

  Future<void> _updateOrderPodPhotoUrl({
    required String orderId,
    required String podPhotoUrl,
    required DateTime updatedAt,
  }) async {
    final customUpdater = _customUpdateOrderPodUrl;
    if (customUpdater != null) {
      return customUpdater(
        orderId: orderId,
        podPhotoUrl: podPhotoUrl,
        updatedAt: updatedAt,
      );
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    await firestore.collection(FirestoreCollections.orders).doc(orderId).update(
      <String, dynamic>{
        'podPhotoUrl': podPhotoUrl,
        'updatedAt': Timestamp.fromDate(updatedAt.toUtc()),
      },
    );
  }

  /// Removes [target] only if the stored entry still points to the same file
  /// path and timestamp, preventing a stale upload from erasing a newer photo.
  Future<void> _removeIfMatching(PendingPodUpload target) async {
    final current = await getPendingItems();
    final updated = current
        .where(
          (entry) =>
              !(entry.orderId == target.orderId &&
                  entry.localFilePath == target.localFilePath &&
                  entry.enqueuedAt.toUtc() == target.enqueuedAt.toUtc()),
        )
        .toList(growable: false);
    await _saveItems(updated);
  }

  Future<void> _recordFailure(PendingPodUpload target, String error) async {
    final current = await getPendingItems();
    final updated = current.map((entry) {
      if (entry.orderId == target.orderId &&
          entry.localFilePath == target.localFilePath &&
          entry.enqueuedAt.toUtc() == target.enqueuedAt.toUtc()) {
        return entry.copyWith(
          retryCount: entry.retryCount + 1,
          lastError: error,
        );
      }
      return entry;
    }).toList(growable: false);
    await _saveItems(updated);
  }

  Future<void> _saveItems(List<PendingPodUpload> items) async {
    final prefs = await _prefsProvider();
    if (items.isEmpty) {
      await prefs.remove(storageKey);
      return;
    }
    final payload = jsonEncode(
      items.map((item) => item.toJson()).toList(growable: false),
    );
    await prefs.setString(storageKey, payload);
  }

  Future<void> _tryDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup only.
    }
  }
}

/// Riverpod provider for [Connectivity]. Override in tests with a mock.
final connectivityProvider = Provider<Connectivity>((ref) => Connectivity());

/// Riverpod provider for [PendingUploadQueue], automatically disposed with ref.
final pendingUploadQueueProvider = Provider<PendingUploadQueue>((ref) {
  final queue = PendingUploadQueue(
    connectivity: ref.watch(connectivityProvider),
    storage: ref.watch(firebaseStorageProvider),
    firestore: ref.watch(firebaseFirestoreProvider),
    imageCompressor: ref.watch(imageCompressorProvider),
  );
  ref.onDispose(() {
    unawaited(queue.dispose());
  });
  return queue;
});
