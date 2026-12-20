import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../native/src/ink_image_stub.dart'
    if (dart.library.ffi) '../native/src/ink_image_ffi.dart'
    as ink;

/// Converts the first frame of an image into a deterministic, 16-tone Carta
/// e-paper rendering using S-curve contrast shaping and Floyd-Steinberg
/// error-diffusion dithering on a single long-lived worker isolate.
class InkImageProcessor {
  const InkImageProcessor._();

  static bool get isAvailable => ink.inkImageAvailable;

  static const Duration _stepTimeout = Duration(seconds: 4);
  static Future<void> _serialTail = Future<void>.value();

  static Future<ui.Image?> process(
    Uint8List encodedBytes, {
    required bool dark,
    int maximumDimension = 1280,
    int? targetPixelWidth,
    int? targetPixelHeight,
  }) {
    if (!isAvailable) {
      return Future.error(UnsupportedError('缺少墨模式图像处理接口 moyue_ink_quantize'));
    }
    // Serialize GPU decode + toByteData readbacks one image at a time.
    // Concurrent ui.Image.toByteData calls on Android Impeller can stall or
    // deadlock the raster thread and cause large transient RGBA memory spikes
    // when switching from text-only to illustrated mode.
    final completer = Completer<ui.Image?>();
    _serialTail = _serialTail.then((_) async {
      try {
        final result = await _processSerial(
          encodedBytes,
          dark: dark,
          maximumDimension: maximumDimension,
          targetPixelWidth: targetPixelWidth,
          targetPixelHeight: targetPixelHeight,
        );
        completer.complete(result);
      } on Object catch (error, stack) {
        completer.completeError(error, stack);
      }
      // Yield back to the event loop between images so UI input/frames stay live.
      await Future<void>.delayed(Duration.zero);
    });
    return completer.future;
  }

  static Future<ui.Image?> _processSerial(
    Uint8List encodedBytes, {
    required bool dark,
    required int maximumDimension,
    required int? targetPixelWidth,
    required int? targetPixelHeight,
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
      final frame = await codec.getNextFrame().timeout(_stepTimeout);
      source = frame.image;
      final byteData = await source
          .toByteData(format: ui.ImageByteFormat.rawRgba)
          .timeout(_stepTimeout);
      if (byteData == null) return null;
      final sourceWidth = source.width;
      final sourceHeight = source.height;
      // Release source GPU texture immediately before waiting on the worker.
      source.dispose();
      source = null;
      final transformed = await _InkPixelWorker.instance
          .transform(
            pixels: TransferableTypedData.fromList([
              byteData.buffer.asUint8List(
                byteData.offsetInBytes,
                byteData.lengthInBytes,
              ),
            ]),
            dark: dark,
            width: sourceWidth,
            height: sourceHeight,
          )
          .timeout(_stepTimeout);
      final rawBuffer = await ui.ImmutableBuffer.fromUint8List(transformed);
      try {
        final descriptor = ui.ImageDescriptor.raw(
          rawBuffer,
          width: sourceWidth,
          height: sourceHeight,
          rowBytes: sourceWidth * 4,
          pixelFormat: ui.PixelFormat.rgba8888,
        );
        try {
          final resultCodec = await descriptor.instantiateCodec();
          try {
            return (await resultCodec.getNextFrame().timeout(_stepTimeout))
                .image;
          } finally {
            resultCodec.dispose();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        rawBuffer.dispose();
      }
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

  ReceivePort? _receivePort;
  ReceivePort? _exitPort;
  final Map<int, Completer<Uint8List>> _requests = {};
  Future<void>? _startup;
  SendPort? _sendPort;
  int _nextRequest = 1;

  Future<Uint8List> transform({
    required TransferableTypedData pixels,
    required bool dark,
    required int width,
    required int height,
  }) async {
    try {
      await (_startup ??= _start());
    } on Object {
      _resetWorker();
      rethrow;
    }
    final port = _sendPort;
    if (port == null) {
      throw StateError('Ink image worker unavailable');
    }
    final id = _nextRequest++;
    final completer = Completer<Uint8List>();
    _requests[id] = completer;
    port.send([id, pixels, width, height, dark]);
    return completer.future.whenComplete(() => _requests.remove(id));
  }

  void _resetWorker() {
    _startup = null;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    _exitPort?.close();
    _exitPort = null;
    final pending = _requests.values.toList(growable: false);
    _requests.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Ink image worker terminated'));
      }
    }
  }

  Future<void> _start() async {
    final receivePort = ReceivePort();
    final exitPort = ReceivePort();
    _receivePort = receivePort;
    _exitPort = exitPort;
    final ready = Completer<void>();
    receivePort.listen((message) {
      if (message is SendPort) {
        _sendPort = message;
        if (!ready.isCompleted) ready.complete();
        return;
      }
      if (message is! List || message.length < 2) return;
      final id = message[0] as int;
      final completer = _requests.remove(id);
      if (completer == null || completer.isCompleted) return;
      final result = message[1];
      if (result is TransferableTypedData) {
        completer.complete(result.materialize().asUint8List());
      } else {
        completer.completeError(StateError('$result'));
      }
    });
    exitPort.listen((_) {
      if (!ready.isCompleted) {
        ready.completeError(StateError('Ink image worker exited early'));
      }
      _resetWorker();
    });
    await Isolate.spawn(
      _inkPixelWorkerMain,
      receivePort.sendPort,
      onExit: exitPort.sendPort,
      onError: exitPort.sendPort,
    );
    await ready.future;
  }
}

void _inkPixelWorkerMain(SendPort output) {
  final input = ReceivePort();
  output.send(input.sendPort);
  input.listen((message) {
    if (message is! List || message.length != 5) return;
    final id = message[0] as int;
    try {
      final result = ink.quantizeInkPixels(
        (message[1] as TransferableTypedData).materialize().asUint8List(),
        message[2] as int,
        message[3] as int,
        message[4] as bool,
      );
      output.send([id, result]);
    } on Object catch (error) {
      output.send([id, error.toString()]);
    }
  });
}
