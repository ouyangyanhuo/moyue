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
  const DocumentFailure(this.reason, String detail) : super(detail);

  final DocumentFailureReason reason;
}
