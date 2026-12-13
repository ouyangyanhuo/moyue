import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/media3_player.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

/// Only the document store can supply a local path. Never pass arbitrary
/// file:, asset: or player-specific URIs from untrusted markup to the decoder.
class DocumentMediaPlayer extends StatefulWidget {
  const DocumentMediaPlayer({
    required this.kind,
    required this.sources,
    this.title,
    this.poster,
    this.loadMedia,
    this.loadResource,
    this.onInteraction,
    super.key,
  });

  final DocumentMediaKind kind;
  final List<String> sources;
  final String? title;
  final String? poster;
  final DocumentMediaLoader? loadMedia;
  final Future<Uint8List?> Function(String source)? loadResource;
  final VoidCallback? onInteraction;

  @override
  State<DocumentMediaPlayer> createState() => _DocumentMediaPlayerState();
}

enum _Status { idle, loading, ready, missing, failed }

class _DocumentMediaPlayerState extends State<DocumentMediaPlayer>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  static _DocumentMediaPlayerState? _active;
  static Future<void>? _closing;
  Player? _player;
  VideoController? _video;
  StreamSubscription<String>? _errors;
  int _generation = 0;
  _Status _status = _Status.idle;

  @override
  bool get wantKeepAlive => _active == this;

  @override
  void didUpdateWidget(DocumentMediaPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind ||
        !listEquals(oldWidget.sources, widget.sources)) {
      _release();
      _status = _Status.idle;
      updateKeepAlive();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_status == _Status.loading) {
        _stop();
      } else {
        unawaited(_player?.pause());
      }
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _release() {
    _generation++;
    if (_active == this) _active = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_errors?.cancel());
    _errors = null;
    final player = _player;
    _player = null;
    _video = null;
    if (player != null) {
      _closing = player
          .dispose()
          .catchError((Object error) {
            debugPrint('Media disposal failed: $error');
          })
          .whenComplete(() => _closing = null);
    }
  }

  void _stop([_Status status = _Status.idle]) {
    _release();
    setState(() => _status = status);
    updateKeepAlive();
  }

  Future<({Uri? uri, Uint8List? bytes, String? mime})?> _resolve(
    int generation,
  ) async {
    for (final raw in widget.sources) {
      if (generation != _generation) return null;
      final link = raw.trim();
      final uri = Uri.tryParse(link.startsWith('//') ? 'https:$link' : link);
      if (uri == null || link.isEmpty) continue;
      if (uri.isScheme('https') || uri.isScheme('http')) {
        if (uri.host.isNotEmpty) {
          return (uri: uri, bytes: null, mime: null);
        }
        continue;
      }
      final mime = documentMediaMimeType(uri);
      if (uri.hasScheme || uri.hasAuthority || mime == null) {
        continue;
      }
      final loader = widget.loadMedia;
      final Uint8List? bytes;
      if (loader != null) {
        final source = await loader(link);
        if (generation != _generation) return null;
        if (source?.path case final path?) {
          return (uri: Uri.file(path), bytes: null, mime: mime);
        }
        bytes = source?.bytes;
      } else {
        bytes = await widget.loadResource?.call(link);
      }
      if (generation == _generation && bytes != null && bytes.isNotEmpty) {
        return (uri: null, bytes: bytes, mime: mime);
      }
    }
    return null;
  }

  Future<void> _start() async {
    if (_active == this) return;
    _active?._stop();
    _active = this;
    WidgetsBinding.instance.addObserver(this);
    final generation = ++_generation;
    setState(() => _status = _Status.loading);
    updateKeepAlive();
    try {
      if (_closing != null) await _closing;
      if (generation != _generation) return;
      final media = await _resolve(generation);
      if (generation != _generation) return;
      if (media == null) {
        _stop(_Status.missing);
        return;
      }
      final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? Media3Player()
          : null;
      if (android == null) MediaKit.ensureInitialized();
      final player = _player = Player(
        platformPlayer: android,
        configuration: const PlayerConfiguration(
          bufferSize: 8 * 1024 * 1024,
          protocolWhitelist: ['file', 'http', 'https', 'tcp', 'tls', 'crypto'],
        ),
      );
      _errors = player.stream.error.listen((_) {
        if (generation == _generation) _stop(_Status.failed);
      });
      if (widget.kind == DocumentMediaKind.video) {
        _video = android?.attachVideo(player) ?? VideoController(player);
        setState(() {});
        await _video!.platform.future;
        if (generation != _generation) return;
      }
      if (android != null) {
        await android.openDocument(uri: media.uri, bytes: media.bytes);
      } else {
        final source = media.uri != null
            ? Media(media.uri.toString())
            : await Media.memory(media.bytes!, type: media.mime);
        if (generation != _generation) return;
        await player.open(source);
      }
      if (generation == _generation) setState(() => _status = _Status.ready);
    } on Object {
      if (generation == _generation) _stop(_Status.failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final video = widget.kind == DocumentMediaKind.video;
    final colors = Theme.of(context).colorScheme;
    final Widget content;
    if (_status == _Status.missing || widget.sources.isEmpty) {
      content = const MissingResourcePlaceholder();
    } else if (_status == _Status.failed) {
      content = Tooltip(
        message: context.l10n.retryOperation,
        child: TextButton.icon(
          onPressed: _start,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(context.l10n.mediaPlaybackFailed),
        ),
      );
    } else if (_video case final controller?) {
      final buttons = [
        const MaterialPositionIndicator(),
        const Spacer(),
        _SpeedButton(player: controller.player, video: true),
        const MaterialFullscreenButton(),
      ];
      content = MaterialVideoControlsTheme(
        normal: kDefaultMaterialVideoControlsThemeData.copyWith(
          bottomButtonBar: buttons,
        ),
        fullscreen: kDefaultMaterialVideoControlsThemeDataFullscreen.copyWith(
          bottomButtonBar: buttons,
        ),
        child: Video(controller: controller, controls: MaterialVideoControls),
      );
    } else if (_status == _Status.loading) {
      content = const Center(child: CircularProgressIndicator.adaptive());
    } else if (_player case final player?) {
      content = _AudioControls(player: player);
    } else {
      final title = widget.title?.trim();
      final label = video ? context.l10n.playVideo : context.l10n.playAudio;
      final poster = widget.poster;
      content = Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _start,
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              if (video &&
                  poster != null &&
                  poster.isNotEmpty &&
                  widget.loadResource != null)
                StableReaderImage(
                  cacheKey: poster,
                  loader: () => widget.loadResource!(poster),
                  fit: BoxFit.cover,
                  errorBuilder: (_) => const SizedBox.shrink(),
                ),
              if (video)
                const Center(
                  child: CircleAvatar(
                    radius: 25,
                    backgroundColor: Colors.black54,
                    child: Icon(
                      Icons.play_arrow_rounded,
                      size: 36,
                      color: Colors.white,
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(
                        Icons.play_circle_fill_rounded,
                        size: 36,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title == null || title.isEmpty ? label : title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.graphic_eq_rounded),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return SelectionContainer.disabled(
      child: Listener(
        onPointerUp: (_) => widget.onInteraction?.call(),
        child: Material(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: video
              ? AspectRatio(aspectRatio: 16 / 9, child: content)
              : SizedBox(width: double.infinity, height: 76, child: content),
        ),
      ),
    );
  }
}

class _SpeedButton extends StatelessWidget {
  const _SpeedButton({required this.player, this.video = false});
  final Player player;
  final bool video;

  @override
  Widget build(BuildContext context) => PopupMenuButton<double>(
    tooltip: context.l10n.playbackSpeed,
    onSelected: player.setRate,
    itemBuilder: (_) => [
      for (final rate in const [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
        CheckedPopupMenuItem(
          value: rate,
          checked: player.state.rate == rate,
          child: Text('$rate×'),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: StreamBuilder<double>(
        stream: player.stream.rate,
        builder: (_, value) => Text(
          '${value.data ?? player.state.rate}×',
          style: TextStyle(color: video ? Colors.white : null, fontSize: 13),
        ),
      ),
    ),
  );
}

class _AudioControls extends StatefulWidget {
  const _AudioControls({required this.player});
  final Player player;
  @override
  State<_AudioControls> createState() => _AudioControlsState();
}

class _AudioControlsState extends State<_AudioControls> {
  double? _drag;

  String _time(Duration value) =>
      '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    return Row(
      children: [
        StreamBuilder<bool>(
          stream: player.stream.playing,
          builder: (_, snapshot) {
            final playing = snapshot.data ?? player.state.playing;
            return IconButton(
              tooltip: playing
                  ? context.l10n.pauseMedia
                  : context.l10n.playAudio,
              onPressed: player.playOrPause,
              icon: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
            );
          },
        ),
        Expanded(
          child: StreamBuilder<Duration>(
            stream: player.stream.position,
            builder: (_, snapshot) {
              final duration = player.state.duration;
              final max = duration.inMilliseconds.toDouble();
              final value =
                  _drag ??
                  (snapshot.data ?? player.state.position).inMilliseconds
                      .toDouble();
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Slider(
                    value: value.clamp(0.0, max),
                    max: max,
                    onChanged: max <= 0
                        ? null
                        : (v) => setState(() => _drag = v),
                    onChangeEnd: (v) {
                      setState(() => _drag = null);
                      unawaited(player.seek(Duration(milliseconds: v.round())));
                    },
                  ),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${_time(Duration(milliseconds: value.round()))} / ${_time(duration)}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        _SpeedButton(player: player),
      ],
    );
  }
}
