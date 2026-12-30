import 'package:moyue_application/models/reading_document.dart';

/// Match the database order: new items first, then manually ordered items.
int compareLibraryRows(int? a, DateTime aTime, int? b, DateTime bTime) {
  if (a == null && b != null) return -1;
  if (a != null && b == null) return 1;
  if (a != b) return a!.compareTo(b!);
  return bTime.compareTo(aTime);
}

/// Only the edited row can change position. Keep equal rows stable.
List<T> replaceLibraryRow<T>(
  List<T> rows,
  int index,
  T replacement,
  int Function(T, T) compare,
) {
  final next = List<T>.of(rows);
  var i = index;
  while (i > 0 && compare(replacement, next[i - 1]) < 0) {
    next[i] = next[i - 1];
    i--;
  }
  while (i + 1 < next.length && compare(replacement, next[i + 1]) > 0) {
    next[i] = next[i + 1];
    i++;
  }
  next[i] = replacement;
  return next;
}

int compareDocuments(ReadingDocument a, ReadingDocument b) =>
    compareLibraryRows(a.sortOrder, a.updatedAt, b.sortOrder, b.updatedAt);

int compareFolders(LibraryFolder a, LibraryFolder b) =>
    compareLibraryRows(a.sortOrder, a.updatedAt, b.sortOrder, b.updatedAt);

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
    final index = documents.indexWhere((item) => item.id == document.id);
    if (index < 0) return this;
    final updated = replaceLibraryRow(
      documents,
      index,
      document.metadata.copyWith(sortOrder: documents[index].sortOrder),
      compareDocuments,
    );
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
