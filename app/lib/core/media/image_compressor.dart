import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Strict maximum image size allowed for Firebase Storage uploads (`250 KB`).
///
/// Enforced by `AGENTS.md` and `PRD.md` (below the `500 KB` limit in
/// `storage.rules` to save Blaze storage/egress quota and speed up 4G uploads).
const int kMaxCompressedImageBytes = 250 * 1024;

/// A single compression step in the iterative quality/dimension ladder.
@immutable
class CompressionStep {
  const CompressionStep({
    required this.maxDimension,
    required this.quality,
  }) : assert(maxDimension > 0, 'maxDimension must be positive'),
       assert(quality >= 1 && quality <= 100, 'quality must be in 1..100');

  final int maxDimension;
  final int quality;
}

/// Default progressive compression ladder (from crisp to compact) until the
/// output fits within [kMaxCompressedImageBytes].
const List<CompressionStep> kDefaultCompressionSteps = <CompressionStep>[
  CompressionStep(maxDimension: 1280, quality: 80),
  CompressionStep(maxDimension: 1280, quality: 65),
  CompressionStep(maxDimension: 1080, quality: 55),
  CompressionStep(maxDimension: 960, quality: 45),
  CompressionStep(maxDimension: 800, quality: 35),
  CompressionStep(maxDimension: 640, quality: 25),
];

/// Error codes thrown by [ImageCompressor].
enum ImageCompressionErrorCode {
  sourceNotFound,
  emptyInput,
  invalidMaxBytes,
  compressionFailed,
  exceedsMaxSize,
}

/// Typed exception raised when image compression fails or cannot satisfy the
/// `<= 250 KB` size budget.
class ImageCompressionException implements Exception {
  const ImageCompressionException(
    this.code,
    this.message, {
    this.lastAttemptBytes,
    this.maxBytes,
  });

  final ImageCompressionErrorCode code;
  final String message;
  final int? lastAttemptBytes;
  final int? maxBytes;

  @override
  String toString() => 'ImageCompressionException(${code.name}): $message';
}

/// Result of compressing an image into in-memory bytes.
@immutable
class CompressedImageResult {
  const CompressedImageResult({
    required this.bytes,
    required this.format,
    required this.qualityUsed,
    required this.maxDimensionUsed,
    required this.attempts,
  });

  final Uint8List bytes;
  final CompressFormat format;
  final int qualityUsed;
  final int maxDimensionUsed;
  final int attempts;

  int get sizeBytes => bytes.length;

  String get mimeType => mimeTypeForCompressFormat(format);

  String get fileExtension => fileExtensionForCompressFormat(format);
}

/// Result of compressing an image and persisting it to a local [File].
@immutable
class CompressedImageFileResult {
  const CompressedImageFileResult({
    required this.file,
    required this.sizeBytes,
    required this.format,
    required this.qualityUsed,
    required this.maxDimensionUsed,
    required this.attempts,
  });

  final File file;
  final int sizeBytes;
  final CompressFormat format;
  final int qualityUsed;
  final int maxDimensionUsed;
  final int attempts;

  String get mimeType => mimeTypeForCompressFormat(format);

  String get fileExtension => fileExtensionForCompressFormat(format);
}

/// Maps [CompressFormat] to its HTTP/Firebase Storage MIME type.
String mimeTypeForCompressFormat(CompressFormat format) {
  switch (format) {
    case CompressFormat.webp:
      return 'image/webp';
    case CompressFormat.jpeg:
      return 'image/jpeg';
    case CompressFormat.png:
      return 'image/png';
    case CompressFormat.heic:
      return 'image/heic';
  }
}

/// Maps [CompressFormat] to its canonical file extension (without dot).
String fileExtensionForCompressFormat(CompressFormat format) {
  switch (format) {
    case CompressFormat.webp:
      return 'webp';
    case CompressFormat.jpeg:
      return 'jpg';
    case CompressFormat.png:
      return 'png';
    case CompressFormat.heic:
      return 'heic';
  }
}

/// Injectable file compression adapter for testing without platform channels.
typedef FileCompressCallback =
    Future<Uint8List?> Function({
      required String path,
      required int minWidth,
      required int minHeight,
      required int quality,
      required CompressFormat format,
    });

