import 'dart:io';
import 'dart:typed_data';

import 'package:moyue_application/core/files/document_import_policy.dart';

Future<Uint8List> readIncomingFile(String path, String extension) async {
  final file = File(path);
  DocumentImportPolicy.checkSize(extension, await file.length());
  return file.readAsBytes();
}

Future<void> deleteIncomingFile(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Cache files are best-effort cleanup and never the source document.
  }
}
