import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/native/epub.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/reader_cache_service.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';

class EpubReaderSource {
  EpubReaderSource(Uint8List bytes)
    : _bytes = bytes,
      _path = null,
      _book = null,
      _cache = null;
  EpubReaderSource.file(String path, {this._book, this._cache}) : _path = path;

  final String? _path;
  final BookIndexData? _book;
  final ReaderCacheService? _cache;
  Future<void>? _repair;

  Uint8List? _bytes;
  Map<String, ZipFileHeader>? _inlineFiles;
  Future<_EpubWorker>? _worker;
  bool _closed = false;

  Map<String, ZipFileHeader> get _files =>
      _inlineFiles ??= openEpubArchive(InputMemoryStream(_bytes!));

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
      await worker.close();
      throw StateError('EPUB reader is closed');
    }
    return worker;
  }

  // 旧书仅在第一次真正读取条目时补索引。并发请求共用同一次目录扫描。
  Future<void> _indexOldBook(_EpubWorker worker) async {
    final entries = await worker.read(#directory) as Map<String, EpubEntry>;
    await _cache!.saveEpubEntries(_book!.documentId, entries);
  }

  Future<Object?> _read(String? path, Object request) async {
    final opening = _openWorker();
    opening.ignore();
    EpubEntry? entry;
    if (_cache != null &&
        _book != null &&
        path != null &&
        nativeEpubAvailable) {
      if (!_book.indexedEpub) {
        final worker = await opening;
        await (_repair ??= _indexOldBook(worker));
      }
      entry = await _cache.epubEntry(_book.documentId, path);
    }
    return (await opening).read((request, entry));
  }

  Future<BookChapterContent> chapter(BookSpineItem item, int index) async {
    if (_closed) throw StateError('EPUB reader is closed');
    final request = (item, index);
    if (!_useWorker(item.href)) {
      return _readChapter(readEpubArchiveBytes(_files, item.href), request);
    }
    Future<BookChapterContent> prepare() async =>
        (await _read(item.href, request))! as BookChapterContent;
    if (_cache == null || _book?.contentHash == null) return prepare();
    return _cache.load(
      id: _book!.documentId,
      signature: 'epub:4:${_book.contentHash}:$index:${item.href}',
      prepare: prepare,
      encode: (chapter) {
        final sections = chapter.epubSections;
        if (sections is HtmlSections) return sections.bytes;
        return chapter.toCache();
      },
      decodeBytes: (bytes) => epubChapterFromSections(
        HtmlSections(bytes),
        chapterIndex: index,
        title: item.title,
        baseDir: epubChapterDirectory(item.href ?? ''),
      ),
      characters: (chapter) =>
          chapter.htmlLength +
          chapter.footnotes.values.fold<int>(
            0,
            (n, note) => n + note.text.length,
          ),
      decode: BookChapterContent.fromCache,
    );
  }

  Future<Uint8List?> resource(String path) async {
    if (_closed) return null;
    final normalized = normalizeEpubPath(path);
    if (normalized == null) return null;
    if (!_useWorker(normalized)) {
      return readEpubArchiveBytes(_files, normalized);
    }
    final data = await _read(normalized, normalized);
    return (data as TransferableTypedData?)?.materialize().asUint8List();
  }

  Future<void> close() {
    _closed = true;
    _bytes = null;
    _inlineFiles = null;
    final worker = _worker;
    return worker?.then<void>(
          (worker) => worker.close(),
          onError: (Object _) {},
        ) ??
        Future<void>.value();
  }
}

BookChapterContent _readChapter(
  Uint8List? bytes,
  (BookSpineItem, int) request,
) {
  final (item, index) = request;
  if (bytes == null) {
    throw FormatException('Missing EPUB chapter: ${item.href}');
  }
  return prepareEpubChapter(
    chapterIndex: index,
    title: item.title,
    bytes: bytes,
    chapterHref: item.href ?? '',
  );
}

void _serveEpub((SendPort, Object) startup) {
  final (reply, data) = startup;
  // 已有定位信息的本地 EPUB 不必打开 Dart 文件流或重新遍历中央目录。
  InputFileStream? input;
  late final files = openEpubArchive(
    data is String
        ? (input = InputFileStream(data, bufferSize: 16384))
        : InputMemoryStream(
            (data as TransferableTypedData).materialize().asUint8List(),
          ),
  );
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
      if (request == #directory) {
        reply.send((id, epubDirectory(files), null));
        return;
      }
      final (target, entry) = request as (Object, EpubEntry?);
      final indexed =
          data is String &&
          entry != null &&
          (entry.method == 0 || entry.method == 8);
      if (target is String) {
        final bytes = indexed
            ? readNativeEpub(data, entry)
            : readEpubArchiveBytes(files, target);
        reply.send((
          id,
          bytes == null ? null : TransferableTypedData.fromList([bytes]),
          null,
        ));
      } else {
        final (item, index) = target as (BookSpineItem, int);
        if (indexed && nativeEpubChapterAvailable) {
          final baseDir = epubChapterDirectory(item.href ?? '');
          final chapter = buildEpubChapter(
            readNativeEpubChapter(data, entry, baseDir),
            chapterIndex: index,
            title: item.title,
            baseDir: baseDir,
          );
          reply.send((id, chapter, null));
          return;
        }
        final bytes = indexed
            ? readNativeEpub(data, entry)
            : readEpubArchiveBytes(files, item.href);
        reply.send((id, _readChapter(bytes, (item, index)), null));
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
  final _exited = Completer<void>();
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
    // Only onExit guarantees the worker released the archive file handle.
    if (message == null) {
      _replies.close();
      _exited.complete();
      if (_closed) return;
    }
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
        unawaited(close(error));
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

  Future<void> close([Object? error]) {
    if (_closed) return _exited.future;
    _closed = true;
    if (_commands != null) {
      _commands!.send(null);
    } else {
      _isolate.kill(priority: Isolate.immediate);
    }
    for (final response in _pending.values) {
      response.completeError(error ?? StateError('EPUB reader is closed'));
    }
    _pending.clear();
    return _exited.future;
  }
}
