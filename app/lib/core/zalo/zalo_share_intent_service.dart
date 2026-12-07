import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// Immutable representation of a text payload received via Android `ACTION_SEND`.
@immutable
class SharedZaloPayload {
  const SharedZaloPayload({
    required this.id,
    required this.rawText,
    required this.receivedAt,
  });

  final int id;
  final String rawText;
  final DateTime receivedAt;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SharedZaloPayload &&
            id == other.id &&
            rawText == other.rawText &&
            receivedAt.toUtc() == other.receivedAt.toUtc();
  }

  @override
  int get hashCode => Object.hash(id, rawText, receivedAt.toUtc());
}

/// Extracts shared plain-text / URL content from `receive_sharing_intent` items.
///
/// Combines `SharedMediaType.text` and `SharedMediaType.url` payloads (plus
/// optional `message` text) and ignores non-text binary media items.
String? extractSharedTextFromMedia(List<SharedMediaFile> files) {
  if (files.isEmpty) {
    return null;
  }

  final parts = <String>[];
  for (final file in files) {
    final isTextLike =
        file.type == SharedMediaType.text ||
        file.type == SharedMediaType.url ||
        (file.mimeType?.toLowerCase().startsWith('text/') ?? false);
    if (!isTextLike) {
      continue;
    }

    final primary = file.path.trim();
    if (primary.isNotEmpty) {
      parts.add(primary);
    }

    final extraMessage = file.message?.trim();
    if (extraMessage != null &&
        extraMessage.isNotEmpty &&
        extraMessage != primary) {
      parts.add(extraMessage);
    }
  }

  if (parts.isEmpty) {
    return null;
  }
  return parts.join('\n');
}

/// Bridges Android `ACTION_SEND` (`text/plain` from Zalo) into the Flutter app
/// for both cold starts (`getInitialMedia`) and running/warm starts
/// (`getMediaStream`).
class ZaloShareIntentService {
  ZaloShareIntentService({
    ReceiveSharingIntent? sharingIntent,
  }) : _sharingIntent = sharingIntent;

  final ReceiveSharingIntent? _sharingIntent;
  StreamSubscription<List<SharedMediaFile>>? _mediaSubscription;
  bool _disposed = false;

  ReceiveSharingIntent get _resolvedIntent =>
      _sharingIntent ?? ReceiveSharingIntent.instance;

  bool get isListening => _mediaSubscription != null;

  /// Begins listening to warm-start share intents and checks for a cold-start
  /// initial intent once.
  ///
  /// Safely ignores [MissingPluginException] / [PlatformException] in widget
  /// tests or unsupported platforms.
  Future<void> start({
    required void Function(String sharedText) onSharedText,
  }) async {
    if (_disposed || _mediaSubscription != null) {
      return;
    }

    try {
      _mediaSubscription = _resolvedIntent.getMediaStream().listen(
        (files) {
          if (_disposed) {
            return;
          }
          final text = extractSharedTextFromMedia(files);
          if (text != null) {
            onSharedText(text);
          }
        },
        onError: (Object error) {
          debugPrint('ZaloShareIntentService: stream error: $error');
        },
      );
    } on MissingPluginException {
      return;
    } on PlatformException catch (error) {
      debugPrint('ZaloShareIntentService: stream init skipped: $error');
    } on UnimplementedError {
      return;
    }

    try {
      final initialFiles = await _resolvedIntent.getInitialMedia();
      if (_disposed) {
        return;
      }
      final initialText = extractSharedTextFromMedia(initialFiles);
      if (initialText != null) {
        onSharedText(initialText);
        try {
          await _resolvedIntent.reset();
        } catch (error) {
          debugPrint('ZaloShareIntentService: reset skipped: $error');
        }
      }
    } on MissingPluginException {
      // Safe no-op in tests or non-Android platforms.
    } on PlatformException catch (error) {
      debugPrint('ZaloShareIntentService: getInitialMedia skipped: $error');
    } on UnimplementedError {
      // Safe no-op when plugin implementation is unavailable.
    }
  }

  /// Stops listening to incoming share intents.
  Future<void> stop() async {
    await _mediaSubscription?.cancel();
    _mediaSubscription = null;
  }

  /// Releases resources when the provider is disposed.
  Future<void> dispose() async {
    _disposed = true;
    await stop();
  }
}

/// Holds the latest unconsumed Zalo share payload so `CreateOrderScreen` can
/// auto-fill it even on warm starts or after signing in.
class PendingZaloShareNotifier extends Notifier<SharedZaloPayload?> {
  int _nextId = 1;

  @override
  SharedZaloPayload? build() => null;

  /// Records a new incoming shared Zalo text payload.
  SharedZaloPayload? enqueueSharedText(String rawText, {DateTime? now}) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final payload = SharedZaloPayload(
      id: _nextId++,
      rawText: trimmed,
      receivedAt: (now ?? DateTime.now()).toUtc(),
    );
    state = payload;
    return payload;
  }

  /// Marks [payloadId] as consumed so it is never applied twice.
  void consume(int payloadId) {
    if (state?.id == payloadId) {
      state = null;
    }
  }

  void clear() {
    state = null;
  }
}

/// Riverpod provider for [ZaloShareIntentService].
final zaloShareIntentServiceProvider = Provider<ZaloShareIntentService>((ref) {
  final service = ZaloShareIntentService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Riverpod provider holding the latest pending Zalo share text payload.
final pendingZaloShareProvider =
    NotifierProvider<PendingZaloShareNotifier, SharedZaloPayload?>(
      PendingZaloShareNotifier.new,
    );
