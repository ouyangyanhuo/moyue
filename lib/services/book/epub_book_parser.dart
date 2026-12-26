import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/native/epub.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_import_worker.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class ParsedEpubBook {
  const ParsedEpubBook({
    required this.entries,
    required this.title,
    this.author,
    this.description,
    this.coverBytes,
    this.coverExtension,
    required this.totalChars,
    required this.spine,
    required this.toc,
  });

  final String title;
  final Map<String, EpubEntry> entries;
  final String? author;
  final String? description;
  final Uint8List? coverBytes;
  final String? coverExtension;
  final int totalChars;
  final List<BookSpineItem> spine;
  final List<BookTocEntry> toc;
}

/// Normalizes an archive-relative posix path and blocks zip-slip traversal.
String? normalizeEpubPath(String rawPath) {
  var decoded = rawPath.replaceAll('\\', '/').trim();
  if (decoded.isEmpty) return null;
  try {
    decoded = Uri.decodeFull(decoded);
  } on Object {
    // Keep raw path if percent-encoding is malformed.
  }
  while (decoded.startsWith('/')) {
    decoded = decoded.substring(1);
  }
  final normalized = p.posix.normalize(decoded);
  if (normalized.isEmpty ||
      normalized == '.' ||
      normalized.startsWith('../') ||
      normalized == '..') {
    return null;
  }
  return normalized;
}

/// Resolves [relativeHref] against [baseDir] inside an EPUB archive.
({String? path, String? fragment}) resolveEpubHref(
  String baseDir,
  String relativeHref,
) {
  final trimmed = relativeHref.trim();
  if (trimmed.isEmpty) return (path: null, fragment: null);
  final hashIdx = trimmed.indexOf('#');
  final rawPath = hashIdx >= 0 ? trimmed.substring(0, hashIdx) : trimmed;
  final fragment = hashIdx >= 0 && hashIdx + 1 < trimmed.length
      ? trimmed.substring(hashIdx + 1)
      : null;
  if (rawPath.isEmpty) return (path: null, fragment: fragment);
  final joined = baseDir.isEmpty ? rawPath : '$baseDir/$rawPath';
  return (path: normalizeEpubPath(joined), fragment: fragment);
}

/// 导入和阅读共用中央目录。只有真正读取某个文件时才访问其本地头。
Map<String, ZipFileHeader> openEpubArchive(InputStream input) {
  final entries = <String, ZipFileHeader>{};
  var count = 0;
  for (final header in ZipDirectory().headers(input)) {
    if (++count > 8000) {
      throw const DocumentFailure(
        DocumentFailureReason.packageTooLarge,
        'EPUB 文件包含过多条目，超出导入上限。',
      );
    }
    if (header.filename.endsWith('/') || header.filename.endsWith('\\')) continue;
    final path = normalizeEpubPath(header.filename);
    if (path != null) entries[path] = header;
  }
  return entries;
}

ZipFileHeader? _findHeader(Map<String, ZipFileHeader> entries, String? path) {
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
  return header;
}

Uint8List? readEpubArchiveBytes(Map<String, ZipFileHeader> entries, String? path) =>
    _readHeader(_findHeader(entries, path));

Uint8List? _readHeader(ZipFileHeader? header) {
  final file = header?.file;
  if (file == null) return null;
  final output = OutputMemoryStream();
  file.decompress(output);
  return output.getBytes();
}

String _decodeXmlBytes(Uint8List bytes) {
  // utf8.decode 自动跳过开头的 BOM。
  return utf8.decode(bytes, allowMalformed: true);
}

String _localName(XmlElement element) => element.name.local.toLowerCase();

Iterable<XmlElement> _descendantsByLocal(XmlNode root, String local) => root
    .descendants
    .whereType<XmlElement>()
    .where((e) => _localName(e) == local);

String? _attrByLocal(XmlElement element, String local) {
  for (final attr in element.attributes) {
    if (attr.name.local.toLowerCase() == local) return attr.value;
  }
  return null;
}

EpubEntry _entry(ZipFileHeader header) => (
  offset: header.localHeaderOffset,
  method: header.compressionMethod,
  compressed: header.compressedSize,
  size: header.uncompressedSize,
  crc: header.crc32,
);

Map<String, EpubEntry> epubDirectory(Map<String, ZipFileHeader> files) =>
    files.map((path, header) => MapEntry(path, _entry(header)));

