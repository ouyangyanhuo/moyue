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

  static const Duration _stepTimeout = Duration(seconds: 4);
  static Future<void> _serialTail = Future<void>.value();

  static Future<ui.Image?> process(
    Uint8List encodedBytes, {
    required bool dark,
    int maximumDimension = 1280,
    int? targetPixelWidth,
    int? targetPixelHeight,
  }) {
    // Serialize GPU decode + toByteData readbacks one image at a time.
    // Concurrent ui.Image.toByteData calls on Android Impeller can stall or
    // deadlock the raster thread and cause large transient RGBA memory spikes
    // when switching from text-only to illustrated mode.
    final completer = Completer<ui.Image?>();
    final previous = _serialTail;
    final next = previous.catchError((Object _) {}).then((_) async {
      try {
        final result = await _processSerial(
          encodedBytes,
          dark: dark,
          maximumDimension: maximumDimension,
          targetPixelWidth: targetPixelWidth,
          targetPixelHeight: targetPixelHeight,
        );
        if (!completer.isCompleted) completer.complete(result);
      } on Object {
        if (!completer.isCompleted) completer.complete(null);
      }
      // Yield back to the event loop between images so UI input/frames stay live.
      await Future<void>.delayed(Duration.zero);
    });
    _serialTail = next;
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
    port.send([id, pixels, dark, width]);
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
        completer.completeError(StateError('Ink image worker failed'));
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

double _boostedLuma(Uint8List pixels, int byteOffset, bool dark) {
  final raw =
      (pixels[byteOffset] * 0.2126 +
          pixels[byteOffset + 1] * 0.7152 +
          pixels[byteOffset + 2] * 0.0722) /
      255.0;
  // Gentle S-curve contrast lift for crisp e-ink print separation.
  final centered = 2.0 * raw - 1.0;
  final boosted = (raw + 0.14 * (raw - 0.5) * (1.0 - centered * centered))
      .clamp(0.0, 1.0);
  return (dark ? 1.0 - boosted : boosted) * 255.0;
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
  final dark = payload.dark;
  // Two-row rolling buffer: mathematically identical to full-frame Floyd-
  // Steinberg error diffusion while cutting scratch RAM from ~6.5MB to ~10KB.
  var currRow = Float32List(width);
  var nextRow = Float32List(width);
  for (var x = 0; x < width; x++) {
    currRow[x] = _boostedLuma(pixels, x * 4, dark);
  }

  const step = 255.0 / 15.0;
  for (var y = 0; y < height; y++) {
    final hasNextRow = y + 1 < height;
    if (hasNextRow) {
      final nextByteBase = (y + 1) * width * 4;
      for (var x = 0; x < width; x++) {
        nextRow[x] = _boostedLuma(pixels, nextByteBase + x * 4, dark);
      }
    }
    final rowByteBase = y * width * 4;
    for (var x = 0; x < width; x++) {
      final oldVal = currRow[x].clamp(0.0, 255.0);
      final level = (oldVal / step).round().clamp(0, 15);
      final newVal = level * step;
      final err = oldVal - newVal;

      if (x + 1 < width) currRow[x + 1] += err * (7.0 / 16.0);
      if (hasNextRow) {
        if (x > 0) nextRow[x - 1] += err * (3.0 / 16.0);
        nextRow[x] += err * (5.0 / 16.0);
        if (x + 1 < width) nextRow[x + 1] += err * (1.0 / 16.0);
      }

      final color = ramp[level];
      final offset = rowByteBase + x * 4;
      pixels[offset] = (color >> 16) & 0xFF;
      pixels[offset + 1] = (color >> 8) & 0xFF;
      pixels[offset + 2] = color & 0xFF;
    }
    if (hasNextRow) {
      final swap = currRow;
      currRow = nextRow;
      nextRow = swap;
    }
  }
  return pixels;
}
