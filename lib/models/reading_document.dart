enum DocumentKind {
  markdown('Markdown', 'md'),
  html('HTML', 'html');

  const DocumentKind(this.label, this.extension);
  final String label;
  final String extension;
}

enum DocumentOrigin { created, imported }

class ReadingDocument {
  const ReadingDocument({
    required this.id,
    required this.title,
    required this.content,
    required this.kind,
    required this.updatedAt,
    this.createdAt,
    this.editedAt,
    this.origin,
    this.contentLoaded = true,
    this.contentFingerprint,
    this.sourceLabel = '本地文件',
    this.filePath,
    this.folderId,
    this.relativePath,
    this.logicalPath,
    this.sortOrder,
  });

  final String id;
  final String title;
  final String content;

  /// Empty text is a valid document; distinguish it from an unloaded index row.
  final bool contentLoaded;

  /// SHA-256 of the decoded text as UTF-8, used to match reading layouts.
  final String? contentFingerprint;
  final DocumentKind kind;
  final DateTime updatedAt;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final DocumentOrigin? origin;
  final String sourceLabel;
  final String? filePath;
  final String? folderId;
  final String? relativePath;

  /// 文档在用户文件夹中的可见路径。物理路径可用 ID 隔离，二者不可混用。
  final String? logicalPath;

  /// 同分区内用户手动拖动排序后的顺序索引；空值表示尚未手动排序。
  final int? sortOrder;

  ReadingDocument copyWith({
    String? id,
    String? title,
    String? content,
    bool? contentLoaded,
    String? contentFingerprint,
    DocumentKind? kind,
    DateTime? updatedAt,
    DateTime? createdAt,
    DateTime? editedAt,
    DocumentOrigin? origin,
    String? sourceLabel,
    String? filePath,
    String? folderId,
    String? relativePath,
    String? logicalPath,
    int? sortOrder,
  }) => ReadingDocument(
    id: id ?? this.id,
    title: title ?? this.title,
    content: content ?? this.content,
    contentLoaded:
        contentLoaded ?? (content != null ? true : this.contentLoaded),
    contentFingerprint:
        contentFingerprint ??
        (content == null ? this.contentFingerprint : null),
    kind: kind ?? this.kind,
    updatedAt: updatedAt ?? this.updatedAt,
    createdAt: createdAt ?? this.createdAt,
    editedAt: editedAt ?? this.editedAt,
    origin: origin ?? this.origin,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    filePath: filePath ?? this.filePath,
    folderId: folderId ?? this.folderId,
    relativePath: relativePath ?? this.relativePath,
    logicalPath: logicalPath ?? this.logicalPath,
    sortOrder: sortOrder ?? this.sortOrder,
  );

  ReadingDocument get metadata => copyWith(content: '', contentLoaded: false);
}