Future<ParsedEpubBook> _parseEpub(
  (Uint8List, String) request,
  ArchiveProgress? progress,
) async {
  final (bytes, fallbackTitle) = request;
  final Map<String, ZipFileHeader> files;
  try {
    files = openEpubArchive(InputMemoryStream(bytes));
  } on DocumentFailure {
    rethrow;
  } on Object catch (error) {
    throw DocumentFailure(
      DocumentFailureReason.invalidArchive,
      '无法解析 EPUB 电子书包：$error',
    );
  }

  // 1. Locate OPF package document from META-INF/container.xml.
  String? opfPath;
  final containerBytes = readEpubArchiveBytes(files, 'META-INF/container.xml');
  if (containerBytes != null) {
    try {
      final doc = XmlDocument.parse(_decodeXmlBytes(containerBytes));
      for (final rootfile in _descendantsByLocal(doc, 'rootfile')) {
        final fullPath = _attrByLocal(rootfile, 'full-path');
        final norm = fullPath == null ? null : normalizeEpubPath(fullPath);
        if (norm != null) {
          opfPath = norm;
          break;
        }
      }
    } on Object {
      // Fallback below.
    }
  }
  opfPath ??= files.keys.cast<String?>().firstWhere(
    (key) => key != null && key.toLowerCase().endsWith('.opf'),
    orElse: () => null,
  );
  if (opfPath == null) {
    throw const DocumentFailure(
      DocumentFailureReason.invalidArchive,
      '该 EPUB 缺少 OPF 书目索引文件。',
    );
  }
  final opfBytes = readEpubArchiveBytes(files, opfPath);
  if (opfBytes == null) {
    throw const DocumentFailure(
      DocumentFailureReason.invalidArchive,
      '无法读取 EPUB 的 OPF 书目索引文件。',
    );
  }
  final opfDir = p.posix.dirname(opfPath) == '.' ? '' : p.posix.dirname(opfPath);
  final XmlDocument opfDoc;
  try {
    opfDoc = XmlDocument.parse(_decodeXmlBytes(opfBytes));
  } on Object catch (error) {
    throw DocumentFailure(
      DocumentFailureReason.invalidArchive,
      'EPUB OPF 索引格式无效：$error',
    );
  }

  // 2. Metadata
  String title = fallbackTitle;
  final authors = <String>[];
  String? description;
  String? metaCoverId;

  for (final metadata in _descendantsByLocal(opfDoc, 'metadata')) {
    for (final child in metadata.children.whereType<XmlElement>()) {
      final local = _localName(child);
      final text = child.innerText.trim();
      if (local == 'title' && text.isNotEmpty && title == fallbackTitle) {
        title = text;
      } else if (local == 'creator' && text.isNotEmpty) {
        if (!authors.contains(text)) authors.add(text);
      } else if (local == 'description' && text.isNotEmpty && description == null) {
        description = _stripHtml(text);
      } else if (local == 'meta') {
        final name = _attrByLocal(child, 'name')?.toLowerCase();
        if (name == 'cover') {
          final content = _attrByLocal(child, 'content')?.trim();
          if (content != null && content.isNotEmpty) metaCoverId = content;
        }
      }
    }
  }

  // 3. Manifest
  final manifest = <String, ({String href, String mediaType, String properties})>{};
  String? navHref;
  String? ncxHref;
  String? coverHref;
  String? coverMediaType;

  for (final item in _descendantsByLocal(opfDoc, 'item')) {
    final id = _attrByLocal(item, 'id')?.trim();
    final rawHref = _attrByLocal(item, 'href')?.trim();
    if (id == null || id.isEmpty || rawHref == null || rawHref.isEmpty) {
      continue;
    }
    final resolved = resolveEpubHref(opfDir, rawHref).path;
    if (resolved == null) continue;
    final mediaType = (_attrByLocal(item, 'media-type') ?? '').toLowerCase();
    final properties = (_attrByLocal(item, 'properties') ?? '').toLowerCase();
    manifest[id] = (href: resolved, mediaType: mediaType, properties: properties);

    final propTokens = properties.split(RegExp(r'\s+'));
    if (propTokens.contains('nav')) {
      navHref ??= resolved;
    }
    if (mediaType == 'application/x-dtbncx+xml' ||
        resolved.toLowerCase().endsWith('.ncx')) {
      ncxHref ??= resolved;
    }
    if (propTokens.contains('cover-image') ||
        (metaCoverId != null && id == metaCoverId)) {
      coverHref = resolved;
      coverMediaType = mediaType;
    }
  }
  if (coverHref == null) {
    for (final entry in manifest.entries) {
      final v = entry.value;
      if (v.mediaType.startsWith('image/') &&
          (entry.key.toLowerCase().contains('cover') ||
              v.href.toLowerCase().contains('cover'))) {
        coverHref = v.href;
        coverMediaType = v.mediaType;
        break;
      }
    }
  }

  // 4. Spine
  final spinePaths = <String>{};
  String? spineTocId;
  for (final spineEl in _descendantsByLocal(opfDoc, 'spine')) {
    spineTocId ??= _attrByLocal(spineEl, 'toc')?.trim();
    for (final itemref in _descendantsByLocal(spineEl, 'itemref')) {
      final linear = _attrByLocal(itemref, 'linear')?.toLowerCase();
      if (linear == 'no') continue;
      final idref = _attrByLocal(itemref, 'idref')?.trim();
      if (idref == null) continue;
      final item = manifest[idref];
      if (item == null) continue;
      spinePaths.add(item.href);
    }
  }
  if (spineTocId != null && manifest.containsKey(spineTocId)) {
    ncxHref = manifest[spineTocId]!.href;
  }
  if (spinePaths.isEmpty) {
    // Fallback to XHTML manifest entries in declared order.
    for (final item in manifest.values) {
      if (item.mediaType.contains('html') || item.mediaType.contains('xhtml')) {
        spinePaths.add(item.href);
      }
    }
  }
  final spineHrefs = spinePaths.toList();
  if (spineHrefs.isEmpty) {
    throw const DocumentFailure(
      DocumentFailureReason.invalidArchive,
      'EPUB 电子书中未找到可读章节。',
    );
  }

  final hrefToSpineIndex = <String, int>{};
  for (var i = 0; i < spineHrefs.length; i++) {
    hrefToSpineIndex[spineHrefs[i]] = i;
    hrefToSpineIndex[spineHrefs[i].toLowerCase()] = i;
  }

  // 5. Parse TOC (EPUB 3 nav.xhtml -> EPUB 2 toc.ncx -> fallback spine titles).
  var toc = <BookTocEntry>[];
  if (navHref != null) {
    final navBytes = readEpubArchiveBytes(files, navHref);
    if (navBytes != null) {
      final navDir = p.posix.dirname(navHref) == '.' ? '' : p.posix.dirname(navHref);
      toc = _parseEpub3Nav(
        _decodeXmlBytes(navBytes),
        navDir,
        hrefToSpineIndex,
      );
    }
  }
  if (toc.isEmpty && ncxHref != null) {
    final ncxBytes = readEpubArchiveBytes(files, ncxHref);
    if (ncxBytes != null) {
      final ncxDir = p.posix.dirname(ncxHref) == '.' ? '' : p.posix.dirname(ncxHref);
      toc = _parseEpub2Ncx(
        _decodeXmlBytes(ncxBytes),
        ncxDir,
        hrefToSpineIndex,
      );
    }
  }

  // Build chapter title hints from TOC first, then inspect each spine chapter
  // for char count and fallback title.
  final tocTitleByIndex = <int, String>{};
  for (final flat in BookTocEntry.flatten(toc)) {
    tocTitleByIndex.putIfAbsent(flat.chapterIndex, () => flat.title);
  }

  final spine = await _scanSpine(
    bytes, files, spineHrefs, tocTitleByIndex, progress,
  );
  final totalChars = spine.fold<int>(0, (sum, item) => sum + item.charCount);

  if (toc.isEmpty) {
    toc = [
      for (final item in spine)
        BookTocEntry(title: item.title, chapterIndex: item.index),
    ];
  }

  Uint8List? coverBytes;
  String? coverExt;
  if (coverHref != null) {
    final raw = readEpubArchiveBytes(files, coverHref);
    if (raw != null && raw.isNotEmpty && raw.length <= 15 * 1024 * 1024) {
      coverBytes = raw;
      coverExt = _extensionForImage(coverHref, coverMediaType);
    }
  }

  return ParsedEpubBook(
    entries: epubDirectory(files),
    title: title,
    author: authors.isEmpty ? null : authors.join(' / '),
    description: description,
    coverBytes: coverBytes,
    coverExtension: coverExt,
    totalChars: totalChars,
    spine: spine,
    toc: toc,
  );
}

