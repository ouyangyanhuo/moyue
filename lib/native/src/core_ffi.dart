import 'dart:ffi';
import 'dart:io';

int? readAbiVersion() {
  final String path;
  if (Platform.isAndroid) {
    path = 'libmoyue_core.so';
  } else if (Platform.isWindows || Platform.isLinux) {
    final directory = File(Platform.resolvedExecutable).parent.uri;
    path = directory
        .resolve(Platform.isWindows ? 'moyue_core.dll' : 'lib/libmoyue_core.so')
        .toFilePath();
  } else {
    return null;
  }
  return probeLibrary(path);
}

int? probeLibrary(String path) {
  try {
    final library = DynamicLibrary.open(path);
    final version = library.lookupFunction<Uint32 Function(), int Function()>(
      'moyue_core_abi_version',
    );
    return version();
  } on ArgumentError {
    // Opening the library or looking up the ABI entry point failed.
    return null;
  }
}
