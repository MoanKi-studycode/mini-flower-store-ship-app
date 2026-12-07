import 'dart:async';

import 'package:flower_ship_app/core/zalo/zalo_share_intent_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

void main() {
  group('extractSharedTextFromMedia', () {
    test('extracts text and url items and ignores binary image/video files', () {
      final result = extractSharedTextFromMedia(<SharedMediaFile>[
        SharedMediaFile(
          path: '/storage/emulated/0/photo.jpg',
          type: SharedMediaType.image,
          mimeType: 'image/jpeg',
        ),
        SharedMediaFile(
          path: 'https://maps.app.goo.gl/abc123',
          type: SharedMediaType.url,
          message: '0905123456 Giao cổng sau',
        ),
      ]);

      expect(
        result,
        'https://maps.app.goo.gl/abc123\n0905123456 Giao cổng sau',
      );
    });

    test('returns null when list is empty or only non-text media', () {
      expect(extractSharedTextFromMedia(const <SharedMediaFile>[]), isNull);
      expect(
        extractSharedTextFromMedia(<SharedMediaFile>[
          SharedMediaFile(
            path: '/tmp/video.mp4',
            type: SharedMediaType.video,
          ),
        ]),
        isNull,
      );
    });
  });

  group('ZaloShareIntentService', () {
    test('handles both cold-start initial media and warm-start media stream', () async {
      final streamController =
          StreamController<List<SharedMediaFile>>.broadcast();
      addTearDown(streamController.close);

      ReceiveSharingIntent.setMockValues(
        initialMedia: <SharedMediaFile>[
          SharedMediaFile(
            path: '0905111222 https://maps.app.goo.gl/cold',
            type: SharedMediaType.text,
            mimeType: 'text/plain',
          ),
        ],
        mediaStream: streamController.stream,
      );

      final received = <String>[];
      final service = ZaloShareIntentService();
      addTearDown(service.dispose);

      await service.start(onSharedText: received.add);

      expect(service.isListening, isTrue);
      expect(received, <String>['0905111222 https://maps.app.goo.gl/cold']);
      // reset() cleared initial media so a subsequent read is empty.
      expect(await ReceiveSharingIntent.instance.getInitialMedia(), isEmpty);

      // Emit a warm-start share while app is open.
      streamController.add(<SharedMediaFile>[
        SharedMediaFile(
          path: '0905999888 https://maps.app.goo.gl/warm',
          type: SharedMediaType.text,
          mimeType: 'text/plain',
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(received, <String>[
        '0905111222 https://maps.app.goo.gl/cold',
        '0905999888 https://maps.app.goo.gl/warm',
      ]);
    });
  });

  group('PendingZaloShareNotifier', () {
    test('enqueues payloads with incremental ids and consumes only matching id', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(pendingZaloShareProvider.notifier);
      final first = notifier.enqueueSharedText('  0905123456 Nha Trang  ');
      expect(first, isNotNull);
      expect(first!.id, 1);
      expect(container.read(pendingZaloShareProvider), first);

      final second = notifier.enqueueSharedText('0905999888 23 Tran Phu');
      expect(second!.id, 2);

      // Consuming stale id=1 must NOT clear newer id=2.
      notifier.consume(1);
      expect(container.read(pendingZaloShareProvider), second);

      notifier.consume(2);
      expect(container.read(pendingZaloShareProvider), isNull);
    });
  });
}
