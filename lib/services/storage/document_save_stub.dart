import 'dart:typed_data';

import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';

Future<void> recoverDocumentSaves(
  LocalPackageFileStore store,
  MoyueIndexDatabase db,
) async {}

Future<void> saveLocalDocument(
  LocalPackageFileStore store,
  DocumentRecord document,
  Uint8List bytes,
  Future<void> Function(Future<void> Function(String oldHash) publish) commit,
) => throw UnsupportedError('Local files are unavailable');
