import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Converts the first frame of an image into a deterministic, 16-tone Carta
/// e-paper rendering using S-curve contrast shaping and Floyd-Steinberg
/// error-diffusion dithering on a single long-lived worker isolate.
class InkImageProcessor {
  const InkImageProcessor._();

  static Future<ui.Image?> process(
    Uint8List encodedBytes, {
    required bool dark,
    int maximumDimension = 1280,
    int? targetPixelWidth,
    int? targetPixelHeight,
  }) async {
    ui.ImmutableBuffer? encodedBuffer;
    ui.ImageDescriptor? encodedDescriptor;
    ui.Codec? codec;
    ui.Image? source;
    try {
      encodedBuffer = await ui.ImmutableBuffer.fromUint8List(encodedBytes);
      encodedDescriptor = await ui.ImageDescriptor.encoded(encodedBuffer);
      final widthLimit = math.min(
        maximumDimension,
        targetPixelWidth ?? maximumDimension,
      );
      final heightLimit = math.min(
        maximumDimension,
        targetPixelHeight ?? maximumDimension,
      );
      final scale = math.min(
        1.0,
        math.min(
          widthLimit / encodedDescriptor.width,
          heightLimit / encodedDescriptor.height,
        ),
      );
      final targetWidth = (encodedDescriptor.width * scale).round().clamp(
        1,
        maximumDimension,
      );
      final targetHeight = (encodedDescriptor.height * scale).round().clamp(
        1,
        maximumDimension,
      );
      codec = await encodedDescriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      source = frame.image;
      final byteData = await source.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) return null;
      final transformed = await _InkPixelWorker.instance.transform(
        pixels: TransferableTypedData.fromList([
          byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          ),
        ]),
        dark: dark,
        width: source.width,
      );
      final rawBuffer = await ui.ImmutableBuffer.fromUint8List(transformed);
      try {
        final descriptor = ui.ImageDescriptor.raw(
          rawBuffer,
          width: source.width,
          height: source.height,
          rowBytes: source.width * 4,
          pixelFormat: ui.PixelFormat.rgba8888,
        );
        try {
          final resultCodec = await descriptor.instantiateCodec();
          try {
            return (await resultCodec.getNextFrame()).image;
          } finally {
            resultCodec.dispose();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        rawBuffer.dispose();
      }
    } on Object {
      return null;
    } finally {
      source?.dispose();
      codec?.dispose();
      encodedDescriptor?.dispose();
      encodedBuffer?.dispose();
    }
  }
}

class _InkPixelWorker {
  _InkPixelWorker._();

  static final instance = _InkPixelWorker._();

  final ReceivePort _receivePort = ReceivePort();
  final Map<int, Completer<Uint8List>> _requests = {};
  Future<void>? _startup;
  SendPort? _sendPort;
  int _nextRequest = 1;

  Future<Uint8List> transform({
    required TransferableTypedData pixels,
    required bool dark,
    required int width,
  }) async {
    await (_startup ??= _start());
    final id = _nextRequest++;
    final completer = Completer<Uint8List>();
    _requests[id] = completer;
    _sendPort!.send([id, pixels, dark, width]);
    return completer.future;
  }

  Future<void> _start() async {
    final ready = Completer<void>();
    _receivePort.listen((message) {
      if (message is SendPort) {
        _sendPort = message;
        if (!ready.isCompleted) ready.complete();
        return;
      }
      if (message is! List || message.length < 2) return;
      final id = message[0] as int;
      final completer = _requests.remove(id);
      if (completer == null) return;
      final result = message[1];
      if (result is TransferableTypedData) {
        completer.complete(result.materialize().asUint8List());
      } else {
        completer.completeError(StateError('Ink image worker failed'));
      }
    });
    await Isolate.spawn(_inkPixelWorkerMain, _receivePort.sendPort);
    await ready.future;
  }
}

void _inkPixelWorkerMain(SendPort output) {
  final input = ReceivePort();
  output.send(input.sendPort);
  input.listen((message) {
    if (message is! List || message.length != 4) return;
    final id = message[0] as int;
    try {
      final transformed = _quantizeInkPixels(
        _InkPixelPayload(
          pixels: message[1] as TransferableTypedData,
          dark: message[2] as bool,
          width: message[3] as int,
        ),
      );
      output.send([
        id,
        TransferableTypedData.fromList([transformed]),
      ]);
    } on Object {
      output.send([id, null]);
    }
  });
}

class _InkPixelPayload {
  const _InkPixelPayload({
    required this.pixels,
    required this.dark,
    required this.width,
  });

  final TransferableTypedData pixels;
  final bool dark;
  final int width;
}

Uint8List _quantizeInkPixels(_InkPixelPayload payload) {
  final pixels = payload.pixels.materialize().asUint8List();
  final width = payload.width;
  if (width <= 0 || pixels.length < 4) return pixels;
  final totalPixels = pixels.length ~/ 4;
  final height = totalPixels ~/ width;
  if (height <= 0) return pixels;

  final ramp = <int>[
    // 像素写回只取 RGB，去掉 Alpha 位以便与原始色值直接比较。
    for (final color in moyueInkGrayRamp) color.toARGB32() & 0xFFFFFF,
  ];
  final luma = Float32List(totalPixels);
  for (var i = 0; i < totalPixels; i++) {
    final offset = i * 4;
    final raw =
        (pixels[offset] * 0.2126 +
            pixels[offset + 1] * 0.7152 +
            pixels[offset + 2] * 0.0722) /
        255.0;
    // Gentle S-curve contrast lift for crisp e-ink print separation.
    final centered = 2.0 * raw - 1.0;
    final boosted = (raw + 0.14 * (raw - 0.5) * (1.0 - centered * centered))
        .clamp(0.0, 1.0);
    luma[i] = (payload.dark ? 1.0 - boosted : boosted) * 255.0;
  }

  // Floyd-Steinberg error-diffusion dithering across the 16-level Carta ramp.
  const step = 255.0 / 15.0;
  for (var y = 0; y < height; y++) {
    final rowOffset = y * width;
    for (var x = 0; x < width; x++) {
      final index = rowOffset + x;
      final oldVal = luma[index].clamp(0.0, 255.0);
      final level = (oldVal / step).round().clamp(0, 15);
      final newVal = level * step;
      final err = oldVal - newVal;

      if (x + 1 < width) luma[index + 1] += err * (7.0 / 16.0);
      if (y + 1 < height) {
        final nextRow = index + width;
        if (x > 0) luma[nextRow - 1] += err * (3.0 / 16.0);
        luma[nextRow] += err * (5.0 / 16.0);
        if (x + 1 < width) luma[nextRow + 1] += err * (1.0 / 16.0);
      }

      final color = ramp[level];
      final offset = index * 4;
      pixels[offset] = (color >> 16) & 0xFF;
      pixels[offset + 1] = (color >> 8) & 0xFF;
      pixels[offset + 2] = color & 0xFF;
    }
  }
  return pixels;
}
