import 'dart:convert';

import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/markdown.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:path/path.dart' as p;

/// 编辑器插入图片允许的扩展名。
const Set<String> packageImageExtensions = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'bmp',
  'avif',
  'heic',
  'heif',
};

/// 编辑器插入图片统一存放的子目录（相对文档所在目录）。
const String packageImageDirName = 'images';

/// 全局内容寻址（CAS）图片共享池根目录。
const String packageBlobDirName = 'blobs';

/// 当前唯一支持的 `.moyue` 文档包格式主版本号。
const int moyueFormatVersion = 2;

bool isPackageImageFileName(String path) {
  final ext = p.posix.extension(path).toLowerCase().replaceFirst('.', '');
  return packageImageExtensions.contains(ext);
}

String blobPathFor(String sha256Hex, String extension) {
  final ext = extension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  return ext.isEmpty
      ? '$packageBlobDirName/$sha256Hex'
      : '$packageBlobDirName/$sha256Hex.$ext';
}

/// 从 Markdown / HTML 文本中提取本地图片引用，
/// 归一化为相对文档目录的链接（忽略网络与 data: URI）。
Set<String> extractPackageImageReferences(
  String content, {
  DocumentKind kind = DocumentKind.markdown,
  bool includeAttachments = false,
}) {
  final references = <String>{};
  void addMatch(String raw) {
    var link = raw.trim();
    if (link.isEmpty || link.contains('://')) return;
    final uri = Uri.tryParse(link);
    if (uri == null || uri.hasScheme || uri.hasAuthority) return;
    link = uri.path;
    if (link.startsWith('./')) link = link.substring(2);
    if (link.isEmpty || link.startsWith('/')) return;
    try {
      final path = Uri.decodeComponent(link);
      if (path.startsWith('/') || path.contains('\\') || path.contains(':')) {
        return;
      }
      references.add(path);
    } on FormatException {
      // Ignore malformed optional links during cleanup and export.
    }
  }

  // 清理只关注图片与视频封面。移动、导出还需要附件和指向音视频的链接。
  if (kind == DocumentKind.markdown && nativeMarkdownAvailable) {
    final index = NativeMarkdownIndex(content);
    for (final link in index.links(content)) {
      if (link.kind == MarkdownLinkKind.image ||
          link.kind == MarkdownLinkKind.htmlImage) {
        addMatch(link.url);
      } else if (includeAttachments &&
          (link.kind == MarkdownLinkKind.htmlAsset ||
              DocumentMediaKind.fromUri(Uri.tryParse(link.url)) != null)) {
        addMatch(link.url);
      }
    }
    return references;
  }

  final markdown = RegExp(r'!\[[^\]]*\]\(\s*<?([^)<>\s]+)>?\s*');
  for (final match in markdown.allMatches(content)) {
    addMatch(match.group(1)!);
  }
  final html = RegExp(
    r"""<img[^>]+src\s*=\s*["']([^"']+)["']""",
    caseSensitive: false,
  );
  for (final match in html.allMatches(content)) {
    addMatch(match.group(1)!);
  }
  final posters = RegExp(
    r'''<video\b[^>]*?\sposter\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))''',
    caseSensitive: false,
  );
  for (final match in posters.allMatches(content)) {
    addMatch(match[1] ?? match[2] ?? match[3]!);
  }
  return references;
}

String normalizeLogicalDirectory(String value) {
  final normalized = p.posix.normalize(value.trim().replaceAll('\\', '/'));
  if (normalized == '.') return '';
  if (normalized.startsWith('../') || p.posix.isAbsolute(normalized)) {
    throw const FormatException('目标文件夹路径不安全');
  }
  return normalized;
}

bool pathContains(String parent, String candidate) =>
    candidate == parent || p.posix.isWithin(parent, candidate);

String replacePathPrefix(
  String path,
  String previousPrefix,
  String nextPrefix,
) {
  if (path == previousPrefix) return nextPrefix;
  final suffix = p.posix.relative(path, from: previousPrefix);
  return p.posix.join(nextPrefix, suffix);
}

Set<String> logicalDirectories({
  required List<Map<String, Object?>> documentRows,
  required List<Map<String, Object?>> nestedRows,
  required String rootPath,
}) {
  final directories = <String>{};
  void addWithParents(String value) {
    var current = value;
    while (current.isNotEmpty && current != '.') {
      directories.add(current);
      final parent = p.posix.dirname(current);
      current = parent == '.' ? '' : parent;
    }
  }

  for (final row in nestedRows) {
    addWithParents(row['logical_path']! as String);
  }
  for (final row in documentRows) {
    addWithParents(
      p.posix.dirname(logicalPathForRow(row, folderPath: rootPath)),
    );
  }
  return directories;
}

