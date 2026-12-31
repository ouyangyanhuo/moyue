import 'package:moyue_application/core/navigation/moyue_route_registry.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/epub/epub_reader_page.dart';

/// Wires concrete feature page route factories into [MoyueRoutes].
///
/// Called once during app startup (and in isolated widget tests that pump
/// feature pages directly without [MoyueApp]).
void registerMoyueRoutes() {
  MoyueRoutes.register(
    documentReader: documentReaderRoute,
    epubReader: epubReaderRoute,
    documentEditor: documentEditorRoute,
  );
}