/// 短章节合批，单个大章节独占一批。批次之间让出事件循环接收取消请求。
Future<List<BookSpineItem>> _scanSpine(
  Uint8List bytes,
  Map<String, ZipFileHeader> files,
  List<String> paths,
  Map<int, String> titles,
  ArchiveProgress? progress,
) async {
  final spine = <BookSpineItem>[];
  void append(int chars, String? heading) {
    final index = spine.length;
    var title = titles[index];
    if (title == null && heading != null) {
      final candidate = _stripHtml(heading);
      if (candidate.isNotEmpty && candidate.length <= 60) title = candidate;
    }
    spine.add(
      BookSpineItem(
        index: index,
        href: paths[index],
        title: title ?? '第 ${index + 1} 章',
        charCount: chars,
      ),
    );
  }

  final batch = <({EpubEntry entry, bool needTitle})>[];
  var batchBytes = 0;
  Future<void> flush() async {
    if (batch.isEmpty) return;
    try {
      for (final result in scanNativeEpub(bytes, batch)) {
        append(result.chars, result.heading);
      }
    } on FormatException catch (error) {
      throw DocumentFailure(DocumentFailureReason.invalidArchive, error.message);
    }
    batch.clear();
    batchBytes = 0;
    await progress?.entry(spine.length, paths.length);
  }

  for (var i = 0; i < paths.length; i++) {
    final header = _findHeader(files, paths[i]);
    if (header != null &&
        nativeEpubScanAvailable &&
        (header.compressionMethod == 0 || header.compressionMethod == 8)) {
      final entry = _entry(header);
      final cost = entry.compressed + entry.size;
      if (batch.length >= 256 || batchBytes + cost > 8 * 1024 * 1024) {
        await flush();
      }
      batch.add((entry: entry, needTitle: !titles.containsKey(i)));
      batchBytes += cost;
      continue;
    }

    // Web、旧版动态库和其他压缩方式仍按原有顺序读取。
    if (batch.isNotEmpty) await flush();
    final chapter = _readHeader(header);
    if (chapter == null) {
      append(0, null);
    } else {
      final result = _scanHtml(_decodeXmlBytes(chapter), !titles.containsKey(i));
      append(result.chars, result.heading);
    }
    await progress?.entry(spine.length, paths.length);
  }
  await flush();
  return spine;
}

