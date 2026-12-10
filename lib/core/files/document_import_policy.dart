abstract final class DocumentImportPolicy {
  static const supportedExtensions = <String>{
    'zip',
    'moyue',
    'md',
    'html',
    'htm',
    'epub',
    'txt',
  };

  static const packageExtensions = <String>{'zip', 'moyue'};
  static const textExtensions = <String>{'md', 'html', 'htm'};
  static const htmlExtensions = <String>{'html', 'htm'};
  static const bookExtensions = <String>{'epub', 'txt'};
  static const epubExtensions = <String>{'epub'};
  static const txtExtensions = <String>{'txt'};

  static String extensionOf(String fileName) {
    final normalized = fileName.replaceAll('\\', '/');
    final basename = normalized.substring(normalized.lastIndexOf('/') + 1);
    final dot = basename.lastIndexOf('.');
    if (dot <= 0 || dot == basename.length - 1) return '';
    return basename.substring(dot + 1).toLowerCase();
  }

  static bool supportsFileName(String fileName) =>
      supportedExtensions.contains(extensionOf(fileName));

  static bool isPackageFileName(String fileName) =>
      packageExtensions.contains(extensionOf(fileName));

  static bool isTextFileName(String fileName) =>
      textExtensions.contains(extensionOf(fileName));

  static bool isHtmlFileName(String fileName) =>
      htmlExtensions.contains(extensionOf(fileName));

  static bool isBookFileName(String fileName) =>
      bookExtensions.contains(extensionOf(fileName));

  static bool isEpubFileName(String fileName) =>
      epubExtensions.contains(extensionOf(fileName));

  static bool isTxtFileName(String fileName) =>
      txtExtensions.contains(extensionOf(fileName));
}
