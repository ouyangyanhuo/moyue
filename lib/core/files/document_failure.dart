class DocumentSaveConflict implements Exception {
  const DocumentSaveConflict();
}

enum DocumentFailureReason {
  unsupportedType,
  unreadableFile,
  textTooLarge,
  packageTooLarge,
  invalidArchive,
  encryptedArchive,
  tooFewFiles,
  noDocuments,
  unsupportedArchiveEntry,
  duplicateFolder,
  destinationMissing,
  invalidMove,
  emptyExport,
  exportTooLarge,
}

class DocumentFailure extends FormatException {
  const DocumentFailure(this.reason, String detail)
    : limitMb = null,
      super(detail);

  const DocumentFailure.tooLarge(int limit)
    : reason = DocumentFailureReason.textTooLarge,
      limitMb = limit,
      super('File exceeds the import size limit');

  final int? limitMb;

  final DocumentFailureReason reason;
}