/// Injectable byte compression adapter for testing without platform channels.
typedef BytesCompressCallback =
    Future<Uint8List?> Function({
      required Uint8List bytes,
      required int minWidth,
      required int minHeight,
      required int quality,
      required CompressFormat format,
    });

Future<Uint8List?> _defaultCompressFile({
  required String path,
  required int minWidth,
  required int minHeight,
  required int quality,
  required CompressFormat format,
}) {
  return FlutterImageCompress.compressWithFile(
    path,
    minWidth: minWidth,
    minHeight: minHeight,
    quality: quality,
    format: format,
    autoCorrectionAngle: true,
    keepExif: false,
  );
}

Future<Uint8List?> _defaultCompressBytes({
  required Uint8List bytes,
  required int minWidth,
  required int minHeight,
  required int quality,
  required CompressFormat format,
}) async {
  return FlutterImageCompress.compressWithList(
    bytes,
    minWidth: minWidth,
    minHeight: minHeight,
    quality: quality,
    format: format,
    autoCorrectionAngle: true,
    keepExif: false,
  );
}

/// Compresses flower sample photos and POD delivery photos to `<= 250 KB`
/// using progressive WebP (or configured format) compression steps.
class ImageCompressor {
  ImageCompressor({
    FileCompressCallback? compressFileAdapter,
    BytesCompressCallback? compressBytesAdapter,
    List<CompressionStep> steps = kDefaultCompressionSteps,
  }) : assert(steps.isNotEmpty, 'steps must not be empty'),
       _compressFileAdapter = compressFileAdapter ?? _defaultCompressFile,
       _compressBytesAdapter = compressBytesAdapter ?? _defaultCompressBytes,
       _steps = List<CompressionStep>.unmodifiable(steps);

  final FileCompressCallback _compressFileAdapter;
  final BytesCompressCallback _compressBytesAdapter;
  final List<CompressionStep> _steps;

  /// Compresses [sourceFile] into bytes guaranteed to be `<= maxBytes`
  /// (default `250 KB`).
  ///
  /// Throws [ImageCompressionException] if the file does not exist, is empty,
  /// fails to compress, or still exceeds [maxBytes] after all steps.
  Future<CompressedImageResult> compressFileToBytes(
    File sourceFile, {
    int maxBytes = kMaxCompressedImageBytes,
    CompressFormat format = CompressFormat.webp,
  }) async {
    _validateMaxBytes(maxBytes);

    if (!await sourceFile.exists()) {
      throw ImageCompressionException(
        ImageCompressionErrorCode.sourceNotFound,
        'Không tìm thấy file ảnh nguồn: ${sourceFile.path}',
      );
    }

    final originalLength = await sourceFile.length();
    if (originalLength <= 0) {
      throw ImageCompressionException(
        ImageCompressionErrorCode.emptyInput,
        'File ảnh nguồn rỗng: ${sourceFile.path}',
      );
    }

    return _runCompressionLadder(
      maxBytes: maxBytes,
      format: format,
      attemptFn: (step) => _compressFileAdapter(
        path: sourceFile.path,
        minWidth: step.maxDimension,
        minHeight: step.maxDimension,
        quality: step.quality,
        format: format,
      ),
    );
  }

  /// Compresses in-memory [sourceBytes] into bytes guaranteed to be
  /// `<= maxBytes` (default `250 KB`).
  Future<CompressedImageResult> compressBytes(
    Uint8List sourceBytes, {
    int maxBytes = kMaxCompressedImageBytes,
    CompressFormat format = CompressFormat.webp,
  }) async {
    _validateMaxBytes(maxBytes);

    if (sourceBytes.isEmpty) {
      throw const ImageCompressionException(
        ImageCompressionErrorCode.emptyInput,
        'Dữ liệu ảnh đầu vào rỗng.',
      );
    }

    return _runCompressionLadder(
      maxBytes: maxBytes,
      format: format,
      attemptFn: (step) => _compressBytesAdapter(
        bytes: sourceBytes,
        minWidth: step.maxDimension,
        minHeight: step.maxDimension,
        quality: step.quality,
        format: format,
      ),
    );
  }

