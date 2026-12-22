import 'dart:isolate';
import 'dart:typed_data';

const inkImageAvailable = false;

TransferableTypedData quantizeInkPixels(
  Uint8List pixels,
  int width,
  int height,
) => throw UnsupportedError('当前平台不支持墨模式图像处理');
