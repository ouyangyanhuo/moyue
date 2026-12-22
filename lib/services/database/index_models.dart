import 'dart:typed_data';

import 'package:moyue_application/models/reading_document.dart';

class FolderRecord {
  const FolderRecord({
    required this.id,
    required this.category,
    required this.name,
    required this.single,
    required this.marker,
    required this.relativePath,
    required this.entryCount,
    required this.createdAt,
    required this.updatedAt,
    this.parentId,
    this.logicalPath = '',
    this.sortOrder,
  });

  final String id;
  final String category;
  final String name;
  final bool single;
  final String marker;
  final String relativePath;
  final int entryCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 空值表示首页中的根文件夹；非空值表示另一个 folders 行的子目录。
  final String? parentId;

  /// 相对根文件夹的可见目录路径，只使用 `/` 分隔。
  final String logicalPath;
  final int? sortOrder;

  Map<String, Object?> toMap() => {
    'id': id,
    'category': category,
    'name': name,
    'single': single ? 1 : 0,
    'marker': marker,
    'relative_path': relativePath,
    'entry_count': entryCount,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
    'parent_id': parentId,
    'logical_path': logicalPath,
    if (sortOrder != null) 'sort_order': sortOrder,
  };
}

class DocumentRecord {
  const DocumentRecord({
    required this.id,
    required this.folderId,
    required this.name,
    required this.kind,
    required this.relativePath,
    required this.logicalPath,
    required this.isPrimary,
    required this.contentHash,
    required this.createdAt,
    required this.updatedAt,
    this.sourceUrl,
    this.origin,
    this.editedAt,
    this.sortOrder,
  });

  final String id;
  final String folderId;
  final String name;
  final String kind;
  final String relativePath;
  final String logicalPath;
  final bool isPrimary;
  final String contentHash;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? sourceUrl;
  final DocumentOrigin? origin;
  final DateTime? editedAt;
  final int? sortOrder;

  Map<String, Object?> toMap() => {
    'id': id,
    'folder_id': folderId,
    'name': name,
    'kind': kind,
    'relative_path': relativePath,
    'logical_path': logicalPath,
    'is_primary': isPrimary ? 1 : 0,
    'content_hash': contentHash,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
    'source_url': sourceUrl,
    'origin': origin?.name,
    'edited_at': editedAt?.millisecondsSinceEpoch,
    if (sortOrder != null) 'sort_order': sortOrder,
  };
}

extension DocumentIndexMetadata on Map<String, Object?> {
  DateTime? documentDate(String column) => switch (this[column]) {
    final int milliseconds => DateTime.fromMillisecondsSinceEpoch(milliseconds),
    _ => null,
  };

  DocumentOrigin? get documentOrigin => switch (this['origin']) {
    'created' => DocumentOrigin.created,
    'imported' => DocumentOrigin.imported,
    _ => null,
  };
}

class ResourceRecord {
  const ResourceRecord({
    required this.id,
    required this.folderId,
    required this.documentId,
    required this.name,
    required this.mimeType,
    required this.relativePath,
    required this.contentHash,
    required this.sizeBytes,
    this.blobPath,
    this.compressionQuality,
  });

  final String id;
  final String folderId;
  final String? documentId;
  final String name;
  final String mimeType;
  final String relativePath;
  final String contentHash;
  final int sizeBytes;

  /// 全局内容寻址（CAS）物理路径（如 `blobs/<sha256>.webp`）。
  /// 历史资源为 null，按 [relativePath] 直接读取。
  final String? blobPath;

  /// 若图片经过墨阅压缩管线处理，记录实际压缩质量（90 / 75 / 60）；
  /// 未压缩原图、动图、小图或非图片资源为 null。
  final int? compressionQuality;

  Map<String, Object?> toMap() => {
    'id': id,
    'folder_id': folderId,
    'document_id': documentId,
    'name': name,
    'mime_type': mimeType,
    'relative_path': relativePath,
    'content_hash': contentHash,
    'size_bytes': sizeBytes,
    'blob_path': blobPath,
    'compression_quality': compressionQuality,
  };
}

/// EPUB 中央目录定位信息。只存原书内的相对路径和偏移。
typedef EpubEntry = ({
  int offset,
  int method,
  int compressed,
  int size,
  int crc,
});

/// 每条 16 字节，与 C++ 的 MoyueTxtBlock 布局一致。索引只在本机缓存。
class TxtBlockIndex {
  TxtBlockIndex(this.encoding, this.blocks);

  static const stride = 16;
  final int encoding;
  final Uint8List blocks;
  late final _data = ByteData.sublistView(blocks);

  int get count => blocks.length ~/ stride;
  int offset(int i) => _data.getUint64(i * stride, Endian.host);
  int length(int i) => _data.getUint32(i * stride + 8, Endian.host);
  int chars(int i) => _data.getUint32(i * stride + 12, Endian.host);

  int get totalChars {
    var total = 0;
    for (var i = 0; i < count; i++) {
      total += chars(i);
    }
    return total;
  }
}

class BookRecord {
  const BookRecord({
    required this.documentId,
    this.author,
    this.description,
    this.coverBlobPath,
    this.encoding,
    required this.chapterCount,
    required this.totalChars,
    required this.fileSizeBytes,
    required this.tocJson,
    required this.spineJson,
    this.txtChapters = const [],
    this.txtIndex,
    this.coverPreview,
    this.epubEntries = const {},
  });

  final String documentId;
  final String? author;
  final String? description;
  final String? coverBlobPath;
  final String? encoding;
  final int chapterCount;
  final int totalChars;
  final int fileSizeBytes;
  final String tocJson;
  final String spineJson;
  final List<String> txtChapters;
  final TxtBlockIndex? txtIndex;
  final Uint8List? coverPreview;
  final Map<String, EpubEntry> epubEntries;

  Map<String, Object?> toMap() => {
    'document_id': documentId,
    'author': author,
    'description': description,
    'cover_blob_path': coverBlobPath,
    'encoding': encoding,
    'chapter_count': chapterCount,
    'total_chars': totalChars,
    'file_size_bytes': fileSizeBytes,
    'toc_json': tocJson,
    'spine_json': spineJson,
  };
}

class BookBookmarkRecord {
  const BookBookmarkRecord({
    required this.id,
    required this.documentId,
    required this.chapterIndex,
    required this.charOffset,
    required this.fraction,
    required this.chapterTitle,
    required this.excerpt,
    required this.createdAt,
    this.positionJson,
  });

  final String id;
  final String documentId;
  final int chapterIndex;
  final int charOffset;
  final double fraction;
  final String chapterTitle;
  final String excerpt;
  final DateTime createdAt;
  final String? positionJson;

  Map<String, Object?> toMap() => {
    'id': id,
    'document_id': documentId,
    'chapter_index': chapterIndex,
    'char_offset': charOffset,
    'fraction': fraction,
    'chapter_title': chapterTitle,
    'excerpt': excerpt,
    'created_at': createdAt.millisecondsSinceEpoch,
    'position_json': positionJson,
  };
}