  /// Compresses [sourceFile] to `<= maxBytes` and writes the result atomically
  /// to [outputPath] (or a sibling `*_compressed.<ext>` file when omitted).
  ///
  /// Throws [ArgumentError] if [outputPath] resolves to the same path as
  /// [sourceFile] so the original photo is never corrupted in place.
  Future<CompressedImageFileResult> compressToFile(
    File sourceFile, {
    String? outputPath,
    int maxBytes = kMaxCompressedImageBytes,
    CompressFormat format = CompressFormat.webp,
  }) async {
    final targetPath = outputPath ?? _defaultOutputPath(sourceFile.path, format);
    final normalizedSource = Uri.file(
      sourceFile.absolute.path,
    ).normalizePath().toFilePath();
    final normalizedTarget = Uri.file(
      File(targetPath).absolute.path,
    ).normalizePath().toFilePath();
    if (normalizedSource == normalizedTarget) {
      throw ArgumentError.value(
        targetPath,
        'outputPath',
        'outputPath must differ from sourceFile.path to avoid corrupting '
            'the original photo in place.',
      );
    }

    final result = await compressFileToBytes(
      sourceFile,
      maxBytes: maxBytes,
      format: format,
    );

    final outputFile = File(targetPath);
    if (!await outputFile.parent.exists()) {
      await outputFile.parent.create(recursive: true);
    }

    // Write to a sibling temp file first and rename into place so an abrupt
    // app kill never leaves a half-written POD photo on disk.
    final tempFile = File('$targetPath.part');
    try {
      await tempFile.writeAsBytes(result.bytes, flush: true);
      if (await outputFile.exists()) {
        await outputFile.delete();
      }
      await tempFile.rename(targetPath);
    } catch (_) {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {
          // Best-effort cleanup of partial file.
        }
      }
      rethrow;
    }

    return CompressedImageFileResult(
      file: outputFile,
      sizeBytes: result.sizeBytes,
      format: result.format,
      qualityUsed: result.qualityUsed,
      maxDimensionUsed: result.maxDimensionUsed,
      attempts: result.attempts,
    );
  }

  void _validateMaxBytes(int maxBytes) {
    if (maxBytes <= 0) {
      throw ImageCompressionException(
        ImageCompressionErrorCode.invalidMaxBytes,
        'maxBytes phải lớn hơn 0 (nhận được $maxBytes).',
        maxBytes: maxBytes,
      );
    }
  }

  Future<CompressedImageResult> _runCompressionLadder({
    required int maxBytes,
    required CompressFormat format,
    required Future<Uint8List?> Function(CompressionStep step) attemptFn,
  }) async {
    int? lastAttemptBytes;
    var attempts = 0;

    for (final step in _steps) {
      attempts++;
      final Uint8List? compressed;
      try {
        compressed = await attemptFn(step);
      } catch (error) {
        throw ImageCompressionException(
          ImageCompressionErrorCode.compressionFailed,
          'Lỗi khi nén ảnh ở mức chất lượng ${step.quality}: $error',
          maxBytes: maxBytes,
        );
      }

      if (compressed == null || compressed.isEmpty) {
        continue;
      }

      lastAttemptBytes = compressed.length;
      if (compressed.length <= maxBytes) {
        return CompressedImageResult(
          bytes: compressed,
          format: format,
          qualityUsed: step.quality,
          maxDimensionUsed: step.maxDimension,
          attempts: attempts,
        );
      }
    }

    if (lastAttemptBytes == null) {
      throw ImageCompressionException(
        ImageCompressionErrorCode.compressionFailed,
        'Bộ nén ảnh không trả về dữ liệu hợp lệ sau $attempts lần thử.',
        maxBytes: maxBytes,
      );
    }

    throw ImageCompressionException(
      ImageCompressionErrorCode.exceedsMaxSize,
      'Ảnh sau khi nén vẫn còn $lastAttemptBytes bytes, vượt giới hạn '
      '$maxBytes bytes.',
      lastAttemptBytes: lastAttemptBytes,
      maxBytes: maxBytes,
    );
  }

  String _defaultOutputPath(String sourcePath, CompressFormat format) {
    final ext = fileExtensionForCompressFormat(format);
    final lastSlash = sourcePath.lastIndexOf(RegExp(r'[/\\]'));
    final lastDot = sourcePath.lastIndexOf('.');
    final basePath =
        lastDot > lastSlash ? sourcePath.substring(0, lastDot) : sourcePath;
    return '${basePath}_compressed.$ext';
  }
}

/// Riverpod provider for [ImageCompressor].
final imageCompressorProvider = Provider<ImageCompressor>(
  (ref) => ImageCompressor(),
);
