import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flower_ship_app/core/media/pending_upload_queue.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockConnectivity extends Mock implements Connectivity {}

void main() {
  late Directory tempDir;
  late MockConnectivity mockConnectivity;
  late StreamController<List<ConnectivityResult>> connectivityController;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('pending_upload_queue_');
    mockConnectivity = MockConnectivity();
    connectivityController =
        StreamController<List<ConnectivityResult>>.broadcast();

    when(
      () => mockConnectivity.onConnectivityChanged,
    ).thenAnswer((_) => connectivityController.stream);
    when(
      () => mockConnectivity.checkConnectivity(),
    ).thenAnswer((_) async => <ConnectivityResult>[ConnectivityResult.wifi]);
  });

  tearDown(() async {
    await connectivityController.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> createTempPhoto(String name, int sizeBytes) async {
    final file = File('${tempDir.path}/$name');
    await file.writeAsBytes(Uint8List(sizeBytes));
    return file;
  }

  group('PendingUploadQueue helpers', () {
    test('hasNetworkConnection returns false only when all results are none', () {
      expect(hasNetworkConnection(const <ConnectivityResult>[]), isFalse);
      expect(
        hasNetworkConnection(const <ConnectivityResult>[
          ConnectivityResult.none,
        ]),
        isFalse,
      );
      expect(
        hasNetworkConnection(const <ConnectivityResult>[
          ConnectivityResult.mobile,
        ]),
        isTrue,
      );
      expect(
        hasNetworkConnection(const <ConnectivityResult>[
          ConnectivityResult.wifi,
        ]),
        isTrue,
      );
    });

    test('buildPodStoragePath targets orders/{orderId}/pod.<ext>', () {
      expect(
        buildPodStoragePath(orderId: 'ord-1'),
        'orders/ord-1/pod.webp',
      );
      expect(
        buildPodStoragePath(orderId: 'ord-2', contentType: 'image/jpeg'),
        'orders/ord-2/pod.jpg',
      );
      expect(inferImageContentType('/tmp/photo.JPG'), 'image/jpeg');
      expect(inferImageContentType('/tmp/photo.webp'), 'image/webp');
    });
  });

  group('PendingUploadQueue persistence', () {
    test(
      'enqueue saves to SharedPreferences and deduplicates by orderId',
      () async {
        var now = DateTime.utc(2026, 12, 6, 8, 0);
        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          clock: () => now,
        );
        addTearDown(queue.dispose);

        await queue.enqueue(
          orderId: 'ord-1',
          localFilePath: '${tempDir.path}/pod_old.webp',
        );
        now = now.add(const Duration(minutes: 1));
        await queue.enqueue(
          orderId: 'ord-1',
          localFilePath: '${tempDir.path}/pod_new.webp',
        );
        await queue.enqueue(
          orderId: 'ord-2',
          localFilePath: '${tempDir.path}/pod_2.jpg',
        );

        final items = await queue.getPendingItems();
        expect(items, hasLength(2));
        expect(items[0].orderId, 'ord-1');
        expect(items[0].localFilePath, '${tempDir.path}/pod_new.webp');
        expect(items[1].orderId, 'ord-2');
        expect(items[1].contentType, 'image/jpeg');
      },
    );

    test('enqueue rejects empty orderId or localFilePath', () async {
      final queue = PendingUploadQueue(connectivity: mockConnectivity);
      addTearDown(queue.dispose);

      await expectLater(
        () => queue.enqueue(orderId: '   ', localFilePath: '/tmp/a.webp'),
        throwsArgumentError,
      );
      await expectLater(
        () => queue.enqueue(orderId: 'ord-1', localFilePath: ''),
        throwsArgumentError,
      );
    });

    test('getPendingItems recovers safely from corrupted JSON', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        kPendingPodUploadQueueKey: '{broken_json',
      });
      final queue = PendingUploadQueue(connectivity: mockConnectivity);
      addTearDown(queue.dispose);

      expect(await queue.getPendingItems(), isEmpty);
    });
  });

  group('PendingUploadQueue sync & retry', () {
    test('skips processing while offline and keeps items intact', () async {
      when(() => mockConnectivity.checkConnectivity()).thenAnswer(
        (_) async => const <ConnectivityResult>[ConnectivityResult.none],
      );

      final photo = await createTempPhoto('pod_offline.webp', 12 * 1024);
      var uploadCalled = false;

      final queue = PendingUploadQueue(
        connectivity: mockConnectivity,
        uploadPhoto: ({
          required String orderId,
          required Uint8List bytes,
          required String contentType,
        }) async {
          uploadCalled = true;
          return 'https://storage.example/pod.webp';
        },
        updateOrderPodUrl: ({
          required String orderId,
          required String podPhotoUrl,
          required DateTime updatedAt,
        }) async {},
      );
      addTearDown(queue.dispose);

      await queue.enqueue(orderId: 'ord-off', localFilePath: photo.path);
      final report = await queue.processQueue();

      expect(report.skippedOffline, isTrue);
      expect(uploadCalled, isFalse);
      expect(await queue.getPendingItems(), hasLength(1));
    });

    test(
      'uploads queued POD photo, updates Firestore podPhotoUrl, and removes entry',
      () async {
        final photo = await createTempPhoto('pod_1.webp', 64 * 1024);
        final fixedTime = DateTime.utc(2026, 12, 6, 9, 30);

        final uploadedCalls = <(String, int, String)>[];
        final firestoreUpdates = <(String, String, DateTime)>[];

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          clock: () => fixedTime,
          deleteLocalFileAfterUpload: true,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            uploadedCalls.add((orderId, bytes.length, contentType));
            return 'https://firebasestorage.googleapis.com/orders/$orderId/pod.webp';
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {
            firestoreUpdates.add((orderId, podPhotoUrl, updatedAt));
          },
        );
        addTearDown(queue.dispose);

        await queue.enqueue(orderId: 'ord-100', localFilePath: photo.path);
        final report = await queue.processQueue();

        expect(report.skippedOffline, isFalse);
        expect(report.uploadedOrderIds, <String>['ord-100']);
        expect(report.failedOrderIds, isEmpty);
        expect(uploadedCalls, <(String, int, String)>[
          ('ord-100', 64 * 1024, 'image/webp'),
        ]);
        expect(firestoreUpdates, <(String, String, DateTime)>[
          (
            'ord-100',
            'https://firebasestorage.googleapis.com/orders/ord-100/pod.webp',
            fixedTime,
          ),
        ]);
        expect(await queue.getPendingItems(), isEmpty);
        expect(await photo.exists(), isFalse);
      },
    );

    test(
      're-compresses queued photo exceeding 250KB before uploading',
      () async {
        final oversizedPhoto = await createTempPhoto(
          'pod_big.jpg',
          350 * 1024,
        );
        var uploadedSize = 0;
        var uploadedContentType = '';

        final compressor = ImageCompressor(
          compressBytesAdapter: ({
            required Uint8List bytes,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async => Uint8List(180 * 1024),
        );

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          imageCompressor: compressor,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            uploadedSize = bytes.length;
            uploadedContentType = contentType;
            return 'https://storage.example/orders/$orderId/pod.webp';
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {},
        );
        addTearDown(queue.dispose);

        await queue.enqueue(
          orderId: 'ord-big',
          localFilePath: oversizedPhoto.path,
        );
        final report = await queue.processQueue();

        expect(report.uploadedOrderIds, <String>['ord-big']);
        expect(uploadedSize, 180 * 1024);
        expect(uploadedSize, lessThanOrEqualTo(kMaxCompressedImageBytes));
        expect(uploadedContentType, 'image/webp');
      },
    );

    test(
      'drops entry cleanly when local temp photo file was deleted from disk',
      () async {
        final missingPath = '${tempDir.path}/evicted_by_os.webp';
        var uploadCalled = false;

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            uploadCalled = true;
            return 'https://storage.example/pod.webp';
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {},
        );
        addTearDown(queue.dispose);

        await queue.enqueue(orderId: 'ord-gone', localFilePath: missingPath);
        final report = await queue.processQueue();

        expect(uploadCalled, isFalse);
        expect(report.droppedMissingFileOrderIds, <String>['ord-gone']);
        expect(report.uploadedOrderIds, isEmpty);
        expect(await queue.getPendingItems(), isEmpty);
      },
    );

    test(
      'keeps failed item with incremented retryCount and succeeds on retry',
      () async {
        final photo = await createTempPhoto('pod_flaky.webp', 32 * 1024);
        var attempt = 0;

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            attempt++;
            if (attempt == 1) {
              throw const SocketException('Network unstable');
            }
            return 'https://storage.example/orders/$orderId/pod.webp';
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {},
        );
        addTearDown(queue.dispose);

        await queue.enqueue(orderId: 'ord-flaky', localFilePath: photo.path);

        final firstReport = await queue.processQueue();
        expect(firstReport.failedOrderIds, <String>['ord-flaky']);
        final afterFail = await queue.getPendingItems();
        expect(afterFail, hasLength(1));
        expect(afterFail.first.retryCount, 1);
        expect(afterFail.first.lastError, contains('Network unstable'));

        final secondReport = await queue.processQueue();
        expect(secondReport.uploadedOrderIds, <String>['ord-flaky']);
        expect(secondReport.failedOrderIds, isEmpty);
        expect(await queue.getPendingItems(), isEmpty);
      },
    );

    test(
      'auto-syncs when connectivity_plus emits online event after offline',
      () async {
        final photo = await createTempPhoto('pod_auto.webp', 20 * 1024);
        final syncedCompleter = Completer<String>();

        when(() => mockConnectivity.checkConnectivity()).thenAnswer(
          (_) async => const <ConnectivityResult>[ConnectivityResult.none],
        );

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async => 'https://storage.example/orders/$orderId/pod.webp',
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {
            if (!syncedCompleter.isCompleted) {
              syncedCompleter.complete(podPhotoUrl);
            }
          },
        );
        addTearDown(queue.dispose);

        await queue.enqueue(orderId: 'ord-auto', localFilePath: photo.path);
        queue.startListening(syncImmediately: false);
        expect(queue.isListening, isTrue);

        // Connectivity returns to 4G mobile.
        when(() => mockConnectivity.checkConnectivity()).thenAnswer(
          (_) async => const <ConnectivityResult>[ConnectivityResult.mobile],
        );
        connectivityController.add(const <ConnectivityResult>[
          ConnectivityResult.mobile,
        ]);

        final updatedUrl = await syncedCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(
          updatedUrl,
          'https://storage.example/orders/ord-auto/pod.webp',
        );

        // Allow queue removal microtask to finish.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await queue.getPendingItems(), isEmpty);
      },
    );

    test(
      'reuses uploadedUrl checkpoint when Firestore fails and temp file is evicted',
      () async {
        final photo = await createTempPhoto('pod_checkpoint.webp', 16 * 1024);
        var uploadCalls = 0;
        var firestoreCalls = 0;
        String? syncedUrl;

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            uploadCalls++;
            return 'https://storage.example/orders/$orderId/pod.webp';
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {
            firestoreCalls++;
            if (firestoreCalls == 1) {
              throw StateError('Firestore temporary deadline exceeded');
            }
            syncedUrl = podPhotoUrl;
          },
        );
        addTearDown(queue.dispose);

        await queue.enqueue(
          orderId: 'ord-ckpt',
          localFilePath: photo.path,
        );

        final firstReport = await queue.processQueue();
        expect(firstReport.failedOrderIds, <String>['ord-ckpt']);
        expect(uploadCalls, 1);

        // Simulate Android evicting the temporary photo before retry.
        await photo.delete();
        expect(await photo.exists(), isFalse);

        final queuedAfterFail = await queue.getPendingItems();
        expect(
          queuedAfterFail.single.uploadedUrl,
          'https://storage.example/orders/ord-ckpt/pod.webp',
        );

        final secondReport = await queue.processQueue();
        expect(secondReport.uploadedOrderIds, <String>['ord-ckpt']);
        expect(secondReport.droppedMissingFileOrderIds, isEmpty);
        expect(uploadCalls, 1);
        expect(firestoreCalls, 2);
        expect(syncedUrl, 'https://storage.example/orders/ord-ckpt/pod.webp');
        expect(await queue.getPendingItems(), isEmpty);
      },
    );

    test(
      'stops mid-batch when device drops offline after an item failure',
      () async {
        final photo1 = await createTempPhoto('pod_batch_1.webp', 10 * 1024);
        final photo2 = await createTempPhoto('pod_batch_2.webp', 10 * 1024);
        var checkCalls = 0;
        final attemptedOrders = <String>[];

        when(() => mockConnectivity.checkConnectivity()).thenAnswer((_) async {
          checkCalls++;
          if (checkCalls == 1) {
            return const <ConnectivityResult>[ConnectivityResult.mobile];
          }
          return const <ConnectivityResult>[ConnectivityResult.none];
        });

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            attemptedOrders.add(orderId);
            throw const SocketException('Connection lost');
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {},
        );
        addTearDown(queue.dispose);

        await queue.enqueue(orderId: 'ord-b1', localFilePath: photo1.path);
        await queue.enqueue(orderId: 'ord-b2', localFilePath: photo2.path);

        final report = await queue.processQueue();
        expect(attemptedOrders, <String>['ord-b1']);
        expect(report.failedOrderIds, <String>['ord-b1']);

        final remaining = await queue.getPendingItems();
        expect(remaining, hasLength(2));
        expect(remaining[0].retryCount, 1);
        expect(remaining[1].retryCount, 0);
      },
    );

    test(
      'automatically retries with exponential backoff on flaky connection while listening',
      () async {
        final photo = await createTempPhoto('pod_backoff.webp', 14 * 1024);
        final recovered = Completer<String>();
        var attempts = 0;

        final queue = PendingUploadQueue(
          connectivity: mockConnectivity,
          retryBackoffBase: const Duration(milliseconds: 25),
          maxRetryBackoff: const Duration(milliseconds: 100),
          uploadPhoto: ({
            required String orderId,
            required Uint8List bytes,
            required String contentType,
          }) async {
            attempts++;
            if (attempts == 1) {
              throw const SocketException('Flaky 4G packet loss');
            }
            return 'https://storage.example/orders/$orderId/pod.webp';
          },
          updateOrderPodUrl: ({
            required String orderId,
            required String podPhotoUrl,
            required DateTime updatedAt,
          }) async {
            if (!recovered.isCompleted) {
              recovered.complete(podPhotoUrl);
            }
          },
        );
        addTearDown(queue.dispose);

        expect(
          queue.computeRetryBackoff(1),
          const Duration(milliseconds: 25),
        );
        expect(
          queue.computeRetryBackoff(2),
          const Duration(milliseconds: 50),
        );
        expect(
          queue.computeRetryBackoff(5),
          const Duration(milliseconds: 100),
        );

        await queue.enqueue(orderId: 'ord-backoff', localFilePath: photo.path);
        queue.startListening(syncImmediately: true);

        final url = await recovered.future.timeout(const Duration(seconds: 5));
        expect(url, 'https://storage.example/orders/ord-backoff/pod.webp');
        expect(attempts, 2);

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await queue.getPendingItems(), isEmpty);
      },
    );
  });
}
