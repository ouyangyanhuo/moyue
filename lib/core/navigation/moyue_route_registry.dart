import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';

typedef MoyueDocumentReaderRouteBuilder =
    Route<void> Function(
      BuildContext context,
      ReadingDocument document, {
      Object? titleHeroTag,
      bool readOnly,
    });

typedef MoyueEpubReaderRouteBuilder =
    Route<void> Function(
      BuildContext context,
      ReadingDocument document, {
      Object? titleHeroTag,
    });

typedef MoyueDocumentEditorRouteBuilder =
    Route<ReadingDocument?> Function(BuildContext context, Object? arguments);

/// Decoupled navigation registry populated by the app composition root
/// (`lib/app/moyue_routes.dart`) so feature modules never import each other's
/// page implementations directly.
abstract final class MoyueRoutes {
  static MoyueDocumentReaderRouteBuilder? _documentReader;
  static MoyueEpubReaderRouteBuilder? _epubReader;
  static MoyueDocumentEditorRouteBuilder? _documentEditor;

  static void register({
    required MoyueDocumentReaderRouteBuilder documentReader,
    required MoyueEpubReaderRouteBuilder epubReader,
    required MoyueDocumentEditorRouteBuilder documentEditor,
  }) {
    _documentReader = documentReader;
    _epubReader = epubReader;
    _documentEditor = documentEditor;
  }

  static bool get isRegistered =>
      _documentReader != null && _epubReader != null && _documentEditor != null;

  static Route<void> documentReader(
    BuildContext context,
    ReadingDocument document, {
    Object? titleHeroTag,
    bool readOnly = false,
  }) {
    final builder = _documentReader;
    assert(
      builder != null,
      'MoyueRoutes.register(...) must be called before opening a document reader.',
    );
    return builder!(
      context,
      document,
      titleHeroTag: titleHeroTag,
      readOnly: readOnly,
    );
  }

  static Route<void> epubReader(
    BuildContext context,
    ReadingDocument document, {
    Object? titleHeroTag,
  }) {
    final builder = _epubReader;
    assert(
      builder != null,
      'MoyueRoutes.register(...) must be called before opening an EPUB reader.',
    );
    return builder!(context, document, titleHeroTag: titleHeroTag);
  }

  static Route<void> readerFor(
    BuildContext context,
    ReadingDocument document, {
    Object? titleHeroTag,
    bool readOnly = false,
  }) => document.kind == DocumentKind.epub
      ? epubReader(context, document, titleHeroTag: titleHeroTag)
      : documentReader(
          context,
          document,
          titleHeroTag: titleHeroTag,
          readOnly: readOnly,
        );
}

/// Top-level restorable route entry point for [Navigator.restorablePush].
@pragma('vm:entry-point')
Route<ReadingDocument?> moyueDocumentEditorRoute(
  BuildContext context,
  Object? arguments,
) {
  final builder = MoyueRoutes._documentEditor;
  assert(
    builder != null,
    'MoyueRoutes.register(...) must be called before opening the document editor.',
  );
  return builder!(context, arguments);
}

/// Serializes editor launch arguments for [Navigator.restorablePush].
Map<String, Object?>? moyueMarkdownEditorArguments(
  ReadingDocument? document, {
  LibraryFolder? targetFolder,
  String targetLogicalDirectory = '',
}) {
  if (document == null) {
    if (targetFolder == null) return null;
    return {
      'targetFolderId': targetFolder.id,
      'targetFolderName': targetFolder.name,
      'targetLogicalDirectory': targetLogicalDirectory,
    };
  }
  return {
    'id': document.id,
    'title': document.title,
    'content': document.content,
    'contentLoaded': document.contentLoaded,
    'kind': document.kind.name,
    'updatedAt': document.updatedAt.millisecondsSinceEpoch,
    'filePath': document.filePath,
    'folderId': document.folderId,
    'relativePath': document.relativePath,
    'logicalPath': document.logicalPath,
    'bookEncoding': document.bookEncoding,
  };
}
