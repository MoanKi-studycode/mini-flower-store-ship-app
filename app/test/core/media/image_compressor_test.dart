import 'dart:io';
import 'dart:typed_data';

import 'package:flower_ship_app/core/media/image_compressor.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('image_compressor_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ImageCompressor', () {
    test('compresses file on first step when output is <= 250KB', () async {
      final source = File('${tempDir.path}/flower_raw.jpg');
      await source.writeAsBytes(Uint8List(400 * 1024));

      final qualitiesTried = <int>[];
      final compressor = ImageCompressor(
        compressFileAdapter: ({
          required String path,
          required int minWidth,
          required int minHeight,
          required int quality,
          required CompressFormat format,
        }) async {
          qualitiesTried.add(quality);
          expect(path, source.path);
          expect(format, CompressFormat.webp);
          return Uint8List(120 * 1024);
        },
      );

      final result = await compressor.compressFileToBytes(source);

      expect(result.sizeBytes, 120 * 1024);
      expect(result.sizeBytes, lessThanOrEqualTo(kMaxCompressedImageBytes));
      expect(result.attempts, 1);
      expect(result.qualityUsed, 80);
      expect(result.maxDimensionUsed, 1280);
      expect(result.mimeType, 'image/webp');
      expect(result.fileExtension, 'webp');
      expect(qualitiesTried, <int>[80]);
    });

    test(
      'steps down progressively until output fits <= 250KB limit',
      () async {
        final source = File('${tempDir.path}/large_wreath.jpg');
        await source.writeAsBytes(Uint8List(2 * 1024 * 1024));

        final attemptedSteps = <(int, int)>[];
        final compressor = ImageCompressor(
          compressFileAdapter: ({
            required String path,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async {
            attemptedSteps.add((minWidth, quality));
            if (quality > 55) {
              return Uint8List(320 * 1024);
            }
            return Uint8List(210 * 1024);
          },
        );

        final result = await compressor.compressFileToBytes(source);

        expect(result.sizeBytes, 210 * 1024);
        expect(result.attempts, 3);
        expect(result.qualityUsed, 55);
        expect(result.maxDimensionUsed, 1080);
        expect(attemptedSteps, <(int, int)>[
          (1280, 80),
          (1280, 65),
          (1080, 55),
        ]);
      },
    );

    test(
      'throws ImageCompressionException(exceedsMaxSize) if every step > 250KB',
      () async {
        final source = File('${tempDir.path}/uncompressible.jpg');
        await source.writeAsBytes(Uint8List(1024 * 1024));

        final compressor = ImageCompressor(
          compressFileAdapter: ({
            required String path,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async {
            return Uint8List(kMaxCompressedImageBytes + 1);
          },
        );

        await expectLater(
          () => compressor.compressFileToBytes(source),
          throwsA(
            isA<ImageCompressionException>()
                .having(
                  (e) => e.code,
                  'code',
                  ImageCompressionErrorCode.exceedsMaxSize,
                )
                .having(
                  (e) => e.lastAttemptBytes,
                  'lastAttemptBytes',
                  kMaxCompressedImageBytes + 1,
                ),
          ),
        );
      },
    );

    test('throws sourceNotFound when file does not exist', () async {
      final missing = File('${tempDir.path}/does_not_exist.jpg');
      final compressor = ImageCompressor();

      await expectLater(
        () => compressor.compressFileToBytes(missing),
        throwsA(
          isA<ImageCompressionException>().having(
            (e) => e.code,
            'code',
            ImageCompressionErrorCode.sourceNotFound,
          ),
        ),
      );
    });

    test('throws emptyInput for 0-byte file and empty Uint8List', () async {
      final emptyFile = File('${tempDir.path}/empty.jpg');
      await emptyFile.writeAsBytes(const <int>[]);
      final compressor = ImageCompressor();

      await expectLater(
        () => compressor.compressFileToBytes(emptyFile),
        throwsA(
          isA<ImageCompressionException>().having(
            (e) => e.code,
            'code',
            ImageCompressionErrorCode.emptyInput,
          ),
        ),
      );

      await expectLater(
        () => compressor.compressBytes(Uint8List(0)),
        throwsA(
          isA<ImageCompressionException>().having(
            (e) => e.code,
            'code',
            ImageCompressionErrorCode.emptyInput,
          ),
        ),
      );
    });

    test('throws invalidMaxBytes when maxBytes <= 0', () async {
      final compressor = ImageCompressor();

      await expectLater(
        () => compressor.compressBytes(Uint8List(16), maxBytes: 0),
        throwsA(
          isA<ImageCompressionException>().having(
            (e) => e.code,
            'code',
            ImageCompressionErrorCode.invalidMaxBytes,
          ),
        ),
      );
    });

    test(
      'throws compressionFailed when adapter throws or returns null',
      () async {
        final nullCompressor = ImageCompressor(
          compressBytesAdapter: ({
            required Uint8List bytes,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async => null,
        );

        await expectLater(
          () => nullCompressor.compressBytes(Uint8List(1024)),
          throwsA(
            isA<ImageCompressionException>().having(
              (e) => e.code,
              'code',
              ImageCompressionErrorCode.compressionFailed,
            ),
          ),
        );

        final throwingCompressor = ImageCompressor(
          compressBytesAdapter: ({
            required Uint8List bytes,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async => throw StateError('native codec error'),
        );

        await expectLater(
          () => throwingCompressor.compressBytes(Uint8List(1024)),
          throwsA(
            isA<ImageCompressionException>().having(
              (e) => e.code,
              'code',
              ImageCompressionErrorCode.compressionFailed,
            ),
          ),
        );
      },
    );

    test(
      'compressToFile writes compressed output to default and explicit paths',
      () async {
        final source = File('${tempDir.path}/pod_raw.jpg');
        await source.writeAsBytes(Uint8List(300 * 1024));

        final payload = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]);
        final compressor = ImageCompressor(
          compressFileAdapter: ({
            required String path,
            required int minWidth,
            required int minHeight,
            required int quality,
            required CompressFormat format,
          }) async => payload,
        );

        final defaultResult = await compressor.compressToFile(source);
        expect(defaultResult.file.path, endsWith('pod_raw_compressed.webp'));
        expect(await defaultResult.file.exists(), isTrue);
        expect(await defaultResult.file.readAsBytes(), payload);
        expect(defaultResult.sizeBytes, payload.length);

        final customPath = '${tempDir.path}/nested/pod_order_1.jpg';
        final customResult = await compressor.compressToFile(
          source,
          outputPath: customPath,
          format: CompressFormat.jpeg,
        );
        expect(customResult.file.path, customPath);
        expect(customResult.mimeType, 'image/jpeg');
        expect(customResult.fileExtension, 'jpg');
        expect(await customResult.file.readAsBytes(), payload);
        expect(await File('$customPath.part').exists(), isFalse);
      },
    );

    test(
      'compressToFile rejects outputPath equal to sourceFile.path',
      () async {
        final source = File('${tempDir.path}/same_path.jpg');
        await source.writeAsBytes(Uint8List(1024));
        final compressor = ImageCompressor();

        await expectLater(
          () => compressor.compressToFile(source, outputPath: source.path),
          throwsArgumentError,
        );
      },
    );

    test('format helpers and imageCompressorProvider work as expected', () {
      expect(mimeTypeForCompressFormat(CompressFormat.webp), 'image/webp');
      expect(mimeTypeForCompressFormat(CompressFormat.jpeg), 'image/jpeg');
      expect(mimeTypeForCompressFormat(CompressFormat.png), 'image/png');
      expect(mimeTypeForCompressFormat(CompressFormat.heic), 'image/heic');

      expect(fileExtensionForCompressFormat(CompressFormat.webp), 'webp');
      expect(fileExtensionForCompressFormat(CompressFormat.jpeg), 'jpg');
      expect(fileExtensionForCompressFormat(CompressFormat.png), 'png');
      expect(fileExtensionForCompressFormat(CompressFormat.heic), 'heic');

      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(imageCompressorProvider), isA<ImageCompressor>());
    });
  });
}
