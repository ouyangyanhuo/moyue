import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/files/document_failure.dart';
import '../native/archive.dart';
import '../native/archive_writer.dart';
import '../native/hash.dart';
import 'package_archive_codec.dart';
import 'package_import_task.dart';
import 'package_import_worker.dart';
import 'package_payload.dart';
import 'storage/package_file_store_base.dart';

const _limits = PackageArchiveLimits();

class _ExportFile extends OutputFileStream {
  final int limit;
  _ExportFile(String path, this.limit)
    : super.withFileHandle(
        FileHandle(path, mode: FileAccess.write),
        bufferSize: 64 * 1024,
      );

  void _check(int extra) {
    if (length + extra <= limit) return;
    throw const DocumentFailure(
      DocumentFailureReason.exportTooLarge,
      '文档包超过安全大小限制',
    );
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeRange(Uint8List bytes, int start, int end) {
    _check(end - start);
    super.writeRange(bytes, start, end);
  }

  @override
  void writeZeros(int count) {
    _check(count);
    super.writeZeros(count);
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }
}

typedef _Index = ({
  Map<String, String> paths,
  Map<String, int> sizes,
  Map<String, String> hashes,
});

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

// 在文件缓冲区刷出时校验实际写入的区间，不再重新打开临时文件。
class _HashFile extends FileHandle {
  _HashFile(super.path) : super(mode: FileAccess.write);
  final digest = _DigestSink();
  late final hash = sha256.startChunkedConversion(digest);
  int crc = 0;

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    super.writeFromSync(buffer, start, end);
    final data = buffer is Uint8List
        ? Uint8List.sublistView(buffer, start, end)
        : buffer.sublist(start, end);
    crc = getCrc32(data, crc);
    hash.add(data);
  }
}

EntryDigest extractDartEntry(ZipFileHeader header, String path) {
  final file = _HashFile(path);
  final output = OutputFileStream.withFileHandle(file, bufferSize: 64 * 1024);
  try {
    PackageArchiveCodec.extract(header, output);
  } finally {
    output.closeSync();
  }
  file.hash.close();
  return (
    size: output.length,
    crc: file.crc,
    hash: file.digest.value.toString(),
  );
}

Future<_Index> _extract(
  (String, String, bool) request,
  ArchiveProgress? progress,
) async {
  final (archive, root, isMoyue) = request;
  final paths = <String, String>{};
  final sizes = <String, int>{};
  final hashes = <String, String>{};
  final input = InputFileStream(archive);
  try {
    final entries = PackageArchiveCodec.inspect(
      input,
      _limits,
      isMoyue: isMoyue,
    );
    for (final (name, header) in entries) {
      if (progress != null) {
        await progress.entry(paths.length + 1, entries.length);
      }
      // Only generated names are used on disk, never paths from the archive.
      final path = p.join(root, 'entry-${paths.length}');
      final digest =
          await extractNativeEntry(header, path, onChunk: progress?.chunk) ??
          extractDartEntry(header, path);
      if (digest.size != header.uncompressedSize ||
          digest.crc != header.crc32) {
        throw FormatException('压缩包文件校验失败：$name');
      }
      paths[name] = path;
      sizes[name] = digest.size;
      hashes[name] = digest.hash;
    }
    return (paths: paths, sizes: sizes, hashes: hashes);
  } finally {
    input.closeSync();
  }
}

Future<void> copyPackageFile(String source, String destination) async {
  await File(destination).parent.create(recursive: true);
  await File(source).copy(destination);
}

Future<PackagePayload> openPackageStream(
  Stream<List<int>> stream, {
  String? path,
  bool isMoyue = false,
  PackageImportTask? task,
}) async {
  final root = await Directory.systemTemp.createTemp('moyue-import-');
  Future<void> clean() async {
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      /* temporary cache */
    }
  }

  try {
    task?.check();
    if (path == null) {
      path = p.join(root.path, 'incoming.zip');
      var length = 0;
      final sink = await File(path).open(mode: FileMode.write);
      try {
        await for (final chunk in task?.chunks(stream) ?? stream) {
          length += chunk.length;
          if (length > _limits.compressedBytes) {
            throw const DocumentFailure(
              DocumentFailureReason.packageTooLarge,
              '压缩包超过大小限制',
            );
          }
          await sink.writeFrom(chunk);
        }
      } finally {
        await sink.close();
      }
    }
    final index = await runArchiveWorker(task, (
      path,
      root.path,
      isMoyue,
    ), _extract);
    final images = <String, String>{};
    return PackagePayload.staged(
      index.sizes,
      index.hashes,
      (name, limit) async {
        final file = File(index.paths[name]!);
        if (limit == null) return file.readAsBytes();
        final input = await file.open();
        try {
          return await input.read(limit);
        } finally {
          await input.close();
        }
      },
      (target, bytes) async {
        final staged = p.join(root.path, 'image-${images.length}');
        await File(staged).writeAsBytes(bytes);
        images[target] = staged;
      },
      (store, copies) async {
        Future<void> copy(String target, String staged) async {
          if (store is LocalPackageFileStore) {
            final destination = await store.resolveLocalFile(target);
            await copyPackageFile(staged, destination);
          } else {
            await store.writeFiles({target: await File(staged).readAsBytes()});
          }
        }

        for (final entry in copies.entries) {
          await copy(entry.key, index.paths[entry.value]!);
        }
        for (final entry in images.entries) {
          await copy(entry.key, entry.value);
        }
      },
      clean,
    );
  } on ImportCancelled {
    await clean();
    rethrow;
  } on DocumentFailure {
    await clean();
    rethrow;
  } on Object catch (error, stack) {
    await clean();
    Error.throwWithStackTrace(
      DocumentFailure(DocumentFailureReason.invalidArchive, '$error'),
      stack,
    );
  }
}