List<BookTocEntry> _parseEpub3Nav(
  String navHtml,
  String navDir,
  Map<String, int> hrefToSpineIndex,
) {
  final doc = parseReaderHtml(navHtml);
  html_dom.Element? tocNav;
  for (final nav in doc.querySelectorAll('nav')) {
    final epubType = (nav.attributes['epub:type'] ?? nav.attributes['type'] ?? '')
        .toLowerCase();
    final role = (nav.attributes['role'] ?? '').toLowerCase();
    if (epubType.split(RegExp(r'\s+')).contains('toc') ||
        role == 'doc-toc') {
      tocNav = nav;
      break;
    }
  }
  tocNav ??= doc.querySelector('nav');
  if (tocNav == null) return const [];
  final rootList = tocNav.querySelector('ol, ul');
  if (rootList == null) return const [];
  return _parseHtmlTocList(rootList, navDir, hrefToSpineIndex, 0);
}

List<BookTocEntry> _parseHtmlTocList(
  html_dom.Element listEl,
  String navDir,
  Map<String, int> hrefToSpineIndex,
  int level,
) {
  final entries = <BookTocEntry>[];
  for (final li in listEl.children.where((c) => c.localName == 'li')) {
    final anchorEl = li.children
        .cast<html_dom.Element?>()
        .firstWhere((c) => c?.localName == 'a' || c?.localName == 'span', orElse: () => null);
    final label = anchorEl?.text.trim() ?? '';
    final href = anchorEl?.attributes['href'];
    var chapterIndex = 0;
    String? fragment;
    var resolvedOk = false;
    if (href != null && href.isNotEmpty) {
      final resolved = resolveEpubHref(navDir, href);
      fragment = resolved.fragment;
      final path = resolved.path;
      if (path != null) {
        final idx = hrefToSpineIndex[path] ?? hrefToSpineIndex[path.toLowerCase()];
        if (idx != null) {
          chapterIndex = idx;
          resolvedOk = true;
        }
      }
    }
    final nestedList = li.children
        .cast<html_dom.Element?>()
        .firstWhere(
          (c) => c?.localName == 'ol' || c?.localName == 'ul',
          orElse: () => null,
        );
    final children = nestedList == null
        ? const <BookTocEntry>[]
        : _parseHtmlTocList(nestedList, navDir, hrefToSpineIndex, level + 1);
    if (label.isNotEmpty && (resolvedOk || children.isNotEmpty)) {
      if (!resolvedOk && children.isNotEmpty) {
        chapterIndex = children.first.chapterIndex;
      }
      entries.add(
        BookTocEntry(
          title: label,
          chapterIndex: chapterIndex,
          anchor: fragment,
          level: level.clamp(0, 3),
          children: children,
        ),
      );
    } else if (children.isNotEmpty) {
      entries.addAll(children);
    }
  }
  return entries;
}

