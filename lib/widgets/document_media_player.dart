import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/media3_player.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

const List<double> _playbackRates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

/// Only the document store can supply a local path. Never pass arbitrary
/// file:, asset: or player-specific URIs from untrusted markup to the decoder.
class DocumentMediaPlayer extends StatefulWidget {
  const DocumentMediaPlayer({
    required this.kind,
    required this.sources,
    this.title,
    this.artist,
    this.poster,
    this.loadMedia,
    this.loadResource,
    this.onInteraction,
    super.key,
  });

  final DocumentMediaKind kind;
  final List<String> sources;
  final String? title;
  final String? artist;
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
    // Audio continues playing in the background via Android's Media3
    // MediaSessionService so lock-screen controls and media islands stay live.
    if (widget.kind != DocumentMediaKind.video) return;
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

  String _resolveMediaTitle(BuildContext context) {
    final explicit = widget.title?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    for (final raw in widget.sources) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final uri = Uri.tryParse(
        trimmed.startsWith('//') ? 'https:$trimmed' : trimmed,
      );
      final segment = uri?.pathSegments.reversed.firstWhere(
        (s) => s.trim().isNotEmpty,
        orElse: () => '',
      );
      if (segment != null && segment.isNotEmpty) {
        String decoded;
        try {
          decoded = Uri.decodeComponent(segment).trim();
        } catch (_) {
          decoded = segment.trim();
        }
        final dot = decoded.lastIndexOf('.');
        final stem = dot > 0 ? decoded.substring(0, dot).trim() : decoded;
        if (stem.isNotEmpty) return stem;
      }
    }
    return widget.kind == DocumentMediaKind.video
        ? context.l10n.playVideo
        : context.l10n.audioLabel;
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
    final resolvedTitle = _resolveMediaTitle(context);
    final explicitArtist = widget.artist?.trim();
    final resolvedArtist = explicitArtist != null && explicitArtist.isNotEmpty
        ? explicitArtist
        : context.l10n.appName;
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
        await android.openDocument(
          uri: media.uri,
          bytes: media.bytes,
          title: resolvedTitle,
          artist: resolvedArtist,
        );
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
    if (!video) {
      return SelectionContainer.disabled(
        child: Listener(
          onPointerUp: (_) => widget.onInteraction?.call(),
          child: _AudioCard(
            status: widget.sources.isEmpty ? _Status.missing : _status,
            title: _resolveMediaTitle(context),
            player: _player,
            onStart: _start,
          ),
        ),
      );
    }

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
    } else {
      final label = context.l10n.playVideo;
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
              if (poster != null &&
                  poster.isNotEmpty &&
                  widget.loadResource != null)
                StableReaderImage(
                  cacheKey: poster,
                  loader: () => widget.loadResource!(poster),
                  fit: BoxFit.cover,
                  errorBuilder: (_) => const SizedBox.shrink(),
                ),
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
          child: AspectRatio(aspectRatio: 16 / 9, child: content),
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
      for (final rate in _playbackRates)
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

class _AudioCard extends StatefulWidget {
  const _AudioCard({
    required this.status,
    required this.title,
    required this.player,
    required this.onStart,
  });

  final _Status status;
  final String title;
  final Player? player;
  final VoidCallback onStart;

  @override
  State<_AudioCard> createState() => _AudioCardState();
}

class _AudioCardState extends State<_AudioCard> {
  static const double _cardHeight = 96;

  double? _dragMs;
  bool _buttonPressed = false;
  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  double _rate = 1.0;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _attachPlayer(widget.player);
  }

  @override
  void didUpdateWidget(_AudioCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      _detachPlayer();
      _attachPlayer(widget.player);
    }
  }

  @override
  void dispose() {
    _detachPlayer();
    super.dispose();
  }

  void _attachPlayer(Player? player) {
    _dragMs = null;
    if (player == null) {
      _playing = false;
      _buffering = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _buffer = Duration.zero;
      _rate = 1.0;
      return;
    }
    final state = player.state;
    _playing = state.playing;
    _buffering = state.buffering;
    _position = state.position;
    _duration = state.duration;
    _buffer = state.buffer;
    _rate = state.rate;

    _subs.addAll([
      player.stream.playing.listen((value) {
        if (mounted && _playing != value) setState(() => _playing = value);
      }),
      player.stream.buffering.listen((value) {
        if (mounted && _buffering != value) setState(() => _buffering = value);
      }),
      player.stream.position.listen((value) {
        if (mounted && _position != value) setState(() => _position = value);
      }),
      player.stream.duration.listen((value) {
        if (mounted && _duration != value) setState(() => _duration = value);
      }),
      player.stream.buffer.listen((value) {
        if (mounted && _buffer != value) setState(() => _buffer = value);
      }),
      player.stream.rate.listen((value) {
        if (mounted && _rate != value) setState(() => _rate = value);
      }),
    ]);
  }

  void _detachPlayer() {
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
  }

  String _formatTime(Duration value) {
    final totalSeconds = math.max(0, value.inSeconds);
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  String _formatRate(double rate) {
    if (rate == rate.roundToDouble()) return '${rate.toStringAsFixed(1)}×';
    final s = rate.toStringAsFixed(2);
    return '${s.endsWith('0') ? s.substring(0, s.length - 1) : s}×';
  }

  Future<void> _openSpeedSheet() async {
    final player = widget.player;
    if (player == null) return;
    final selected = await showMoyueActionMenu<double>(
      context: context,
      title: context.l10n.playbackSpeed,
      enableDrag: true,
      actions: [
        for (final rate in _playbackRates)
          MoyueMenuAction<double>(
            value: rate,
            label: _formatRate(rate),
            icon: (_rate - rate).abs() < 0.01
                ? Icons.check_rounded
                : Icons.speed_rounded,
          ),
      ],
    );
    if (selected != null && mounted && widget.player == player) {
      await player.setRate(selected);
    }
  }

  void _handlePrimaryTap() {
    switch (widget.status) {
      case _Status.idle:
      case _Status.failed:
        widget.onStart();
      case _Status.ready:
        unawaited(widget.player?.playOrPause());
      case _Status.loading:
      case _Status.missing:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final radius = inkMode ? 4.0 : 16.0;

    final cardBg = inkMode
        ? colors.surface
        : dark
        ? colors.surfaceContainer.withValues(alpha: 0.84)
        : colors.surfaceContainerLowest.withValues(alpha: 0.90);
    final borderColor = inkMode
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: dark ? 0.11 : 0.08);
    final boxShadow = inkMode
        ? null
        : [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.24 : 0.05),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ];

    if (widget.status == _Status.missing) {
      return Container(
        width: double.infinity,
        height: _cardHeight,
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: borderColor),
          boxShadow: boxShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: const MissingResourcePlaceholder(),
      );
    }

    final isActive = widget.status == _Status.ready && widget.player != null;
    final isLoading = widget.status == _Status.loading;
    final isFailed = widget.status == _Status.failed;
    final isIdle = widget.status == _Status.idle;
    final l10n = context.l10n;

    final (String subtitleKey, String subtitleText) = switch (widget.status) {
      _Status.idle => ('idle', l10n.audioLabel),
      _Status.loading => ('loading', l10n.audioBuffering),
      _Status.failed => ('failed', l10n.audioFailedTapToRetry),
      _Status.ready when _buffering => ('buffering', l10n.audioBuffering),
      _Status.ready when _playing => ('playing', l10n.audioPlaying),
      _Status.ready => ('paused', l10n.audioPaused),
      _Status.missing => ('missing', l10n.audioLabel),
    };

    final iconDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 280),
    );
    final textDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 240),
    );
    final pressDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 140),
    );
    final slotDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 260),
    );

    final btnBg = colors.onSurface;
    final btnFg = colors.surface;
    final mutedFg = colors.onSurfaceVariant;

    final maxMs = _duration.inMilliseconds.toDouble();
    final currentMs = (_dragMs ?? _position.inMilliseconds.toDouble()).clamp(
      0.0,
      maxMs > 0 ? maxMs : 0.0,
    );
    final playedRatio = isActive && maxMs > 0
        ? (currentMs / maxMs).clamp(0.0, 1.0)
        : 0.0;
    final bufferedRatio = isActive && maxMs > 0
        ? (_buffer.inMilliseconds / maxMs).clamp(0.0, 1.0)
        : 0.0;

    final (String rightTimeKey, String rightTimeText) = isIdle
        ? ('hint', l10n.audioTapToPlay)
        : isActive && maxMs > 0
        ? ('dur', _formatTime(_duration))
        : ('dash', '—');

    final buttonTooltip = isFailed
        ? l10n.retryOperation
        : isActive && _playing
        ? l10n.pauseMedia
        : l10n.playAudio;

    final Widget cardBody = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: _cardHeight),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor),
        boxShadow: boxShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: buttonTooltip,
                child: Tooltip(
                  message: buttonTooltip,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) {
                      if (!_buttonPressed) {
                        setState(() => _buttonPressed = true);
                      }
                    },
                    onTapUp: (_) {
                      if (_buttonPressed) {
                        setState(() => _buttonPressed = false);
                      }
                    },
                    onTapCancel: () {
                      if (_buttonPressed) {
                        setState(() => _buttonPressed = false);
                      }
                    },
                    onTap: _handlePrimaryTap,
                    child: AnimatedScale(
                      scale: _buttonPressed ? 0.91 : 1.0,
                      duration: pressDuration,
                      curve: Curves.easeOutCubic,
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: btnBg,
                          borderRadius: BorderRadius.circular(
                            inkMode ? 4.0 : 999.0,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: AnimatedSwitcher(
                          duration: iconDuration,
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) {
                            if (iconDuration == Duration.zero) return child;
                            final isPause =
                                child.key == const ValueKey('pause');
                            final turnBegin = isPause ? -0.08 : 0.08;
                            return FadeTransition(
                              opacity: animation,
                              child: ScaleTransition(
                                scale: Tween<double>(
                                  begin: 0.55,
                                  end: 1.0,
                                ).animate(animation),
                                child: RotationTransition(
                                  turns: Tween<double>(
                                    begin: turnBegin,
                                    end: 0.0,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                            );
                          },
                          child: isLoading
                              ? SizedBox(
                                  key: const ValueKey('loading'),
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: btnFg,
                                  ),
                                )
                              : isFailed
                              ? Icon(
                                  Icons.refresh_rounded,
                                  key: const ValueKey('retry'),
                                  size: 20,
                                  color: btnFg,
                                )
                              : isActive && _playing
                              ? Icon(
                                  Icons.pause_rounded,
                                  key: const ValueKey('pause'),
                                  size: 22,
                                  color: btnFg,
                                )
                              : Icon(
                                  Icons.play_arrow_rounded,
                                  key: const ValueKey('play'),
                                  size: 24,
                                  color: btnFg,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    ClipRect(
                      child: AnimatedSwitcher(
                        duration: textDuration,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                ...previousChildren,
                                ?currentChild,
                              ],
                            ),
                        transitionBuilder: (child, animation) {
                          if (textDuration == Duration.zero) return child;
                          final slide = Tween<Offset>(
                            begin: const Offset(0, 0.35),
                            end: Offset.zero,
                          ).animate(animation);
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: slide,
                              child: child,
                            ),
                          );
                        },
                        child: Text(
                          subtitleText,
                          key: ValueKey(subtitleKey),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11.5,
                            height: 1.3,
                            color: isFailed ? colors.error : mutedFg,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 54,
                height: 28,
                child: Stack(
                  alignment: Alignment.centerRight,
                  children: [
                    IgnorePointer(
                      ignoring: isActive,
                      child: AnimatedOpacity(
                        opacity: isActive ? 0.0 : 0.62,
                        duration: slotDuration,
                        curve: Curves.easeOutCubic,
                        child: AnimatedScale(
                          scale: isActive ? 0.75 : 1.0,
                          duration: slotDuration,
                          curve: Curves.easeOutCubic,
                          child: Icon(
                            Icons.graphic_eq_rounded,
                            size: 19,
                            color: mutedFg,
                          ),
                        ),
                      ),
                    ),
                    IgnorePointer(
                      ignoring: !isActive,
                      child: AnimatedOpacity(
                        opacity: isActive ? 1.0 : 0.0,
                        duration: slotDuration,
                        curve: Curves.easeOutCubic,
                        child: AnimatedScale(
                          scale: isActive ? 1.0 : 0.82,
                          duration: slotDuration,
                          curve: Curves.easeOutCubic,
                          child: _AudioSpeedChip(
                            label: _formatRate(_rate),
                            tooltip: l10n.playbackSpeed,
                            inkMode: inkMode,
                            onTap: _openSpeedSheet,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _AudioScrubBar(
                active: isActive,
                canSeek: isActive && maxMs > 0,
                playedRatio: playedRatio,
                bufferedRatio: bufferedRatio,
                dragging: _dragMs != null,
                inkMode: inkMode,
                onSeekFraction: (fraction) {
                  if (maxMs <= 0) return;
                  final target = (fraction.clamp(0.0, 1.0) * maxMs).round();
                  setState(() => _dragMs = null);
                  unawaited(
                    widget.player?.seek(Duration(milliseconds: target)),
                  );
                },
                onDragFraction: (fraction) {
                  if (maxMs <= 0) return;
                  setState(() => _dragMs = fraction.clamp(0.0, 1.0) * maxMs);
                },
                onDragEnd: () {
                  final target = _dragMs;
                  setState(() => _dragMs = null);
                  if (target != null) {
                    unawaited(
                      widget.player?.seek(
                        Duration(milliseconds: target.round()),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 1),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isActive
                        ? _formatTime(
                            Duration(milliseconds: currentMs.round()),
                          )
                        : '0:00',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      height: 1.25,
                      color: mutedFg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  ClipRect(
                    child: AnimatedSwitcher(
                      duration: textDuration,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (currentChild, previousChildren) =>
                          Stack(
                            alignment: Alignment.centerRight,
                            children: [
                              ...previousChildren,
                              ?currentChild,
                            ],
                          ),
                      transitionBuilder: (child, animation) {
                        if (textDuration == Duration.zero) return child;
                        return FadeTransition(
                          opacity: animation,
                          child: child,
                        );
                      },
                      child: Text(
                        rightTimeText,
                        key: ValueKey(rightTimeKey),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          height: 1.25,
                          color: mutedFg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    if (isIdle || isFailed) {
      return Semantics(
        button: true,
        label: buttonTooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onStart,
          child: cardBody,
        ),
      );
    }
    return cardBody;
  }
}

class _AudioSpeedChip extends StatelessWidget {
  const _AudioSpeedChip({
    required this.label,
    required this.tooltip,
    required this.inkMode,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: inkMode
            ? colors.surface
            : colors.onSurface.withValues(alpha: dark ? 0.08 : 0.055),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(inkMode ? 4 : 999),
          side: BorderSide(
            color: inkMode
                ? colors.onSurface
                : colors.onSurface.withValues(alpha: dark ? 0.14 : 0.10),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: colors.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AudioScrubBar extends StatelessWidget {
  const _AudioScrubBar({
    required this.active,
    required this.canSeek,
    required this.playedRatio,
    required this.bufferedRatio,
    required this.dragging,
    required this.inkMode,
    required this.onSeekFraction,
    required this.onDragFraction,
    required this.onDragEnd,
  });

  final bool active;
  final bool canSeek;
  final double playedRatio;
  final double bufferedRatio;
  final bool dragging;
  final bool inkMode;
  final ValueChanged<double> onSeekFraction;
  final ValueChanged<double> onDragFraction;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    final trackBg = colors.onSurface.withValues(
      alpha: inkMode ? 0.18 : (dark ? 0.14 : 0.10),
    );
    final bufColor = colors.onSurface.withValues(
      alpha: inkMode ? 0.35 : (dark ? 0.28 : 0.22),
    );
    final fillColor = colors.onSurface;

    final fillDuration = dragging
        ? Duration.zero
        : MoyueMotion.duration(context, const Duration(milliseconds: 200));
    final thumbDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 280),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final double playedWidth = (width * playedRatio).clamp(0.0, width).toDouble();
        final double bufferedWidth = (width * bufferedRatio).clamp(0.0, width).toDouble();
        const thumbSize = 12.0;
        final double thumbLeft = (playedWidth - thumbSize / 2)
            .clamp(0.0, math.max(0.0, width - thumbSize))
            .toDouble();

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: canSeek && width > 0
              ? (details) =>
                    onSeekFraction(details.localPosition.dx / width)
              : null,
          onHorizontalDragStart: canSeek && width > 0
              ? (details) =>
                    onDragFraction(details.localPosition.dx / width)
              : null,
          onHorizontalDragUpdate: canSeek && width > 0
              ? (details) =>
                    onDragFraction(details.localPosition.dx / width)
              : null,
          onHorizontalDragEnd: canSeek ? (_) => onDragEnd() : null,
          onHorizontalDragCancel: canSeek ? onDragEnd : null,
          child: SizedBox(
            height: 16,
            width: width,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    width: width,
                    height: 4,
                    color: trackBg,
                    child: Stack(
                      children: [
                        AnimatedContainer(
                          duration: fillDuration,
                          curve: Curves.easeOutCubic,
                          width: bufferedWidth,
                          height: 4,
                          color: bufColor,
                        ),
                        AnimatedContainer(
                          duration: fillDuration,
                          curve: Curves.easeOutCubic,
                          width: playedWidth,
                          height: 4,
                          color: fillColor,
                        ),
                      ],
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: fillDuration,
                  curve: Curves.easeOutCubic,
                  left: thumbLeft,
                  top: (16 - thumbSize) / 2,
                  child: AnimatedOpacity(
                    opacity: active ? 1.0 : 0.0,
                    duration: thumbDuration,
                    curve: Curves.easeOut,
                    child: AnimatedScale(
                      scale: !active ? 0.0 : (dragging ? 1.18 : 1.0),
                      duration: thumbDuration,
                      curve: active && !dragging
                          ? Curves.easeOutBack
                          : Curves.easeOutCubic,
                      child: Container(
                        width: thumbSize,
                        height: thumbSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: fillColor,
                          boxShadow: inkMode
                              ? null
                              : const [
                                  BoxShadow(
                                    color: Color(0x38000000),
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
