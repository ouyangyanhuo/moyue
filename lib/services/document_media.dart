import 'dart:typed_data';

import 'package:path/path.dart' as p;

const documentMediaTypes = {
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/ogg',
  'mp4': 'video/mp4',
  'webm': 'video/webm',
  'mov': 'video/quicktime',
  'm4v': 'video/x-m4v',
  'ogv': 'video/ogg',
};

enum DocumentMediaKind {
  audio,
  video;

  static DocumentMediaKind? fromUri(Uri? uri) {
    final type = documentMediaMimeType(uri);
    if (type == null) return null;
    return type.startsWith('audio/') ? audio : video;
  }
}

String? documentMediaMimeType(Uri? uri) {
  if (uri == null || uri.path.isEmpty || uri.isScheme('data')) return null;
  try {
    final name = Uri.decodeComponent(p.posix.basename(uri.path));
    final ext = p.posix.extension(name).toLowerCase();
    return ext.isEmpty ? null : documentMediaTypes[ext.substring(1)];
  } on FormatException {
    return null;
  }
}

/// Local files stream directly on device. Memory storage (web) has no file path.
class DocumentMediaSource {
  const DocumentMediaSource.file(String file) : path = file, bytes = null;
  const DocumentMediaSource.memory(Uint8List data) : bytes = data, path = null;
  final String? path;
  final Uint8List? bytes;
}

typedef DocumentMediaLoader = Future<DocumentMediaSource?> Function(
  String link,
);
