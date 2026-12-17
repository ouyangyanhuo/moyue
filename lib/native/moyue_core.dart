import 'src/core_stub.dart' if (dart.library.ffi) 'src/core_ffi.dart' as native;

/// Loaded on first use only. A missing library or incompatible ABI leaves
/// callers free to use the existing Dart implementation.
abstract final class MoyueCore {
  static const supportedAbi = 1;
  static final int? abiVersion = native.readAbiVersion();
  static bool get isAvailable => abiVersion == supportedAbi;
}