List<int> bytesForPackageId(
  String sourceName,
  PackagePayload entries,
) => utf8.encode(
  '$sourceName:${entries.keys.join('|')}:${entries.sizes.values.fold<int>(0, (sum, value) => sum + value)}',
);

String safeArchivePath(String value) => PackageArchiveCodec.safePath(value);

String fileExtension(String value) =>
    p.extension(value).replaceFirst('.', '').toLowerCase();

bool isSupportedDocument(String value) {
  final ext = fileExtension(value);
  return DocumentImportPolicy.textExtensions.contains(ext) ||
      DocumentImportPolicy.bookExtensions.contains(ext);
}

DocumentKind documentKindFor(String value) => switch (fileExtension(value)) {
  'html' || 'htm' => DocumentKind.html,
  'epub' => DocumentKind.epub,
  'txt' => DocumentKind.txt,
  _ => DocumentKind.markdown,
};

String documentCategoryFor(DocumentKind kind) => switch (kind) {
  DocumentKind.html => 'html',
  DocumentKind.epub || DocumentKind.txt => 'book',
  DocumentKind.markdown => 'markdown',
};

String safePackageFileName(String value) =>
    value.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

String logicalPathForRow(
  Map<String, Object?> row, {
  required String folderPath,
}) {
  final stored = row['logical_path'] as String?;
  if (stored != null && stored.trim().isNotEmpty) return stored;
  return p.posix.relative(row['relative_path']! as String, from: folderPath);
}

String renamedLogicalPath(
  ReadingDocument document,
  String title,
  String extension,
) {
  final previous = document.logicalPath;
  final parent = previous == null ? '.' : p.posix.dirname(previous);
  final fileName = '${safePackageFileName(title)}.$extension';
  return parent == '.' ? fileName : p.posix.join(parent, fileName);
}

Set<String> localAssetReferences(String content, DocumentKind kind) {
  final links = extractPackageImageReferences(
    content,
    kind: kind,
    includeAttachments: true,
  );
  if (kind == DocumentKind.markdown && nativeMarkdownAvailable) return links;
  void addLocal(String raw, {bool mediaOnly = false}) {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        raw.startsWith('/')) {
      return;
    }
    if (mediaOnly && DocumentMediaKind.fromUri(uri) == null) return;
    try {
      final path = Uri.decodeComponent(uri.path)
          .replaceFirst(RegExp(r'^\./'), '');
      if (path.isNotEmpty &&
          !path.startsWith('/') &&
          !path.contains('\\') &&
          !path.contains(':')) {
        links.add(path);
      }
    } on FormatException {
      // Ignore a malformed optional attachment.
    }
  }

  final mediaLink = RegExp(r'\[[^\]]*\]\(\s*(?:<([^>]+)>|([^\s)]+))');
  for (final match in mediaLink.allMatches(content)) {
    addLocal(match.group(1) ?? match.group(2)!, mediaOnly: true);
  }
  final htmlAsset = RegExp(
    r'''<(link|script|video|audio|source|a)\b[^>]*>''',
    caseSensitive: false,
  );
  final attribute = RegExp(
    r'''\s(?:href|src)\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))''',
    caseSensitive: false,
  );
  for (final match in htmlAsset.allMatches(content)) {
    for (final attr in attribute.allMatches(match[0]!)) {
      addLocal(
        attr.group(1) ?? attr.group(2) ?? attr.group(3)!,
        mediaOnly: match[1]!.toLowerCase() == 'a',
      );
    }
  }
  final cssAsset = RegExp(
    r'''url\(\s*(["']?)([^"')]+)\1\s*\)''',
    caseSensitive: false,
  );
  for (final match in cssAsset.allMatches(content)) {
    final raw = match.group(2)!.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.hasScheme || raw.startsWith('/')) continue;
    links.add(raw.startsWith('./') ? raw.substring(2) : uri.path);
  }
  return links;
}

bool isPrivateDocumentPath(String path, String documentId) =>
    path.contains('/.documents/$documentId/');

String packageMimeType(String path) {
  return switch (fileExtension(path)) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'svg' => 'image/svg+xml',
    'avif' => 'image/avif',
    'bmp' => 'image/bmp',
    'ico' => 'image/x-icon',
    'css' => 'text/css',
    'js' => 'text/javascript',
    _ => documentMediaTypes[fileExtension(path)] ?? 'application/octet-stream',
  };
}
