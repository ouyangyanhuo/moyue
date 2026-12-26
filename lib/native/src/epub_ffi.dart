import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:html/dom.dart' as dom;

import '../../services/database/index_models.dart';
import '../html_sections.dart';
import '../moyue_core.dart';
import 'core_ffi.dart';
import 'html_ffi.dart' show freeHtml, takeHtmlResult;

final nativeEpubAvailable =
    MoyueCore.isAvailable && coreLibrary!.providesSymbol('moyue_epub_read');

final _read = coreLibrary!
    .lookupFunction<
      Int32 Function(
        Pointer<Void>,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Pointer<Uint8>,
      ),
      int Function(Pointer<Void>, int, int, int, int, int, Pointer<Uint8>)
    >('moyue_epub_read');

void _checkEntry(EpubEntry entry) {
  if (entry.size > 80 * 1024 * 1024 ||
      entry.size < 0 ||
      entry.offset < 0 ||
      entry.offset > 0x7fffffff ||
      entry.compressed < 0 ||
      entry.compressed > 0x7fffffff) {
    throw const FormatException('EPUB 条目超出读取范围');
  }
}

/// 在阅读 isolate 中按条目分配内存，不保留指向原生缓冲区的视图。
Uint8List readNativeEpub(String path, EpubEntry entry) {
  _checkEntry(entry);
  return using((arena) {
    final name = nativeFilePath(path, arena);
    final output = arena<Uint8>(entry.size + 1);
    final status = _read(
      name,
      entry.offset,
      entry.method,
      entry.compressed,
      entry.size,
      entry.crc,
      output,
    );
    if (status != 0) throw FormatException('EPUB 条目读取失败 ($status)');
    return Uint8List.fromList(output.asTypedList(entry.size));
  });
}

final nativeEpubChapterAvailable =
    nativeEpubAvailable &&
    coreLibrary!.providesSymbol('moyue_epub_read_chapter');
final _readChapter = coreLibrary!
    .lookupFunction<
      Int32 Function(
        Pointer<Void>,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Pointer<Utf8>,
        Pointer<Pointer<Uint8>>,
        Pointer<Size>,
      ),
      int Function(
        Pointer<Void>,
        int,
        int,
        int,
        int,
        int,
        Pointer<Utf8>,
        Pointer<Pointer<Uint8>>,
        Pointer<Size>,
      )
    >('moyue_epub_read_chapter');

/// 直接取回章节索引或节点流，省去 XHTML 在两个语言之间的往返。
({dom.Document? document, HtmlSections? sections}) readNativeEpubChapter(
  String path,
  EpubEntry entry,
  String baseDir,
) {
  _checkEntry(entry);
  return using((arena) {
    final output = arena<Pointer<Uint8>>();
    final size = arena<Size>();
    final status = _readChapter(
      nativeFilePath(path, arena),
      entry.offset,
      entry.method,
      entry.compressed,
      entry.size,
      entry.crc,
      baseDir.toNativeUtf8(allocator: arena),
      output,
      size,
    );
    if (status != 0) throw FormatException('EPUB 章节读取失败 ($status)');
    return takeHtmlResult(output.value, size.value);
  });
}

final nativeEpubScanAvailable =
    nativeEpubAvailable && coreLibrary!.providesSymbol('moyue_epub_scan');

/// 字段顺序与原生 MoyueEpubScan 一致。每个条目的结果写回原位置。
final class _ScanEntry extends Struct {
  external Pointer<Uint8> data;
  external Pointer<Uint8> title;
  @Uint32()
  external int method;
  @Uint32()
  external int compressed;
  @Uint32()
  external int size;
  @Uint32()
  external int crc;
  @Uint32()
  external int needTitle;
  @Uint32()
  external int titleSize;
  @Uint32()
  external int chars;
}

final _scan = coreLibrary!
    .lookupFunction<
      Int32 Function(Pointer<_ScanEntry>, Uint32, Uint32),
      int Function(Pointer<_ScanEntry>, int, int)
    >('moyue_epub_scan');

/// 中央目录记录的是本地头位置，跨过文件名与扩展字段才是原始压缩流。
Uint8List _compressedData(Uint8List bytes, EpubEntry entry) {
  _checkEntry(entry);
  if (entry.offset + 30 > bytes.length) {
    throw const FormatException('EPUB 章节文件头不完整');
  }
  final header = ByteData.sublistView(bytes, entry.offset, entry.offset + 30);
  if (header.getUint32(0, Endian.little) != 0x04034b50 ||
      header.getUint16(6, Endian.little).isOdd ||
      header.getUint16(8, Endian.little) != entry.method) {
    throw const FormatException('EPUB 章节文件头无效');
  }
  final start =
      entry.offset +
      30 +
      header.getUint16(26, Endian.little) +
      header.getUint16(28, Endian.little);
  if (start + entry.compressed > bytes.length) {
    throw const FormatException('EPUB 章节压缩数据不完整');
  }
  return Uint8List.sublistView(bytes, start, start + entry.compressed);
}

/// 每批只复制压缩流。原文保留在工作线程，提取的标题用原生库的释放函数回收。
List<({int chars, String? heading})> scanNativeEpub(
  Uint8List bytes,
  List<({EpubEntry entry, bool needTitle})> batch, {
  int threads = 0,
}) => using((arena) {
  final entries = arena<_ScanEntry>(batch.length);
  for (var i = 0; i < batch.length; i++) {
    final item = batch[i];
    final source = item.entry;
    final data = _compressedData(bytes, source);
    final dest = entries[i];
    dest.data = arena<Uint8>(data.length + 1);
    dest.data.asTypedList(data.length).setAll(0, data);
    dest.method = source.method;
    dest.compressed = source.compressed;
    dest.size = source.size;
    dest.crc = source.crc;
    dest.needTitle = item.needTitle ? 1 : 0;
  }
  final status = _scan(entries, batch.length, threads);
  try {
    if (status != 0) throw FormatException('EPUB 章节扫描失败 ($status)');
    return List.generate(batch.length, (i) {
      final item = entries[i];
      String? heading;
      if (item.titleSize > 0) {
        heading = utf8.decode(
          item.title.asTypedList(item.titleSize),
          allowMalformed: true,
        );
      }
      return (chars: item.chars, heading: heading);
    });
  } finally {
    // 即使其中一章校验失败，其他线程也可能已经写入标题。
    for (var i = 0; i < batch.length; i++) {
      final title = entries[i].title;
      if (title != nullptr) freeHtml(title);
    }
  }
});
