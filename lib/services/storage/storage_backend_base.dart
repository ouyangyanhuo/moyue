import 'package:moyue_application/models/reading_document.dart';

abstract interface class MoyueStorageBackend {
  Future<List<ReadingDocument>> loadDocuments();

  Future<ReadingDocument> readDocument(ReadingDocument document);

  Future<void> deleteDocument(ReadingDocument document);
}
