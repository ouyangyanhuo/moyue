import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

Pointer<Void> nativeFilePath(String path, Arena arena) => Platform.isWindows
    ? path.toNativeUtf16(allocator: arena).cast<Void>()
    : path.toNativeUtf8(allocator: arena).cast<Void>();

final DynamicLibrary? coreLibrary = _load();

DynamicLibrary? _load() {
  const testPath = String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY');
  final String path;
  if (testPath.isNotEmpty) {
    path = testPath;
  } else if (Platform.isIOS) {
    path = '@executable_path/Frameworks/MoyueCore.framework/MoyueCore';
  } else if (Platform.isAndroid) {
    path = 'libmoyue_core.so';
  } else if (Platform.isWindows || Platform.isLinux) {
    final directory = File(Platform.resolvedExecutable).parent.uri;
    path = directory
        .resolve(Platform.isWindows ? 'moyue_core.dll' : 'lib/libmoyue_core.so')
        .toFilePath();
  } else {
    return null;
  }
  return _open(path);
}

DynamicLibrary? _open(String path) {
  try {
    return DynamicLibrary.open(path);
  } on ArgumentError {
    return null;
  }
}

int? readAbiVersion() => _version(coreLibrary);
int? probeLibrary(String path) => _version(_open(path));

int? _version(DynamicLibrary? library) {
  const name = 'moyue_core_abi_version';
  if (library == null || !library.providesSymbol(name)) return null;
  return library.lookupFunction<Uint32 Function(), int Function()>(name)();
}
