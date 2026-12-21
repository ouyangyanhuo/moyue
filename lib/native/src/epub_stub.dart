import 'dart:typed_data';

import '../../services/database/index_models.dart';

const nativeEpubAvailable = false;
Uint8List readNativeEpub(String path, EpubEntry entry) =>
    throw UnsupportedError('EPUB FFI');
