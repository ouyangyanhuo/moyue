import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

import 'package_import_task.dart';
import 'package_import_worker.dart';

class PackageArchiveLimits {
  const PackageArchiveLimits({
    this.compressedBytes = 128 * 1024 * 1024,
    this.totalBytes = 256 * 1024 * 1024,
    this.fileBytes = 64 * 1024 * 1024,
    this.entries = 4096,
  });
  final int compressedBytes, totalBytes, fileBytes, entries;
}

class DecodedPackageArchive {
  const DecodedPackageArchive(this.files, this.hashes);
  final Map<String, Uint8List> files;
  final Map<String, String> hashes;
}

/// Native platforms run codec/CRC/hash work in an isolate. Web uses compute's
/// supported same-event-loop fallback; it does not claim native parallelism.
class PackageArchiveCodec {
  static Future<DecodedPackageArchive> decode(
    Uint8List bytes, {
    PackageArchiveLimits limits = const PackageArchiveLimits(),
    bool isMoyue = false,
    PackageImportTask? task,
  }) async {
    if (bytes.length > limits.compressedBytes) {
      throw const DocumentFailure(
        DocumentFailureReason.packageTooLarge,
        '压缩包超过大小限制',
      );
    }
    try {
      return await runArchiveWorker(task, (bytes, limits, isMoyue), _decode);
    } on ImportCancelled {
      rethrow;
    } on DocumentFailure {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(
        DocumentFailure(DocumentFailureReason.invalidArchive, '$error'),
        stack,
      );
    }
  }

  static Future<Uint8List> encode(
    Map<String, Uint8List> files, {
    PackageArchiveLimits limits = const PackageArchiveLimits(),
  }) => compute(_encode, (files, limits), debugLabel: 'moyue-package-encode');

  static String safePath(String value) {
    final path = value.replaceAll('\\', '/');
    if (path.contains('\u0000') ||
        path.contains(':') ||
        path.startsWith('/') ||
        path.split('/').contains('..')) {
      throw const FormatException('压缩包包含不安全路径');
    }
    final normalized = p.posix.normalize(path);
    if (normalized == '.' || normalized.isEmpty) {
      throw const FormatException('压缩包包含不安全路径');
    }
    return normalized;
  }

  static const Set<String> _precompressedExtensions = {
    'epub',
    'webp',
    'jpg',
    'jpeg',
    'png',
    'gif',
    'avif',
    'heic',
    'heif',
  };

  /// 已压缩媒体文件在 ZIP 中使用 STORE（不压缩），避免纯 Dart Deflate 浪费 CPU。
  static bool shouldStoreUncompressed(String path) =>
      _precompressedExtensions.contains(_extension(path)) ||
      documentMediaTypes.containsKey(_extension(path));

  static String _extension(String path) =>
      p.posix.extension(path).replaceFirst('.', '').toLowerCase();

  static bool allowedPath(String path, {bool isMoyue = false}) =>
      path == 'meta.json' ||
      (isMoyue &&
          p.posix.dirname(path) == 'docs' &&
          DocumentImportPolicy.isBookFileName(path)) ||
      documentMediaTypes.containsKey(_extension(path)) ||
      const {
        'md',
        'html',
        'htm',
        'css',
        'js',
        'png',
        'jpg',
        'jpeg',
        'gif',
        'webp',
        'svg',
        'avif',
        'heic',
        'heif',
        'bmp',
        'ico',
      }.contains(_extension(path));

