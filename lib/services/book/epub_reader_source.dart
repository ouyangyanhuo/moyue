import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';

class EpubReaderSource {
  EpubReaderSource(Uint8List bytes) : _bytes = bytes, _path = null;
  EpubReaderSource.file(String path) : _path = path;

  final String? _path;

  Uint8List? _bytes;
  Map<String, ZipFileHeader>? _inlineFiles;
  Future<_EpubWorker>? _worker;
  bool _closed = false;

  Map<String, ZipFileHeader> get _files =>
      _inlineFiles ??= _openArchive(InputMemoryStream(_bytes!));

  bool _useWorker(String? path) {
    if (kIsWeb) return false;
    // Avoid isolate startup for short local chapters and tiny illustrations.
    // Inspect the inflated length too, since XHTML can compress very well.
    return _path != null ||
        _worker != null ||
        _bytes!.length >= 128 * 1024 ||
        (_files[path]?.uncompressedSize ?? 0) >= 32 * 1024;
  }

  Future<_EpubWorker> _openWorker() => _worker ??= _startWorker();

  Future<_EpubWorker> _startWorker() async {
    final _EpubWorker worker;
    try {
      worker = await _EpubWorker.start(
        _path ?? TransferableTypedData.fromList([_bytes!]),
      );
    } on Object {
      _worker = null;
      rethrow;
    }
    _bytes = null;
    _inlineFiles = null;
    if (_closed) {
      worker.close();
      throw StateError('EPUB reader is closed');
    }
    return worker;
  }

  Future<BookChapterContent> chapter(BookSpineItem item, int index) async {
    if (_closed) throw StateError('EPUB reader is closed');
    final request = (item, index);
    if (!_useWorker(item.href)) return _readChapter(_files, request);
    return (await (await _openWorker()).read(request))! as BookChapterContent;
  }

  Future<Uint8List?> resource(String path) async {
    if (_closed) return null;
    final normalized = normalizeEpubPath(path);
    if (normalized == null) return null;
    if (!_useWorker(normalized)) {
      return _readEntry(_files, normalized);
    }
    final data = await (await _openWorker()).read(normalized);
    return (data as TransferableTypedData?)?.materialize().asUint8List();
  }

  void close() {
    _closed = true;
    _bytes = null;
    _inlineFiles = null;
    final worker = _worker;
    if (worker != null) {
      unawaited(
        worker.then<void>((worker) => worker.close(), onError: (Object _) {}),
      );
    }
  }
}

// ZipDecoder.decodeStream accesses each entry's local header eagerly. Keep
// the central-directory handles lazy so opening a book doesn't seek to every image.
Map<String, ZipFileHeader> _openArchive(InputStream input) {
  final entries = <String, ZipFileHeader>{};
  var count = 0;
  for (final header in ZipDirectory().headers(input)) {
    if (++count > 8000) throw const FormatException('Too many EPUB entries');
    if (header.filename.endsWith('/')) continue;
    final path = normalizeEpubPath(header.filename);
    if (path != null) entries[path] = header;
  }
  return entries;
}

Uint8List? _readEntry(Map<String, ZipFileHeader> entries, String? path) {
  if (path == null || path.isEmpty) return null;
  var header = entries[path];
  if (header == null) {
    final lower = path.toLowerCase();
    for (final entry in entries.entries) {
      if (entry.key.toLowerCase() == lower) {
        header = entry.value;
        break;
      }
    }
  }
  final file = header?.file;
  if (file == null) return null;
  final output = OutputMemoryStream();
  file.decompress(output);
  return output.getBytes();
}

BookChapterContent _readChapter(
  Map<String, ZipFileHeader> files,
  (BookSpineItem, int) request,
) {
  final (item, index) = request;
  final bytes = _readEntry(files, item.href);
  if (bytes == null) {
    throw FormatException('Missing EPUB chapter: ${item.href}');
  }
  return sanitizeEpubChapter(
    chapterIndex: index,
    title: item.title,
    rawXhtml: utf8.decode(bytes, allowMalformed: true),
    chapterHref: item.href ?? '',
  );
}

void _serveEpub((SendPort, Object) startup) {
  final (reply, data) = startup;
  final input = data is String
      ? InputFileStream(data, bufferSize: 16384)
      : null;
  final Map<String, ZipFileHeader> files;
  try {
    files = _openArchive(
      input ??
          InputMemoryStream(
            (data as TransferableTypedData).materialize().asUint8List(),
          ),
    );
  } on Object {
    input?.closeSync();
    rethrow;
  }
  final requests = ReceivePort();
  reply.send(requests.sendPort);
  requests.listen((message) {
    if (message == null) {
      requests.close();
      input?.closeSync();
      return;
    }
    final (int id, Object request) = message as (int, Object);
    try {
      if (request is String) {
        final data = _readEntry(files, request);
        reply.send((
          id,
          data == null ? null : TransferableTypedData.fromList([data]),
          null,
        ));
      } else {
        reply.send((
          id,
          _readChapter(files, request as (BookSpineItem, int)),
          null,
        ));
      }
    } on Object catch (error, stack) {
      reply.send((id, null, RemoteError(error.toString(), stack.toString())));
    }
  });
}

class _EpubWorker {
  _EpubWorker._();

  final _replies = ReceivePort();
  final _ready = Completer<SendPort>();
  final _pending = <int, Completer<Object?>>{};
  late final Isolate _isolate;
  SendPort? _commands;
  int _requestId = 0;
  bool _closed = false;

  static Future<_EpubWorker> start(Object source) async {
    final worker = _EpubWorker._();
    worker._replies.listen(worker._onReply);
    try {
      worker._isolate = await Isolate.spawn(
        _serveEpub,
        (worker._replies.sendPort, source),
        onError: worker._replies.sendPort,
        onExit: worker._replies.sendPort,
        debugName: 'Read EPUB chapters',
      );
    } on Object {
      worker._replies.close();
      rethrow;
    }
    try {
      worker._commands = await worker._ready.future;
      return worker;
    } on Object {
      worker.close();
      rethrow;
    }
  }

  void _onReply(dynamic message) {
    if (message is SendPort) {
      _ready.complete(message);
    } else if (message case (
      final int id,
      final Object? value,
      final Object? error,
    )) {
      final request = _pending.remove(id);
      if (error == null) {
        request?.complete(value);
      } else {
        request?.completeError(error);
      }
    } else {
      final error = message is List && message.length == 2
          ? RemoteError(message[0].toString(), message[1].toString())
          : StateError('EPUB worker stopped');
      if (!_ready.isCompleted) {
        _ready.completeError(error);
      } else {
        close(error);
      }
    }
  }

  Future<Object?> read(Object request) {
    if (_closed) return Future.error(StateError('EPUB worker is closed'));
    final id = _requestId++;
    final response = _pending[id] = Completer<Object?>();
    _commands!.send((id, request));
    return response.future;
  }

  void close([Object? error]) {
    if (_closed) return;
    _closed = true;
    if (_commands != null) {
      _commands!.send(null);
    } else {
      _isolate.kill(priority: Isolate.immediate);
    }
    _replies.close();
    for (final response in _pending.values) {
      response.completeError(error ?? StateError('EPUB reader is closed'));
    }
    _pending.clear();
  }
}