List<BookTocEntry> _parseEpub2Ncx(
  String ncxXml,
  String ncxDir,
  Map<String, int> hrefToSpineIndex,
) {
  try {
    final doc = XmlDocument.parse(ncxXml);
    final navMap = _descendantsByLocal(doc, 'navmap').firstOrNull;
    if (navMap == null) return const [];
    return _parseNcxNavPoints(navMap, ncxDir, hrefToSpineIndex, 0);
  } on Object {
    return const [];
  }
}

List<BookTocEntry> _parseNcxNavPoints(
  XmlElement parent,
  String ncxDir,
  Map<String, int> hrefToSpineIndex,
  int level,
) {
  final entries = <BookTocEntry>[];
  for (final point in parent.children.whereType<XmlElement>()) {
    if (_localName(point) != 'navpoint') continue;
    final labelText = point.children
        .whereType<XmlElement>()
        .where((e) => _localName(e) == 'navlabel')
        .map((e) => e.innerText.trim())
        .firstWhere((t) => t.isNotEmpty, orElse: () => '');
    final contentEl = point.children
        .whereType<XmlElement>()
        .where((e) => _localName(e) == 'content')
        .firstOrNull;
    final src = contentEl == null ? null : _attrByLocal(contentEl, 'src');
    var chapterIndex = 0;
    String? fragment;
    var resolvedOk = false;
    if (src != null && src.isNotEmpty) {
      final resolved = resolveEpubHref(ncxDir, src);
      fragment = resolved.fragment;
      final path = resolved.path;
      if (path != null) {
        final idx = hrefToSpineIndex[path] ?? hrefToSpineIndex[path.toLowerCase()];
        if (idx != null) {
          chapterIndex = idx;
          resolvedOk = true;
        }
      }
    }
    final children = _parseNcxNavPoints(point, ncxDir, hrefToSpineIndex, level + 1);
    if (labelText.isNotEmpty && (resolvedOk || children.isNotEmpty)) {
      if (!resolvedOk && children.isNotEmpty) {
        chapterIndex = children.first.chapterIndex;
      }
      entries.add(
        BookTocEntry(
          title: labelText,
          chapterIndex: chapterIndex,
          anchor: fragment,
          level: level.clamp(0, 3),
          children: children,
        ),
      );
    } else if (children.isNotEmpty) {
      entries.addAll(children);
    }
  }
  return entries;
}

