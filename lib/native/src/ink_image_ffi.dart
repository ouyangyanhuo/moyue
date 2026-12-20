import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../core/theme/moyue_theme.dart';
import '../moyue_core.dart';
import 'core_ffi.dart';

const _symbol = 'moyue_ink_quantize';
final inkImageAvailable =
    MoyueCore.isAvailable && coreLibrary!.providesSymbol(_symbol);

final nativeInkQuantize = coreLibrary!
    .lookupFunction<
      Int32 Function(Pointer<Uint8>, Uint32, Uint32, Pointer<Uint32>, Uint8),
      int Function(Pointer<Uint8>, int, int, Pointer<Uint32>, int)
    >(_symbol);

final _ramp = Uint32List.fromList([
  for (final color in moyueInkGrayRamp) color.toARGB32() & 0xffffff,
]);

TransferableTypedData quantizeInkPixels(
  Uint8List pixels,
  int width,
  int height,
  bool dark,
) {
  if (!inkImageAvailable) throw UnsupportedError('缺少墨模式图像接口 $_symbol');
  if (width <= 0 || height <= 0 || pixels.length != width * height * 4) {
    throw ArgumentError('RGBA 数据长度与图片尺寸不符');
  }

  return using((arena) {
    final buffer = arena<Uint8>(pixels.length);
    final rgba = buffer.asTypedList(pixels.length)..setAll(0, pixels);
    final ramp = arena<Uint32>(16);
    ramp.asTypedList(16).setAll(0, _ramp);
    final status = nativeInkQuantize(buffer, width, height, ramp, dark ? 1 : 0);
    if (status != 0) throw StateError('墨模式图像处理失败（错误码 $status）');
    // 在释放原生内存前直接生成发给主 isolate 的数据。
    return TransferableTypedData.fromList([rgba]);
  }, malloc);
}
