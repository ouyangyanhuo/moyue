import 'dart:typed_data';

import 'package_archive_codec.dart';
import 'package_import_task.dart';
import 'package_payload.dart';
import '../core/files/document_failure.dart';

Future<void> copyPackageFile(String source, String destination) =>
    throw UnsupportedError('No local filesystem');

Future<PackagePayload> openPackageStream(
  Stream<List<int>> stream, {
  String? path,
  bool isMoyue = false,
  PackageImportTask? task,
}) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in task?.chunks(stream) ?? stream) {
    if (bytes.length + chunk.length >
        const PackageArchiveLimits().compressedBytes) {
      throw const DocumentFailure(
        DocumentFailureReason.packageTooLarge,
        '压缩包超过大小限制',
      );
    }
    bytes.add(chunk);
  }
  final archive = await PackageArchiveCodec.decode(
    bytes.takeBytes(),
    task: task,
    isMoyue: isMoyue,
  );
  return PackagePayload.memory(archive.files, archive.hashes);
}

Future<String> exportPackageFiles(
  Map<String, String> paths,
  Map<String, Uint8List> bytes,
  String name,
) => throw UnsupportedError('No local filesystem');
Uint8List readExport(String path) =>
    throw UnsupportedError('No local filesystem');
Future<({int size, Uint8List prefix, String hash})> inspectExport(
  String path,
  String hash,
) => throw UnsupportedError('No local filesystem');