String _stripHtml(String input) {
  if (!input.contains('<')) return input.trim();
  final doc = html_parser.parseFragment(input);
  return (doc.text ?? input).replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _countNonWhitespace(String text) {
  var count = 0;
  for (var i = 0; i < text.length; i++) {
    final u = text.codeUnitAt(i);
    if (u > 0x20 && u != 0x3000) count++;
  }
  return count;
}

/// Web 与旧版动态库按标签边界扫描，跳过注释、脚本和样式。
/// 属性值可能包含大于号，只有引号外的右尖括号才结束标签。
final _epubTag = RegExp(
  r'''<!--.*?-->|<(/?)([!?\w:-]+)(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>''',
  dotAll: true,
);

({int chars, String? heading}) _scanHtml(String html, bool needTitle) {
  var chars = 0;
  var start = 0;
  var inBody = false;
  String? hidden;
  int? headingStart;
  String? heading;

  void countUntil(int end) {
    for (var i = start; i < end; i++) {
      final unit = html.codeUnitAt(i);
      if (unit > 0x20 && unit != 0x3000) chars++;
    }
  }

  for (final tag in _epubTag.allMatches(html)) {
    final name = tag[2]?.toLowerCase();
    final close = tag[1] == '/';
    if (hidden == null) countUntil(tag.start);
    start = tag.end;
    if (hidden != null) {
      if (close && name == hidden) hidden = null;
      continue;
    }
    if (name == 'body') {
      if (close) return (chars: chars, heading: heading);
      if (!inBody) chars = 0;
      inBody = true;
    } else if (name == 'style' || name == 'script') {
      if (!close && html[tag.end - 2] != '/') hidden = name;
    } else if (needTitle && const {'title', 'h1', 'h2', 'h3'}.contains(name)) {
      if (!close) headingStart ??= tag.end;
      if (close && headingStart != null) {
        heading = html.substring(headingStart, tag.start);
        needTitle = false;
      }
    }
  }
  if (hidden == null) countUntil(html.length);
  return (chars: chars, heading: heading);
}

String _extensionForImage(String href, String? mediaType) {
  final ext = p.posix.extension(href).toLowerCase().replaceFirst('.', '');
  if (ext.isNotEmpty && ext.length <= 5) return ext;
  return switch (mediaType) {
    'image/jpeg' || 'image/jpg' => 'jpg',
    'image/webp' => 'webp',
    'image/gif' => 'gif',
    _ => 'png',
  };
}

/// Cleans a single EPUB chapter's XHTML so it blends naturally onto Moyue's
/// paper texture, dark theme, Ink Mode, and user typography settings while
/// extracting footnotes and rewriting relative image paths.
BookChapterContent sanitizeEpubChapter({
  required int chapterIndex,
  required String title,
  required String rawXhtml,
  required String chapterHref,
}) => prepareEpubChapter(
  chapterIndex: chapterIndex,
  title: title,
  bytes: utf8.encode(rawXhtml),
  chapterHref: chapterHref,
);

/// 首次解析和磁盘命中共用同一份分块索引，短章仍按整章渲染。
BookChapterContent epubChapterFromSections(
  HtmlSections indexed, {
  required int chapterIndex,
  required String title,
  required String baseDir,
}) {
  return BookChapterContent(
    chapterIndex: chapterIndex,
    title: title,
    charCount: indexed.charCount,
    html: indexed.length == 1 ? indexed.first : null,
    epubSections: indexed.length == 1 ? const [] : indexed,
    epubAnchorSections: indexed.anchors,
    epubPositionIds: indexed.positionIds,
    footnotes: {
      for (final entry in indexed.notes.entries)
        entry.key: BookFootnote(
          id: entry.key,
          label: entry.value.label,
          text: entry.value.text,
        ),
    },
    baseDir: baseDir,
  );
}

String epubChapterDirectory(String href) {
  final directory = p.posix.dirname(href);
  return directory == '.' ? '' : directory;
}

/// 阅读器直接使用解压后的章节字节，避免在 Dart 和 Lexbor 之间反复转码。
BookChapterContent prepareEpubChapter({
  required int chapterIndex,
  required String title,
  required Uint8List bytes,
  required String chapterHref,
}) {
  final baseDir = epubChapterDirectory(chapterHref);
  return buildEpubChapter(
    prepareEpubHtml(bytes, baseDir),
    chapterIndex: chapterIndex,
    title: title,
    baseDir: baseDir,
  );
}

/// 本地文件和内存书籍共用章节组装与脚注处理。
BookChapterContent buildEpubChapter(
  ({html_dom.Document? document, HtmlSections? sections}) parsed, {
  required int chapterIndex,
  required String title,
  required String baseDir,
}) {
  final indexed = parsed.sections;
  if (indexed != null) {
    return epubChapterFromSections(
      indexed,
      chapterIndex: chapterIndex,
      title: title,
      baseDir: baseDir,
    );
  }

  // Web 和未提供 EPUB 专用接口的旧版库仍使用 DOM。
  final body = parsed.document!.body;
  if (body == null) {
    return BookChapterContent(
      chapterIndex: chapterIndex,
      title: title,
      charCount: 0,
      html: '',
      baseDir: baseDir,
    );
  }

  // Strip scripts, style blocks, and stylesheet links so book CSS cannot force
  // jarring white backgrounds or incompatible font colors.
  for (final el in body.querySelectorAll('script, style, link')) {
    el.remove();
  }

  // 1. Collect footnote targets (`aside[epub:type=footnote]`, `[id]` referenced
  //    by `epub:type=noteref` or `#fn*`/`#note*` links).
  final footnotes = <String, BookFootnote>{};
  final noteLinkIds = <String>{};
  final links = body.querySelectorAll('a[href]');
  for (final a in links) {
    final href = (a.attributes['href'] ?? '').trim();
    final epubType = (a.attributes['epub:type'] ?? '').toLowerCase();
    final role = (a.attributes['role'] ?? '').toLowerCase();
    final hashIndex = href.indexOf('#');
    if (hashIndex < 0 || hashIndex + 1 >= href.length) continue;
    final id = href.substring(hashIndex + 1);
    final isNoteRef =
        epubType.contains('noteref') ||
        role == 'doc-noteref' ||
        RegExp(r'^(fn|note|footnote|endnote|n\d)', caseSensitive: false)
            .hasMatch(id) ||
        a.parent?.localName == 'sup' ||
        a.querySelector('sup') != null;
    if (isNoteRef) {
      noteLinkIds.add(id);
    }
  }

  for (final el in body.querySelectorAll('[id]')) {
    final id = el.attributes['id']?.trim();
    if (id == null || id.isEmpty) continue;
    final epubType = (el.attributes['epub:type'] ?? '').toLowerCase();
    final isNoteBody =
        epubType.contains('footnote') ||
        epubType.contains('endnote') ||
        noteLinkIds.contains(id);
    if (!isNoteBody) continue;
    final noteText = el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (noteText.isEmpty) continue;
    footnotes[id] = BookFootnote(id: id, label: id, text: noteText);
    if (epubType.contains('footnote') || el.localName == 'aside') {
      el.remove();
    }
  }

  // Rewrite matching footnote anchor links to `moyue-footnote://<id>`.
  for (final a in links) {
    final href = (a.attributes['href'] ?? '').trim();
    final hashIndex = href.indexOf('#');
    if (hashIndex < 0 || hashIndex + 1 >= href.length) continue;
    final id = href.substring(hashIndex + 1);
    if (footnotes.containsKey(id)) {
      final linkLabel = a.text.trim();
      if (linkLabel.isNotEmpty) {
        footnotes[id] = BookFootnote(
          id: id,
          label: linkLabel,
          text: footnotes[id]!.text,
        );
      }
      a.attributes['href'] = 'moyue-footnote://${Uri.encodeComponent(id)}';
    }
  }

  // 2. Rewrite relative <img src> and <svg><image href> to canonical archive paths.
  for (final img in body.querySelectorAll('img')) {
    final src = img.attributes['src'];
    if (src == null || src.isEmpty) continue;
    if (src.startsWith('http://') ||
        src.startsWith('https://') ||
        src.startsWith('data:')) {
      continue;
    }
    final resolved = resolveEpubHref(baseDir, src).path;
    if (resolved != null) {
      img.attributes['src'] = resolved;
    }
  }
  for (final svg in body.querySelectorAll('svg')) {
    final image = svg.querySelector('image');
    // Dart HTML 解析器保留 XLink 命名空间，原生节点流使用限定名。
    const xlink = html_dom.AttributeName(
      'xlink',
      'href',
      'http://www.w3.org/1999/xlink',
    );
    final href =
        image?.attributes[xlink] ??
        image?.attributes['xlink:href'] ??
        image?.attributes['href'];
    if (href != null && href.isNotEmpty) {
      final resolved = resolveEpubHref(baseDir, href).path;
      if (resolved != null) {
        final replacement = html_dom.Element.tag('img')
          ..attributes['src'] = resolved;
        svg.replaceWith(replacement);
      }
    }
  }

  // 3. Strip conflicting inline colors/backgrounds/fonts while keeping semantic
  //    layout properties (text-align, font-weight, font-style).
  for (final el in body.querySelectorAll(
    '[style], [bgcolor], [color], [face]',
  )) {
    el.attributes.remove('bgcolor');
    el.attributes.remove('color');
    el.attributes.remove('face');
    if (!el.attributes.containsKey('style')) continue;
    final cleaned = _sanitizeInlineStyle(el.attributes['style'] ?? '');
    if (cleaned.isEmpty) {
      el.attributes.remove('style');
    } else {
      el.attributes['style'] = cleaned;
    }
  }
  final positionIds = _markEpubReadingBlocks(body);
  final sections = _epubSections(body);
  return BookChapterContent(
    chapterIndex: chapterIndex,
    title: title,
    charCount: _countNonWhitespace(body.text),
    html: sections.html.isEmpty ? body.innerHtml : null,
    epubSections: sections.html,
    epubAnchorSections: sections.anchors,
    baseDir: baseDir,
    footnotes: footnotes,
    epubPositionIds: positionIds,
  );
}

// Split at normal flow boundaries only. Lists, tables, figures and styled
// containers keep their descendants together and retain their inherited CSS.
({List<String> html, Map<String, int> anchors}) _epubSections(
  html_dom.Element body,
) {
  const single = (html: <String>[], anchors: <String, int>{});
  var root = body;
  const containers = {'div', 'section', 'article', 'main'};
  bool plain(html_dom.Element node) =>
      node.nodes.whereType<html_dom.Text>().every((t) => t.text.trim().isEmpty);
  while (root.children.length == 1 && plain(root)) {
    final child = root.children.single;
    if (!containers.contains(child.localName) || child.attributes.isNotEmpty) {
      break;
    }
    root = child;
  }
  final parts = root.children;
  if (parts.length < 18 || !plain(root)) return single;
  const blocks = {
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'pre',
    'blockquote',
    'hr',
    'figure',
    'div',
    'main',
    'article',
    'section',
    'ul',
    'ol',
    'dl',
    'table',
    'aside',
    'header',
    'footer',
    'nav',
    'img',
  };
  if (parts.any((part) => !blocks.contains(part.localName))) return single;
  final html = <String>[];
  final anchors = <String, int>{};
  final buffer = StringBuffer();
  var count = 0;
  for (final part in parts) {
    if (part.id.isNotEmpty) anchors.putIfAbsent(part.id, () => html.length);
    for (final node in part.querySelectorAll('[id]')) {
      anchors.putIfAbsent(node.id, () => html.length);
    }
    buffer.write(part.outerHtml);
    count++;
    if (count >= 12 || buffer.length >= 4500) {
      html.add(buffer.toString());
      buffer.clear();
      count = 0;
    }
  }
  if (buffer.isNotEmpty) html.add(buffer.toString());
  return (html: html, anchors: anchors);
}

Set<String> _markEpubReadingBlocks(html_dom.Element body) {
  const selector =
      'p,h1,h2,h3,h4,h5,h6,li,dt,dd,blockquote,pre,figcaption,'
      'td,th,div,section,article,img';
  final ids = <String>{};
  for (final element in body.querySelectorAll('[id]')) {
    ids.add(element.id);
  }
  final marked = <String>{};
  var nextId = 0;
  void mark(html_dom.Element element) {
    var id = element.id;
    if (id.isEmpty || marked.contains(id)) {
      do {
        id = 'moyue-reading-block-${nextId++}';
      } while (!ids.add(id));
      element.id = id;
    }
    marked.add(id);
  }

  final mixed = <html_dom.Element>[];
  // 清洗后重新按文档顺序筛选，排除已移除的脚注，计入 SVG 转换出的新图片。
  for (final element in body.querySelectorAll(selector)) {
    final hasChildren = element.children.isNotEmpty;
    if (hasChildren &&
        element.localName == 'p' &&
        element.querySelector('img') != null &&
        element.text.trim().isNotEmpty) {
      mixed.add(element);
      continue;
    }
    if (element.localName != 'img' &&
        ((hasChildren && element.querySelector(selector) != null) ||
            element.text.trim().isEmpty)) {
      continue;
    }
    mark(element);
  }
  // Assign new markers last to preserve identifiers of existing bookmarks.
  for (final paragraph in mixed) {
    mark(paragraph);
  }
  if (marked.isEmpty && body.text.trim().isNotEmpty) {
    final block = html_dom.Element.tag('div');
    block.nodes.addAll(body.nodes.toList());
    body.append(block);
    mark(block);
  }
  return marked;
}

String _sanitizeInlineStyle(String rawStyle) {
  final kept = <String>[];
  for (final decl in rawStyle.split(';')) {
    final colon = decl.indexOf(':');
    if (colon <= 0) continue;
    final prop = decl.substring(0, colon).trim().toLowerCase();
    final value = decl.substring(colon + 1).trim();
    if (value.isEmpty) continue;
    if (prop == 'text-align' ||
        prop == 'font-weight' ||
        prop == 'font-style' ||
        prop == 'text-decoration') {
      kept.add('$prop: $value');
    }
  }
  return kept.join('; ');
}

Future<ParsedEpubBook> parseEpubBookBytes({
  required Uint8List bytes,
  required String fallbackTitle,
  PackageImportTask? task,
}) {
  final input = (bytes, fallbackTitle);
  if (task == null && bytes.length < 128 * 1024) {
    return _parseEpub(input, null);
  }
  return runArchiveWorker(task, input, _parseEpub);
}
