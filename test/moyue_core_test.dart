@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/moyue_core.dart';
import 'package:moyue_application/native/src/core_ffi.dart';

void main() {
  test('missing native library permits Dart fallback', () {
    expect(probeLibrary('moyue_core_missing_for_test.invalid'), isNull);
    expect(
      MoyueCore.isAvailable,
      MoyueCore.abiVersion == MoyueCore.supportedAbi,
    );
  });

  const path = String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY');
  if (path.isNotEmpty) {
    test('compiled C++ library exposes the supported ABI', () {
      expect(probeLibrary(path), MoyueCore.supportedAbi);
    });
  }
}
