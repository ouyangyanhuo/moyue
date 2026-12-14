import 'package:moyue_application/core/files/document_failure.dart';

abstract final class DocumentImportPolicy {
  static const supportedExtensions = {
    ...packageExtensions,
    ...textExtensions,
    ...bookExtensions,
  };

  static const packageExtensions = <String>{'zip', 'moyue'};
  static const textExtensions = {'md', ...htmlExtensions};
  static const htmlExtensions = {'html', 'htm'};
  static const bookExtensions = {'epub', 'txt'};

  static String extensionOf(String fileName) {
    final normalized = fileName.replaceAll('\\', '/');
    final basename = normalized.substring(normalized.lastIndexOf('/') + 1);
    final dot = basename.lastIndexOf('.');
    if (dot <= 0 || dot == basename.length - 1) return '';
    return basename.substring(dot + 1).toLowerCase();
  }

  static String? supportedExtensionOf(String fileName) {
    final extension = extensionOf(fileName);
    return supportedExtensions.contains(extension) ? extension : null;
  }

  static bool isPackageFileName(String fileName) =>
      packageExtensions.contains(extensionOf(fileName));

  static bool isBookFileName(String fileName) =>
      bookExtensions.contains(extensionOf(fileName));

  // Standalone files only. Archives enforce their own streaming limits.
  static void checkSize(String extension, int bytes) {
    final limit = switch (extension) {
      'epub' => 80,
      'txt' => 40,
      _ when textExtensions.contains(extension) => 8,
      _ => null,
    };
    if (limit != null && bytes > limit * 1024 * 1024) {
      throw DocumentFailure.tooLarge(limit);
    }
  }
}
