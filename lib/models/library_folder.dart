import 'package:moyue_application/models/reading_document.dart';

class LibraryFolder {
  const LibraryFolder({
    required this.id,
    required this.name,
    required this.documents,
    required this.updatedAt,
    this.subfolderPaths = const [],
    this.sortOrder,
    this.subfolderSortOrders = const {},
  });

  final String id;
  final String name;
  final List<ReadingDocument> documents;
  final DateTime updatedAt;

  /// 已持久化的空目录与非空目录，均为相对当前根文件夹的逻辑路径。
  final List<String> subfolderPaths;

  /// 首页根文件夹的手动排序顺序索引；空值表示尚未手动排序。
  final int? sortOrder;

  /// 逻辑子目录路径对应的手动排序索引映射。
  final Map<String, int> subfolderSortOrders;

  LibraryFolder updateDocument(ReadingDocument document) {
    if (!documents.any((item) => item.id == document.id)) return this;
    final updated = [
      for (final item in documents)
        item.id == document.id
            ? document.metadata.copyWith(sortOrder: item.sortOrder)
            : item,
    ]..sort((a, b) {
        final aOrder = a.sortOrder;
        final bOrder = b.sortOrder;
        if (aOrder == null && bOrder != null) return -1;
        if (aOrder != null && bOrder == null) return 1;
        if (aOrder != null && bOrder != null && aOrder != bOrder) {
          return aOrder.compareTo(bOrder);
        }
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return copyWith(documents: updated, updatedAt: document.updatedAt);
  }

  LibraryFolder copyWith({
    String? name,
    List<ReadingDocument>? documents,
    DateTime? updatedAt,
    List<String>? subfolderPaths,
    int? sortOrder,
    Map<String, int>? subfolderSortOrders,
  }) => LibraryFolder(
    id: id,
    name: name ?? this.name,
    documents: documents ?? this.documents,
    updatedAt: updatedAt ?? this.updatedAt,
    subfolderPaths: subfolderPaths ?? this.subfolderPaths,
    sortOrder: sortOrder ?? this.sortOrder,
    subfolderSortOrders: subfolderSortOrders ?? this.subfolderSortOrders,
  );
}
