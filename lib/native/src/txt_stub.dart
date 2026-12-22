import 'dart:typed_data';

import '../../services/database/index_models.dart';

const nativeTxtAvailable = false;

TxtBlockIndex indexNativeTxt({
  String? path,
  Uint8List? bytes,
  int encoding = 0,
}) => throw UnsupportedError('TXT native index');

Uint8List readNativeTxt(String path, int offset, int size) =>
    throw UnsupportedError('TXT native read');