Uint8List readExport(String path) => File(path).readAsBytesSync();

Future<({int size, Uint8List prefix, String hash})> inspectExport(
  String path,
  String hash,
) async {
  final file = File(path);
  final input = await file.open();
  try {
    final size = await input.length();
    if (size > _limits.fileBytes) {
      throw const DocumentFailure(
        DocumentFailureReason.exportTooLarge,
        '附件超过大小限制',
      );
    }
    return (
      size: size,
      prefix: await input.read(256),
      hash: hash.isEmpty ? await MoyueHash.file(path) : hash,
    );
  } finally {
    await input.close();
  }
}

Future<String> exportPackageFiles(
  Map<String, String> paths,
  Map<String, Uint8List> bytes,
  String name,
) => compute(_export, (paths, bytes, name), debugLabel: 'Stream Moyue export');

String _export((Map<String, String>, Map<String, Uint8List>, String) request) {
  final (paths, bytes, name) = request;
  final cache = Directory(p.join(Directory.systemTemp.path, 'moyue-exports'))
    ..createSync(recursive: true);
  // Share targets may open the file well after the chooser closes.
  final cutoff = DateTime.now().subtract(const Duration(days: 1));
  for (final old in cache.listSync(followLinks: false).whereType<Directory>()) {
    try {
      if (p.basename(old.path).startsWith('share-') &&
          old.statSync().modified.isBefore(cutoff)) {
        old.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // Another export or the OS may already have removed this cache entry.
    }
  }
  final folder = cache.createTempSync('share-');
  final target = p.join(folder.path, p.basename(name));
  try {
    writePackageArchive(target, paths, bytes);
    return target;
  } on Object {
    folder.deleteSync(recursive: true);
    rethrow;
  }
}

// null 供基准工具强制使用 Dart，0 采用原生自动调度。
void writePackageArchive(
  String target,
  Map<String, String> paths,
  Map<String, Uint8List> bytes, {
  int? threads = 0,
  PackageArchiveLimits limits = _limits,
}) {
  var total = 0;
  final entries = <ExportEntry>[];
  final names = <String>{};
  for (final key in [...paths.keys, ...bytes.keys]) {
    final name = PackageArchiveCodec.safePath(key);
    if (!names.add(name.toLowerCase())) {
      throw FormatException('压缩包包含重复路径：$name');
    }
    final path = paths[key];
    final size = path == null ? bytes[key]!.length : File(path).lengthSync();
    total += size;
    if (entries.length >= limits.entries ||
        size > limits.fileBytes ||
        total > limits.totalBytes) {
      throw const DocumentFailure(
        DocumentFailureReason.exportTooLarge,
        '文档包超过安全大小限制',
      );
    }
    entries.add((
      name: name,
      path: path,
      bytes: bytes[key],
      size: size,
      store: PackageArchiveCodec.shouldStoreUncompressed(name),
    ));
  }
  if (threads != null && nativeWriterAvailable) {
    writeNativeArchive(target, entries, limits.compressedBytes, threads);
    return;
  }

  final output = _ExportFile(target, limits.compressedBytes);
  try {
    final encoder = ZipEncoder()..startEncode(output);
    for (final item in entries) {
      final stream = item.path != null
          ? InputFileStream(item.path!)
          : InputMemoryStream(item.bytes!);
      try {
        if (stream.length != item.size) {
          throw const FileSystemException('导出期间文件大小发生变化');
        }
        final entry = ArchiveFile.stream(item.name, stream);
        if (item.store) entry.compression = CompressionType.none;
        encoder.add(entry, autoClose: false);
      } finally {
        stream.closeSync();
      }
    }
    encoder.endEncode();
  } finally {
    output.closeSync();
  }
}
