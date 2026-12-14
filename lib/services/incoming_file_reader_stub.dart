import 'dart:typed_data';

Future<Uint8List> readIncomingFile(String path, String extension) =>
    Future.error(UnsupportedError('Incoming files are unavailable'));

Future<void> deleteIncomingFile(String path) async {}
