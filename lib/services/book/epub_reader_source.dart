import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';

class EpubReaderSource {
  EpubReaderSource(this._bytes);

  Uint8List? _bytes;
  Map<String, ArchiveFile>? _inlineFiles;
  Future<_EpubWorker>? _worker;
  bool _closed = false;

  Map<String, ArchiveFile> get _files => _inlineFiles ??= _openArchive(_bytes!);

  bool _useWorker(String? path) {
    if (kIsWeb) return false;
    // Avoid isolate startup for short local chapters and tiny illustrations.
    // Inspect the inflated length too, since XHTML can compress very well.
    return _worker != null ||
        _bytes!.length >= 128 * 1024 ||
        (_files[path]?.size ?? 0) >= 32 * 1024;
  }

  Future<_EpubWorker> _openWorker() => _worker ??= _startWorker();

  Future<_EpubWorker> _startWorker() async {
    final _EpubWorker worker;
    try {
      worker = await _EpubWorker.start(_bytes!);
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
      return readEpubArchiveBytes(_files, normalized);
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

Map<String, ArchiveFile> _openArchive(Uint8List bytes) =>
    indexEpubArchiveFiles(ZipDecoder().decodeBytes(bytes));

BookChapterContent _readChapter(
  Map<String, ArchiveFile> files,
  (BookSpineItem, int) request,
) {
  final (item, index) = request;
  final bytes = readEpubArchiveBytes(files, item.href);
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

void _serveEpub((SendPort, TransferableTypedData) startup) {
  final (reply, data) = startup;
  final files = _openArchive(data.materialize().asUint8List());
  final requests = ReceivePort();
  reply.send(requests.sendPort);
  requests.listen((message) {
    final (int id, Object request) = message as (int, Object);
    try {
      if (request is String) {
        final data = readEpubArchiveBytes(files, request);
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

  static Future<_EpubWorker> start(Uint8List bytes) async {
    final worker = _EpubWorker._();
    worker._replies.listen(worker._onReply);
    try {
      worker._isolate = await Isolate.spawn(
        _serveEpub,
        (worker._replies.sendPort, TransferableTypedData.fromList([bytes])),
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
    _isolate.kill(priority: Isolate.immediate);
    _replies.close();
    for (final response in _pending.values) {
      response.completeError(error ?? StateError('EPUB reader is closed'));
    }
    _pending.clear();
  }
}