  static List<(String, ZipFileHeader)> inspect(
    InputStream input,
    PackageArchiveLimits limits, {
    bool isMoyue = false,
  }) {
    if (input.length > limits.compressedBytes) {
      throw const DocumentFailure(
        DocumentFailureReason.packageTooLarge,
        '压缩包超过大小限制',
      );
    }
    final directory = ZipDirectory()..read(input);
    if (directory.fileHeaders.length > limits.entries) {
      throw const DocumentFailure(
        DocumentFailureReason.packageTooLarge,
        '压缩包文件数量超过限制',
      );
    }
    final names = <String>{};
    var declaredTotal = 0;
    final pending = <(String, ZipFileHeader)>[];
    // Inspect all headers before inflating even the first file.
    for (final header in directory.fileHeaders) {
      final file = header.file!;
      final path = safePath(decodeArchiveFileName(file.filename));
      if (((header.externalFileAttributes >> 16) & 0xf000) == 0xa000) {
        throw const FormatException('压缩包不允许符号链接');
      }
      if (file.filename.endsWith('/') || file.filename.endsWith('\\')) continue;
      if (!allowedPath(path, isMoyue: isMoyue)) {
        throw DocumentFailure(
          DocumentFailureReason.unsupportedArchiveEntry,
          '压缩包包含不支持的文件类型：$path',
        );
      }
      if (!names.add(path.toLowerCase())) {
        throw FormatException('压缩包包含重复路径：$path');
      }
      if ((file.flags & 1) != 0) {
        throw const DocumentFailure(
          DocumentFailureReason.encryptedArchive,
          '暂不支持加密压缩包',
        );
      }
      if (header.uncompressedSize < 0 ||
          header.uncompressedSize > limits.fileBytes ||
          file.uncompressedSize > limits.fileBytes ||
          header.uncompressedSize > limits.totalBytes - declaredTotal) {
        throw const DocumentFailure(
          DocumentFailureReason.packageTooLarge,
          '压缩包解压后大小超过限制',
        );
      }
      // 内存和流式导入共用这次检查，解压后只需与中央目录核对一次。
      if (header.uncompressedSize != file.uncompressedSize ||
          header.crc32 != file.crc32) {
        throw FormatException('压缩包文件校验失败：$path');
      }
      if (file.unsupportedMethod != null ||
          !const {
            CompressionType.none,
            CompressionType.deflate,
            CompressionType.bzip2,
          }.contains(file.compressionMethod)) {
        throw const FormatException('不支持此 ZIP 压缩算法');
      }
      declaredTotal += header.uncompressedSize;
      pending.add((path, header));
    }
    if (pending.length < 2) {
      throw const DocumentFailure(
        DocumentFailureReason.tooFewFiles,
        'ZIP 或 .moyue 中至少需要包含 2 个文件',
      );
    }
    return pending;
  }

  static void extract(ZipFileHeader header, OutputStream output) {
    // archive 在每次写入前限制实际输出不超过条目声明的大小。
    try {
      header.file!
        ..throwOnError = true
        ..decompress(output);
    } on ArchiveLimitException {
      throw const DocumentFailure(
        DocumentFailureReason.packageTooLarge,
        '压缩包解压后大小超过限制',
      );
    }
  }

  static Future<DecodedPackageArchive> _decode(
    (Uint8List, PackageArchiveLimits, bool) request,
    ArchiveProgress? progress,
  ) async {
    final (bytes, limits, isMoyue) = request;
    final pending = inspect(InputMemoryStream(bytes), limits, isMoyue: isMoyue);
    final files = <String, Uint8List>{};
    final hashes = <String, String>{};
    for (final (path, header) in pending) {
      if (progress != null) {
        await progress.entry(files.length + 1, pending.length);
      }
      final output = OutputMemoryStream();
      extract(header, output);
      final data = output.getBytes();
      if (data.length != header.uncompressedSize ||
          getCrc32(data) != header.crc32) {
        throw FormatException('压缩包文件校验失败：$path');
      }
      files[path] = data;
      hashes[path] = MoyueHash.bytesSync(data);
    }
    return DecodedPackageArchive(files, hashes);
  }

  static Uint8List _encode(
    (Map<String, Uint8List>, PackageArchiveLimits) request,
  ) {
    final (files, limits) = request;
    if (files.length > limits.entries) {
      throw const DocumentFailure(
        DocumentFailureReason.exportTooLarge,
        '文档包文件数量超过限制，请分批分享',
      );
    }
    var total = 0;
    final archive = Archive();
    for (final entry in files.entries) {
      total += entry.value.length;
      if (entry.value.length > limits.fileBytes || total > limits.totalBytes) {
        throw const DocumentFailure(
          DocumentFailureReason.exportTooLarge,
          '文档包超过安全大小限制，请分批分享',
        );
      }
      final safe = safePath(entry.key);
      archive.addFile(
        shouldStoreUncompressed(safe)
            ? ArchiveFile.noCompress(safe, entry.value.length, entry.value)
            : ArchiveFile.bytes(safe, entry.value),
      );
    }
    return ZipEncoder().encodeBytes(
      archive,
      output: _ExportBuffer(limits.compressedBytes),
    );
  }
}

class _ExportBuffer extends OutputMemoryStream {
  _ExportBuffer(this.limit);
  final int limit;
  void _check(int count) {
    if (length + count > limit) {
      throw const DocumentFailure(
        DocumentFailureReason.exportTooLarge,
        '文档包压缩后超过大小限制，请分批分享',
      );
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }
}
