import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// ExoPlayer owns decoding. Expose its state through the same interface the
/// audio bar and the inline/fullscreen Material video controls already use.
class Media3Player extends PlatformPlayer {
  Media3Player() : super(configuration: const PlayerConfiguration());

  static const _channel = MethodChannel('com.moyue.application/media3');
  static int _nextId = 0;
  static Media3Player? _current;

  static Future<Uint8List?> extractVideoThumbnail({
    Uri? uri,
    Uint8List? bytes,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail', {
        if (uri != null) 'uri': uri.toString(),
        'bytes': ?bytes,
      });
    } on Object {
      return null;
    }
  }
  final _id = ++_nextId;
  bool _closed = false;
  _Media3Texture? _output;

  VideoController attachVideo(Player player) =>
      _output ??= _Media3Texture(player);

  Future<void> openDocument({
    Uri? uri,
    Uint8List? bytes,
    String? title,
    String? artist,
  }) async {
    if (_closed) return;
    _current = this;
    _channel.setMethodCallHandler(_onEvent);
    state = state.copyWith(buffering: true);
    bufferingController.add(true);
    await _channel.invokeMethod<void>('open', {
      'id': _id,
      'video': _output != null,
      if (uri != null) 'uri': uri.toString(),
      'bytes': ?bytes,
      if (title != null && title.isNotEmpty) 'title': title,
      if (artist != null && artist.isNotEmpty) 'artist': artist,
    });
    if (!completer.isCompleted) completer.complete();
  }

  Future<void> _onEvent(MethodCall call) async {
    final event = call.arguments as Map;
    if (_closed || event['id'] != _id) return;
    switch (call.method) {
      case 'video':
        final width = event['width'] as int;
        final height = event['height'] as int;
        _output?.id.value = event['texture'] as int;
        _output?.rect.value = Rect.fromLTWH(
          0,
          0,
          width.toDouble(),
          height.toDouble(),
        );
        state = state.copyWith(width: width, height: height);
        widthController.add(width);
        heightController.add(height);
      case 'frame':
        _output?.firstFrame();
      case 'progress':
        final previous = state;
        state = state.copyWith(
          position: Duration(milliseconds: event['position'] as int),
          buffer: Duration(milliseconds: event['buffer'] as int),
        );
        if (previous.position != state.position) {
          positionController.add(state.position);
        }
        if (previous.buffer != state.buffer) bufferController.add(state.buffer);
      case 'state':
        final old = state;
        state = old.copyWith(
          playing: event['playing'] as bool,
          completed: event['completed'] as bool,
          buffering: event['buffering'] as bool,
          position: Duration(milliseconds: event['position'] as int),
          duration: Duration(milliseconds: event['duration'] as int),
          buffer: Duration(milliseconds: event['buffer'] as int),
          rate: (event['rate'] as num).toDouble(),
        );
        if (old.playing != state.playing) playingController.add(state.playing);
        if (old.completed != state.completed) {
          completedController.add(state.completed);
        }
        if (old.buffering != state.buffering) {
          bufferingController.add(state.buffering);
        }
        if (old.rate != state.rate) rateController.add(state.rate);
        if (old.buffer != state.buffer) bufferController.add(state.buffer);
        if (old.duration != state.duration) {
          durationController.add(state.duration);
        }
        if (old.position != state.position || old.duration != state.duration) {
          positionController.add(state.position);
        }
      case 'error':
        errorController.add(event['code'] as String);
    }
  }

  Future<void> _send(String method, [num? value]) async {
    if (_closed) return;
    try {
      await _channel.invokeMethod<void>(method, {'id': _id, 'value': ?value});
    } on PlatformException catch (e) {
      if (!_closed) errorController.add(e.code);
    }
  }

  @override
  Future<void> play() => _send('play');
  @override
  Future<void> pause() => _send('pause');
  @override
  Future<void> playOrPause() => _send('toggle');
  @override
  Future<void> seek(Duration duration) =>
      _send('seek', duration.inMilliseconds);
  @override
  Future<void> setRate(double rate) => _send('rate', rate);
  @override
  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 100.0).toDouble();
    state = state.copyWith(volume: clamped);
    volumeController.add(clamped);
    await _send('volume', clamped);
  }
  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    if (_current == this) {
      _current = null;
      _channel.setMethodCallHandler(null);
    }
    try {
      await _channel.invokeMethod<void>('dispose', {'id': _id});
    } finally {
      _output?.dispose();
      await super.dispose();
    }
  }
}

/// Both video views reference one Flutter texture, including during fullscreen
/// transitions. The Android SurfaceProducer follows the decoded frame size.
class _Media3Texture extends PlatformVideoController
    implements VideoController {
  _Media3Texture(Player owner)
    : super(owner, const VideoControllerConfiguration()) {
    platform.complete(this);
    notifier.value = this;
  }

  @override
  final platform = Completer<PlatformVideoController>();
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  void firstFrame() {
    if (!waitUntilFirstFrameRenderedCompleter.isCompleted) {
      waitUntilFirstFrameRenderedCompleter.complete();
    }
  }

  @override
  Future<void> setSize({int? width, int? height}) async {}

  @override
  void dispose() {
    notifier.dispose();
    super.dispose();
  }
}
