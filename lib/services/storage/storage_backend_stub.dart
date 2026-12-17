import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/storage/storage_backend_base.dart';

MoyueStorageBackend createStorageBackend() => _StubStorageBackend();

class _StubStorageBackend implements MoyueStorageBackend {
  @override
  Future<List<ReadingDocument>> loadDocuments() async => const [];

  @override
  Future<ReadingDocument> readDocument(ReadingDocument document) async {
    if (document.contentLoaded) return document;
    throw StateError('No element');
  }

  @override
  Future<void> deleteDocument(ReadingDocument document) async {}
}
