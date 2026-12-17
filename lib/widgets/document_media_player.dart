import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/media3_player.dart';
import 'package:moyue_application/widgets/floating_media_overlay.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

const List<double> _playbackRates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

String _formatMediaTime(Duration value) {
  final totalSeconds = math.max(0, value.inSeconds);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

String _formatPlaybackRate(double rate) {
  if (rate == rate.roundToDouble()) return '${rate.toStringAsFixed(1)}×';
  final s = rate.toStringAsFixed(2);
  return '${s.endsWith('0') ? s.substring(0, s.length - 1) : s}×';
}

Future<double?> _showPlaybackSpeedSheet(
  BuildContext context, {
  required double currentRate,
}) {
  var initialIndex = 0;
  var bestDiff = double.infinity;
  for (var i = 0; i < _playbackRates.length; i++) {
    final diff = (_playbackRates[i] - currentRate).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      initialIndex = i;
    }
  }
  return showModalBottomSheet<double>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: moyueSheetAnimationStyle(context),
    builder: (_) => _PlaybackSpeedWheelSheet(initialIndex: initialIndex),
  );
}

class _PlaybackSpeedWheelSheet extends StatefulWidget {
  const _PlaybackSpeedWheelSheet({required this.initialIndex});

  final int initialIndex;

  @override
  State<_PlaybackSpeedWheelSheet> createState() =>
      _PlaybackSpeedWheelSheetState();
}

class _PlaybackSpeedWheelSheetState extends State<_PlaybackSpeedWheelSheet> {
  late final FixedExtentScrollController _controller;
  late final ValueNotifier<int> _selectedIndex;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialIndex.clamp(0, _playbackRates.length - 1);
    _controller = FixedExtentScrollController(initialItem: initial);
    _selectedIndex = ValueNotifier(initial);
  }

  @override
  void dispose() {
    _selectedIndex.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final jumpDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 200),
    );

    return SizedBox(
      height: 360,
      child: Column(
        children: [
          Text(context.l10n.playbackSpeed, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Expanded(
            child: ListWheelScrollView.useDelegate(
              key: const ValueKey('playback-speed-wheel'),
              controller: _controller,
              itemExtent: 56,
              physics: const FixedExtentScrollPhysics(),
              diameterRatio: 1.55,
              onSelectedItemChanged: (index) {
                if (_selectedIndex.value != index) {
                  HapticFeedback.selectionClick();
                  _selectedIndex.value = index;
                }
              },
              childDelegate: ListWheelChildBuilderDelegate(
                childCount: _playbackRates.length,
                builder: (context, index) => ValueListenableBuilder<int>(
                  valueListenable: _selectedIndex,
                  builder: (_, current, _) {
                    final selected = current == index;
                    final label = _formatPlaybackRate(_playbackRates[index]);
                    return Center(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: selected
                            ? null
                            : () {
                                if (jumpDuration == Duration.zero) {
                                  _controller.jumpToItem(index);
                                } else {
                                  unawaited(
                                    _controller.animateToItem(
                                      index,
                                      duration: jumpDuration,
                                      curve: Curves.easeOutCubic,
                                    ),
                                  );
                                }
                              },
                        child: Semantics(
                          selected: selected,
                          child: Container(
                            width: 216,
                            height: 46,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: selected
                                ? BoxDecoration(
                                    color: inkMode
                                        ? colors.surface
                                        : colors.secondaryContainer,
                                    borderRadius: BorderRadius.circular(
                                      inkMode ? 4 : 18,
                                    ),
                                    border: inkMode
                                        ? Border.all(color: colors.onSurface)
                                        : null,
                                  )
                                : null,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          color: selected
                                              ? (inkMode
                                                    ? colors.onSurface
                                                    : colors
                                                          .onSecondaryContainer)
                                              : colors.onSurfaceVariant
                                                    .withValues(alpha: 0.44),
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ),
                                if (selected) ...[
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.check_rounded,
                                    size: 18,
                                    color: inkMode
                                        ? colors.onSurface
                                        : colors.onSecondaryContainer,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  _playbackRates[_controller.selectedItem],
                ),
                child: Text(context.l10n.apply),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

LiquidGlassSettings _videoGlassSettings(BuildContext context) {
  final opacity = DisplayPreferencesScope.glassOpacityOf(context);
  return moyueGlassSettings(context).copyWith(
    glassColor: const Color(0xFF1A1917).withValues(
      alpha: (opacity * 0.50 + 0.22).clamp(0.24, 0.56),
    ),
    shadowElevation: 0,
    shadow: const [],
    platformViewFallbackColor: Colors.black,
  );
}

/// Only the document store can supply a local path. Never pass arbitrary
/// file:, asset: or player-specific URIs from untrusted markup to the decoder.
class DocumentMediaPlayer extends StatefulWidget {
  const DocumentMediaPlayer({
    required this.kind,
    required this.sources,
    this.instanceKey,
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
  final String? instanceKey;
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
  static final Map<String, Uint8List> _videoThumbnailCache = {};
  static const int _maxThumbnailCacheEntries = 24;

  final Object _fallbackInstanceId = Object();
  Player? _player;
  VideoController? _video;
  StreamSubscription<String>? _errors;
  MoyueFloatingMediaController? _host;
  ScrollPosition? _scrollPosition;
  int _generation = 0;
  int _thumbnailGeneration = 0;
  Uint8List? _thumbnailBytes;
  _Status _status = _Status.idle;

  String get _mediaKey =>
      '${widget.instanceKey ?? identityHashCode(_fallbackInstanceId)}|${widget.kind.name}|${widget.sources.join('|')}|${widget.title ?? ''}';

  @override
  bool get wantKeepAlive => _active == this;

  @override
  void initState() {
    super.initState();
    _scheduleVideoThumbnail();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextHost = MoyueFloatingMediaScope.maybeOf(context);
    if (_host != nextHost) {
      _host?.removeListener(_onHostChanged);
      _host?.detachInline(_mediaKey, context);
      _host = nextHost;
      _host?.addListener(_onHostChanged);
      _tryReattachFromHost();
    }
    final nextScroll = Scrollable.maybeOf(context)?.position;
    if (_scrollPosition != nextScroll) {
      _scrollPosition?.removeListener(_updateInlineVisibility);
      _scrollPosition = nextScroll;
      _scrollPosition?.addListener(_updateInlineVisibility);
    }
  }

  void _tryReattachFromHost() {
    final host = _host;
    if (host == null) return;
    final existing = host.attachInline(
      _mediaKey,
      inlineContext: context,
      onClosed: _handleHostClosed,
    );
    if (existing != null) {
      _player = existing.player;
      _video = existing.videoController;
      _status = _Status.ready;
      _active = this;
      updateKeepAlive();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _updateInlineVisibility(),
      );
    }
  }

  void _onHostChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _handleHostClosed() {
    if (!mounted) return;
    _generation++;
    if (_active == this) _active = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_errors?.cancel());
    _errors = null;
    _player = null;
    _video = null;
    setState(() => _status = _Status.idle);
    updateKeepAlive();
  }

  void _updateInlineVisibility() {
    if (!mounted) return;
    final host = _host;
    if (host == null || !host.isSessionKey(_mediaKey)) return;
    // Keep inlineVisible untouched when a fullscreen route sits above us.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final height = renderObject.size.height;
    if (height <= 0) return;
    final top = renderObject.localToGlobal(Offset.zero).dy;
    final bottom = top + height;
    final media = MediaQuery.of(context);
    final visibleTop = media.padding.top + 8;
    final visibleBottom = media.size.height - media.padding.bottom - 8;
    final overlap =
        (math.min(bottom, visibleBottom) - math.max(top, visibleTop)).clamp(
          0.0,
          height,
        );
    if (host.inlineVisible) {
      if (overlap <= height * 0.08) {
        host.setInlineVisible(_mediaKey, false);
      }
    } else {
      if (overlap >= height * 0.30) {
        host.setInlineVisible(_mediaKey, true);
      }
    }
  }

  @override
  void didUpdateWidget(DocumentMediaPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind ||
        !listEquals(oldWidget.sources, widget.sources) ||
        oldWidget.poster != widget.poster) {
      if (oldWidget.kind != widget.kind ||
          !listEquals(oldWidget.sources, widget.sources)) {
        _release(disposeHostedSession: true);
        _status = _Status.idle;
        updateKeepAlive();
      }
      _thumbnailBytes = null;
      _scheduleVideoThumbnail();
    }
  }

  String _thumbnailCacheKey() => widget.sources.join('|');

  void _scheduleVideoThumbnail() {
    _thumbnailGeneration++;
    if (widget.kind != DocumentMediaKind.video ||
        widget.sources.isEmpty ||
        (widget.poster != null && widget.poster!.trim().isNotEmpty) ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final cacheKey = _thumbnailCacheKey();
    final cached = _videoThumbnailCache[cacheKey];
    if (cached != null) {
      _thumbnailBytes = cached;
      return;
    }
    unawaited(_loadVideoThumbnail(_thumbnailGeneration, cacheKey));
  }

  Future<void> _loadVideoThumbnail(int token, String cacheKey) async {
    for (final raw in widget.sources) {
      if (!mounted || token != _thumbnailGeneration) return;
      final link = raw.trim();
      final uri = Uri.tryParse(link.startsWith('//') ? 'https:$link' : link);
      if (uri == null || link.isEmpty) continue;
      Uri? resolvedUri;
      Uint8List? resolvedBytes;
      if (uri.isScheme('https') || uri.isScheme('http')) {
        if (uri.host.isEmpty) continue;
        resolvedUri = uri;
      } else {
        final mime = documentMediaMimeType(uri);
        if (uri.hasScheme || uri.hasAuthority || mime == null) continue;
        final loader = widget.loadMedia;
        if (loader != null) {
          final source = await loader(link);
          if (!mounted || token != _thumbnailGeneration) return;
          if (source?.path case final path?) {
            resolvedUri = Uri.file(path);
          } else {
            resolvedBytes = source?.bytes;
          }
        } else {
          resolvedBytes = await widget.loadResource?.call(link);
          if (!mounted || token != _thumbnailGeneration) return;
        }
        if (resolvedUri == null &&
            (resolvedBytes == null || resolvedBytes.isEmpty)) {
          continue;
        }
      }
      final thumb = await Media3Player.extractVideoThumbnail(
        uri: resolvedUri,
        bytes: resolvedBytes,
      );
      if (!mounted || token != _thumbnailGeneration) return;
      if (thumb != null && thumb.isNotEmpty) {
        if (_videoThumbnailCache.length >= _maxThumbnailCacheEntries) {
          _videoThumbnailCache.remove(_videoThumbnailCache.keys.first);
        }
        _videoThumbnailCache[cacheKey] = thumb;
        setState(() => _thumbnailBytes = thumb);
        return;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Both audio and video run on Android's Media3 MediaSessionService so
    // background playback, lock-screen controls, and media islands stay live.
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_updateInlineVisibility);
    _scrollPosition = null;
    _host?.removeListener(_onHostChanged);
    _release(disposeHostedSession: false);
    _host = null;
    super.dispose();
  }

  void _release({required bool disposeHostedSession}) {
    _generation++;
    if (_active == this) _active = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_errors?.cancel());
    _errors = null;
    final host = _host;
    final hosted = host != null && host.isSessionKey(_mediaKey);
    final player = _player;
    _player = null;
    _video = null;
    if (hosted) {
      if (disposeHostedSession) {
        unawaited(host.closeSession(notifyInline: false));
      } else {
        host.detachInline(_mediaKey, context);
      }
      return;
    }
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
    _release(disposeHostedSession: true);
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
    if (_host != null && _host!.session != null && !_host!.isSessionKey(_mediaKey)) {
      unawaited(_host!.closeSession());
    }
    _active = this;
    WidgetsBinding.instance.addObserver(this);
    final generation = ++_generation;
    setState(() => _status = _Status.loading);
    updateKeepAlive();
    try {
      if (_closing != null) await _closing;
      if (_host?.pendingDisposal != null) await _host!.pendingDisposal;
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
      if (generation == _generation) {
        final host = _host;
        if (host != null && mounted) {
          await host.activateSession(
            MoyueFloatingMediaSession(
              mediaKey: _mediaKey,
              kind: widget.kind,
              title: resolvedTitle,
              player: player,
              videoController: _video,
            ),
            inlineContext: context,
            onClosed: _handleHostClosed,
          );
        }
        if (generation == _generation && mounted) {
          setState(() => _status = _Status.ready);
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _updateInlineVisibility(),
          );
        }
      }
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

    final videoTitle = _resolveMediaTitle(context);
    final explicitTitle = widget.title?.trim();
    final hasExplicitTitle = explicitTitle != null && explicitTitle.isNotEmpty;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final radius = inkMode ? 4.0 : 16.0;
    final borderColor = inkMode
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: dark ? 0.14 : 0.10);
    final boxShadow = inkMode
        ? null
        : [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.28 : 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ];

    final Widget content;
    if (_status == _Status.missing || widget.sources.isEmpty) {
      content = const MissingResourcePlaceholder();
    } else if (_status == _Status.failed) {
      content = _VideoPosterFrame(
        poster: widget.poster,
        thumbnailBytes: _thumbnailBytes,
        loadResource: widget.loadResource,
        inkMode: inkMode,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _VideoGlassPillButton(
                  quality: GlassQuality.standard,
                  inkMode: inkMode,
                  height: 40,
                  onTap: _start,
                  label: context.l10n.retryOperation,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: inkMode ? colors.onSurface : Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        context.l10n.retryOperation,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: inkMode ? colors.onSurface : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  context.l10n.mediaPlaybackFailed,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: inkMode
                        ? colors.onSurfaceVariant
                        : Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (_video case final controller?) {
      // Keep the inline Video mounted seamlessly while the floating PiP slides
      // in or out: both reference the same single Flutter Texture(textureId),
      // preventing any 1-2 frame blank/black flicker across the viewport boundary.
      content = Video(
        controller: controller,
        pauseUponEnteringBackgroundMode: false,
        controls: (state) => _MoyueVideoControls(
          state: state,
          title: hasExplicitTitle ? explicitTitle : videoTitle,
        ),
      );
    } else {
      final isLoading = _status == _Status.loading;
      content = Semantics(
        button: true,
        label: context.l10n.playVideo,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: isLoading ? null : _start,
          child: _VideoPosterFrame(
            poster: widget.poster,
            thumbnailBytes: _thumbnailBytes,
            loadResource: widget.loadResource,
            inkMode: inkMode,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (hasExplicitTitle)
                  Positioned(
                    top: 10,
                    left: 10,
                    right: 10,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _VideoGlassTitleBadge(
                        title: explicitTitle,
                        quality: GlassQuality.standard,
                        inkMode: inkMode,
                      ),
                    ),
                  ),
                Center(
                  child: _VideoPlayPauseOrb(
                    size: 58,
                    playing: false,
                    loading: isLoading,
                    quality: GlassQuality.standard,
                    inkMode: inkMode,
                    semanticLabel: context.l10n.playVideo,
                    onTap: isLoading ? null : _start,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SelectionContainer.disabled(
      child: Listener(
        onPointerUp: (_) => widget.onInteraction?.call(),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: borderColor),
            boxShadow: boxShadow,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(math.max(0, radius - 0.5)),
            child: AspectRatio(aspectRatio: 16 / 9, child: content),
          ),
        ),
      ),
    );
  }
}

class _VideoPosterFrame extends StatelessWidget {
  const _VideoPosterFrame({
    required this.poster,
    required this.thumbnailBytes,
    required this.loadResource,
    required this.inkMode,
    required this.child,
  });

  final String? poster;
  final Uint8List? thumbnailBytes;
  final Future<Uint8List?> Function(String source)? loadResource;
  final bool inkMode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasExplicitPoster =
        poster != null && poster!.isNotEmpty && loadResource != null;
    final hasThumbnail = !hasExplicitPoster && thumbnailBytes != null;
    final hasBackdropImage = hasExplicitPoster || hasThumbnail;
    final fadeDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 220),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: inkMode ? colors.surfaceContainerLow : const Color(0xFF171614),
        gradient: inkMode
            ? null
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF282520), Color(0xFF161513)],
              ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasExplicitPoster)
            StableReaderImage(
              cacheKey: poster!,
              loader: () => loadResource!(poster!),
              fit: BoxFit.cover,
              errorBuilder: (_) => const SizedBox.shrink(),
            )
          else if (hasThumbnail)
            Image.memory(
              thumbnailBytes!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              frameBuilder: (context, imageChild, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || fadeDuration == Duration.zero) {
                  return imageChild;
                }
                return AnimatedOpacity(
                  opacity: frame == null ? 0.0 : 1.0,
                  duration: fadeDuration,
                  curve: Curves.easeOut,
                  child: imageChild,
                );
              },
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          if (!inkMode && hasBackdropImage)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x3C000000),
                    Color(0x14000000),
                    Color(0x52000000),
                  ],
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

class _VideoGlassTitleBadge extends StatelessWidget {
  const _VideoGlassTitleBadge({
    required this.title,
    required this.quality,
    required this.inkMode,
    this.height = 32,
    this.maxWidth = 200,
  });

  final String title;
  final GlassQuality quality;
  final bool inkMode;
  final double height;
  final double maxWidth;

  double _measureWidth(
    BuildContext context,
    TextStyle? style,
    double horizontalPadding,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: title, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final measured = painter.width.ceilToDouble() + horizontalPadding * 2 + 2;
    painter.dispose();
    return measured.clamp(math.min(64.0, maxWidth), maxWidth);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final horizontalPadding = inkMode ? 12.0 : 16.0;
    final style = theme.textTheme.labelMedium?.copyWith(
      fontSize: height >= 38 ? 13 : 12,
      fontWeight: FontWeight.w600,
      height: 1.2,
      color: inkMode ? colors.onSurface : Colors.white.withValues(alpha: 0.95),
      shadows: inkMode
          ? null
          : const [Shadow(color: Color(0x55000000), blurRadius: 4)],
    );
    final pillWidth = _measureWidth(context, style, horizontalPadding);
    final titleContent = ScrollingTitle(
      title,
      autoScroll: true,
      textAlign: TextAlign.center,
      edgeFadeWidth: 16,
      style: style,
    );

    if (inkMode) {
      return Container(
        width: pillWidth,
        height: height,
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colors.onSurface),
        ),
        alignment: Alignment.center,
        child: titleContent,
      );
    }

    return GlassContainer(
      width: pillWidth,
      height: height,
      useOwnLayer: true,
      quality: quality,
      platformViewBackdrop: false,
      settings: _videoGlassSettings(context),
      shape: LiquidRoundedSuperellipse(borderRadius: height / 2),
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      alignment: Alignment.center,
      child: titleContent,
    );
  }
}

class _VideoGlassOrbIconButton extends StatelessWidget {
  const _VideoGlassOrbIconButton({
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    required this.size,
    required this.quality,
    required this.inkMode,
    this.iconSize,
    super.key,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final double size;
  final GlassQuality quality;
  final bool inkMode;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final resolvedIconSize = iconSize ?? size * 0.5;
    if (inkMode) {
      return Semantics(
        button: true,
        label: semanticLabel,
        child: Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: colors.onSurface),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: resolvedIconSize, color: colors.onSurface),
            ),
          ),
        ),
      );
    }
    final reduced = moyueReduceMotionOf(context);
    return GlassIconButton(
      icon: Icon(icon),
      onPressed: onPressed,
      size: size,
      iconSize: resolvedIconSize,
      iconColor: Colors.white,
      semanticLabel: semanticLabel,
      shape: GlassIconButtonShape.circle,
      useOwnLayer: true,
      quality: quality,
      platformViewBackdrop: false,
      settings: _videoGlassSettings(context),
      interactionScale: reduced ? 1.0 : 1.12,
      glowColor: const Color(0x38FFFFFF),
      glowRadius: 18,
    );
  }
}

class _VideoGlassPillButton extends StatelessWidget {
  const _VideoGlassPillButton({
    required this.child,
    required this.onTap,
    required this.label,
    required this.quality,
    required this.inkMode,
    this.height = 34,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String label;
  final GlassQuality quality;
  final bool inkMode;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (inkMode) {
      return Semantics(
        button: true,
        label: label,
        child: Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: colors.onSurface),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              alignment: Alignment.center,
              child: child,
            ),
          ),
        ),
      );
    }
    final reduced = moyueReduceMotionOf(context);
    return GlassButton.custom(
      onTap: onTap ?? () {},
      enabled: onTap != null,
      label: label,
      height: height,
      shape: LiquidRoundedSuperellipse(borderRadius: height / 2),
      useOwnLayer: true,
      quality: quality,
      platformViewBackdrop: false,
      settings: _videoGlassSettings(context),
      interactionScale: reduced ? 1.0 : 1.08,
      stretch: reduced ? 0.0 : 0.22,
      glowColor: const Color(0x34FFFFFF),
      glowRadius: 1.4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(child: child),
      ),
    );
  }
}

class _VideoPlayPauseOrb extends StatelessWidget {
  const _VideoPlayPauseOrb({
    required this.size,
    required this.playing,
    required this.loading,
    required this.quality,
    required this.inkMode,
    required this.semanticLabel,
    required this.onTap,
  });

  final double size;
  final bool playing;
  final bool loading;
  final GlassQuality quality;
  final bool inkMode;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = inkMode ? colors.onSurface : Colors.white;
    final iconDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 260),
    );
    final glyph = AnimatedSwitcher(
      duration: iconDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        if (iconDuration == Duration.zero) return child;
        final isPause = child.key == const ValueKey('v-pause');
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.58, end: 1.0).animate(animation),
            child: RotationTransition(
              turns: Tween<double>(
                begin: isPause ? -0.08 : 0.08,
                end: 0.0,
              ).animate(animation),
              child: child,
            ),
          ),
        );
      },
      child: loading
          ? SizedBox(
              key: const ValueKey('v-loading'),
              width: size * 0.38,
              height: size * 0.38,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
            )
          : playing
          ? Icon(
              Icons.pause_rounded,
              key: const ValueKey('v-pause'),
              size: size * 0.52,
              color: fg,
            )
          : Icon(
              Icons.play_arrow_rounded,
              key: const ValueKey('v-play'),
              size: size * 0.58,
              color: fg,
            ),
    );

    if (inkMode) {
      return Semantics(
        button: true,
        label: semanticLabel,
        child: Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: colors.onSurface),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(child: glyph),
            ),
          ),
        ),
      );
    }

    final reduced = moyueReduceMotionOf(context);
    return GlassButton.custom(
      onTap: onTap ?? () {},
      enabled: onTap != null,
      label: semanticLabel,
      width: size,
      height: size,
      shape: const LiquidOval(),
      useOwnLayer: true,
      quality: quality,
      platformViewBackdrop: false,
      settings: _videoGlassSettings(context),
      interactionScale: reduced ? 1.0 : 1.14,
      stretch: reduced ? 0.0 : 0.36,
      anchorStretch: true,
      glowColor: const Color(0x3CFFFFFF),
      glowRadius: 1.5,
      glowBlurRadius: 16,
      child: Center(child: glyph),
    );
  }
}

class _MoyueVideoControls extends StatefulWidget {
  const _MoyueVideoControls({
    required this.state,
    required this.title,
  });

  final VideoState state;
  final String title;

  @override
  State<_MoyueVideoControls> createState() => _MoyueVideoControlsState();
}

class _MoyueVideoControlsState extends State<_MoyueVideoControls> {
  static const Duration _autoHideDelay = Duration(milliseconds: 3200);

  Timer? _hideTimer;
  bool _visible = true;
  bool _sheetOpen = false;
  double? _dragFraction;
  double? _lastSliderLocalX;
  double _volumeBeforeMute = 100.0;

  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _rate = 1.0;
  double _volume = 100.0;

  final List<StreamSubscription<dynamic>> _subs = [];

  Player get _player => widget.state.widget.controller.player;

  @override
  void initState() {
    super.initState();
    _syncFromPlayer();
    _subs.addAll([
      _player.stream.playing.listen((value) {
        if (!mounted) return;
        setState(() => _playing = value);
        if (value) {
          _scheduleAutoHide();
        } else {
          _hideTimer?.cancel();
          if (!_visible) setState(() => _visible = true);
        }
      }),
      _player.stream.buffering.listen((value) {
        if (mounted && _buffering != value) setState(() => _buffering = value);
      }),
      _player.stream.position.listen((value) {
        if (mounted && _position != value) setState(() => _position = value);
      }),
      _player.stream.duration.listen((value) {
        if (mounted && _duration != value) setState(() => _duration = value);
      }),
      _player.stream.rate.listen((value) {
        if (mounted && _rate != value) setState(() => _rate = value);
      }),
      _player.stream.volume.listen((value) {
        if (mounted && _volume != value) setState(() => _volume = value);
      }),
    ]);
    if (_playing) _scheduleAutoHide();
  }

  void _syncFromPlayer() {
    final s = _player.state;
    _playing = s.playing;
    _buffering = s.buffering;
    _position = s.position;
    _duration = s.duration;
    _rate = s.rate;
    _volume = s.volume;
    if (_volume > 0) _volumeBeforeMute = _volume;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    if (!_playing || _dragFraction != null || _sheetOpen) return;
    _hideTimer = Timer(_autoHideDelay, () {
      if (mounted && _playing && _dragFraction == null && !_sheetOpen) {
        setState(() => _visible = false);
      }
    });
  }

  void _toggleControls() {
    if (_visible) {
      _hideTimer?.cancel();
      setState(() => _visible = false);
    } else {
      setState(() => _visible = true);
      _scheduleAutoHide();
    }
  }

  void _seekRelative(Duration delta) {
    final maxMs = _duration.inMilliseconds;
    final targetMs = (_position + delta)
        .inMilliseconds
        .clamp(
          0,
          maxMs > 0 ? maxMs : math.max(0, (_position + delta).inMilliseconds),
        )
        .toInt();
    unawaited(_player.seek(Duration(milliseconds: targetMs)));
    _scheduleAutoHide();
  }

  void _toggleMute() {
    if (_volume <= 0.01) {
      final restore = _volumeBeforeMute > 0.01 ? _volumeBeforeMute : 100.0;
      unawaited(_player.setVolume(restore));
    } else {
      _volumeBeforeMute = _volume;
      unawaited(_player.setVolume(0));
    }
    _scheduleAutoHide();
  }

  Future<void> _openSpeedMenu() async {
    _hideTimer?.cancel();
    _sheetOpen = true;
    try {
      final selected = await _showPlaybackSpeedSheet(
        context,
        currentRate: _rate,
      );
      if (selected != null && mounted) {
        await _player.setRate(selected);
      }
    } finally {
      _sheetOpen = false;
      if (mounted) _scheduleAutoHide();
    }
  }

  Widget _buildScrubber({
    required double displayFraction,
    required double thumbRadius,
    required bool fullscreen,
    required GlassQuality quality,
    required bool inkMode,
    required bool reduced,
  }) {
    final maxMs = _duration.inMilliseconds.toDouble();
    final canSeek = maxMs > 0;
    final trackHeight = fullscreen ? 6.0 : 5.0;

    if (inkMode) {
      final colors = Theme.of(context).colorScheme;
      return SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 4,
          activeTrackColor: colors.onSurface,
          inactiveTrackColor: colors.onSurface.withValues(alpha: 0.22),
          thumbColor: colors.onSurface,
          overlayShape: SliderComponentShape.noOverlay,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        ),
        child: Slider(
          value: displayFraction.clamp(0.0, 1.0),
          onChangeStart: canSeek
              ? (v) {
                  _hideTimer?.cancel();
                  setState(() => _dragFraction = v);
                }
              : null,
          onChanged: canSeek
              ? (v) => setState(() => _dragFraction = v)
              : null,
          onChangeEnd: canSeek
              ? (v) {
                  setState(() => _dragFraction = null);
                  unawaited(
                    _player.seek(Duration(milliseconds: (v * maxMs).round())),
                  );
                  _scheduleAutoHide();
                }
              : null,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isRtl = Directionality.of(context) == TextDirection.rtl;
        double fractionForLocalX(double localX) {
          final trackWidth = math.max(1.0, constraints.maxWidth - thumbRadius * 2);
          final raw = ((localX - thumbRadius) / trackWidth).clamp(0.0, 1.0);
          return isRtl ? 1.0 - raw : raw;
        }

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _lastSliderLocalX = e.localPosition.dx,
          onPointerMove: (e) => _lastSliderLocalX = e.localPosition.dx,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: canSeek
                ? (details) {
                    final target = fractionForLocalX(details.localPosition.dx);
                    unawaited(
                      _player.seek(
                        Duration(milliseconds: (target * maxMs).round()),
                      ),
                    );
                    _scheduleAutoHide();
                  }
                : null,
            child: GlassSlider(
              value: displayFraction.clamp(0.0, 1.0),
              activeColor: Colors.white,
              inactiveColor: Colors.white.withValues(alpha: 0.28),
              thumbColor: Colors.white,
              trackHeight: trackHeight,
              thumbRadius: thumbRadius,
              useOwnLayer: true,
              // Match Settings glass-opacity slider settings & default premium
              // lens quality so dragging shows the same crisp specular rim.
              settings: moyueGlassSettings(context),
              interactionBehavior: reduced
                  ? GlassInteractionBehavior.none
                  : GlassInteractionBehavior.full,
              onChangeStart: canSeek
                  ? (v) {
                      _hideTimer?.cancel();
                      final localX = _lastSliderLocalX;
                      final initial = localX != null
                          ? fractionForLocalX(localX)
                          : v;
                      setState(() => _dragFraction = initial);
                    }
                  : null,
              onChanged: canSeek
                  ? (v) => setState(() => _dragFraction = v)
                  : null,
              onChangeEnd: canSeek
                  ? (v) {
                      _lastSliderLocalX = null;
                      setState(() => _dragFraction = null);
                      unawaited(
                        _player.seek(
                          Duration(milliseconds: (v * maxMs).round()),
                        ),
                      );
                      _scheduleAutoHide();
                    }
                  : null,
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomDock({
    required bool fullscreen,
    required GlassQuality quality,
    required bool inkMode,
    required bool reduced,
    required Duration fadeDuration,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final maxMs = _duration.inMilliseconds.toDouble();
    final liveFraction = maxMs > 0
        ? (_position.inMilliseconds / maxMs).clamp(0.0, 1.0)
        : 0.0;
    final displayFraction = _dragFraction ?? liveFraction;
    final displayPosition = maxMs > 0
        ? Duration(milliseconds: (displayFraction * maxMs).round())
        : _position;
    final timeColor = inkMode ? colors.onSurface : Colors.white;
    final totalColor = inkMode
        ? colors.onSurfaceVariant
        : Colors.white.withValues(alpha: 0.78);
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: fullscreen ? 12 : 11,
      fontWeight: FontWeight.w500,
      color: timeColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final totalStyle = timeStyle?.copyWith(color: totalColor);
    final dockRadius = inkMode ? 4.0 : (fullscreen ? 24.0 : 20.0);
    // GlassSlider positions its thumb assuming total height == thumbRadius * 2 + 16.
    // Matching that exact height keeps the thumb and track on the exact same line.
    final thumbRadius = fullscreen ? 13.0 : 10.0;
    final sliderHeight = thumbRadius * 2 + 16.0;

    final Widget dockContent = fullscreen
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: sliderHeight,
                  child: _buildScrubber(
                    displayFraction: displayFraction,
                    thumbRadius: thumbRadius,
                    fullscreen: true,
                    quality: quality,
                    inkMode: inkMode,
                    reduced: reduced,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_formatMediaTime(displayPosition), style: timeStyle),
                    Text(
                      maxMs > 0 ? _formatMediaTime(_duration) : '—',
                      style: totalStyle,
                    ),
                  ],
                ),
              ],
            ),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(_formatMediaTime(displayPosition), style: timeStyle),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: sliderHeight,
                    child: _buildScrubber(
                      displayFraction: displayFraction,
                      thumbRadius: thumbRadius,
                      fullscreen: false,
                      quality: quality,
                      inkMode: inkMode,
                      reduced: reduced,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  maxMs > 0 ? _formatMediaTime(_duration) : '—',
                  style: totalStyle,
                ),
              ],
            ),
          );

    if (inkMode) {
      return Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(dockRadius),
          border: Border.all(color: colors.onSurface),
        ),
        child: dockContent,
      );
    }

    final hiddenOffset = reduced ? Offset.zero : const Offset(0, 0.25);

    // Sibling GlassContainer behind GlassSlider: GlassContainer dissolves
    // through MoyueFloatingGlassMotion (shader visibility, zero OpacityLayer
    // so Impeller never flashes black), while foreground content fades in sync.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: MoyueFloatingGlassMotion(
            visible: _visible,
            hiddenOffset: hiddenOffset,
            duration: fadeDuration,
            child: IgnorePointer(
              child: GlassContainer(
                useOwnLayer: true,
                quality: quality,
                platformViewBackdrop: false,
                settings: _videoGlassSettings(context),
                shape: LiquidRoundedSuperellipse(borderRadius: dockRadius),
                padding: EdgeInsets.zero,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        IgnorePointer(
          ignoring: !_visible,
          child: AnimatedSlide(
            offset: _visible ? Offset.zero : hiddenOffset,
            duration: fadeDuration,
            curve: MoyueMotion.continuityCurve,
            child: AnimatedOpacity(
              opacity: _visible ? 1.0 : 0.0,
              duration: fadeDuration,
              curve: Curves.easeOutCubic,
              child: dockContent,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final fullscreen = widget.state.isFullscreen();
    final quality = fullscreen ? GlassQuality.premium : GlassQuality.standard;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final fadeDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 240),
    );
    final muted = _volume <= 0.01;
    final topBtnSize = fullscreen ? 42.0 : 34.0;
    final inset = fullscreen ? 16.0 : 10.0;

    final topBar = Row(
      children: [
        _VideoGlassOrbIconButton(
          key: const ValueKey('moyue-video-fullscreen'),
          icon: fullscreen
              ? Icons.close_rounded
              : Icons.open_in_full_rounded,
          semanticLabel: fullscreen
              ? l10n.exitFullscreen
              : l10n.enterFullscreen,
          size: topBtnSize,
          iconSize: fullscreen ? 21 : 17,
          quality: quality,
          inkMode: inkMode,
          onPressed: () {
            if (fullscreen) {
              unawaited(widget.state.exitFullscreen());
            } else {
              unawaited(widget.state.enterFullscreen());
            }
          },
        ),
        if (fullscreen && widget.title.isNotEmpty)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: LayoutBuilder(
                builder: (context, constraints) => Center(
                  child: _VideoGlassTitleBadge(
                    title: widget.title,
                    height: topBtnSize,
                    maxWidth: math.min(240.0, constraints.maxWidth),
                    quality: quality,
                    inkMode: inkMode,
                  ),
                ),
              ),
            ),
          )
        else
          const Spacer(),
        _VideoGlassPillButton(
          height: topBtnSize,
          quality: quality,
          inkMode: inkMode,
          label: l10n.playbackSpeed,
          onTap: _openSpeedMenu,
          child: Text(
            _formatPlaybackRate(_rate),
            style: TextStyle(
              fontSize: fullscreen ? 12.5 : 11.5,
              fontWeight: FontWeight.w600,
              color: inkMode ? colors.onSurface : Colors.white,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        SizedBox(width: fullscreen ? 10 : 7),
        _VideoGlassOrbIconButton(
          icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          semanticLabel: muted ? l10n.unmuteAudio : l10n.muteAudio,
          size: topBtnSize,
          iconSize: fullscreen ? 20 : 17,
          quality: quality,
          inkMode: inkMode,
          onPressed: _toggleMute,
        ),
      ],
    );

    final centerCluster = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (fullscreen) ...[
          _VideoGlassOrbIconButton(
            icon: Icons.replay_10_rounded,
            semanticLabel: l10n.rewind10s,
            size: 50,
            iconSize: 26,
            quality: quality,
            inkMode: inkMode,
            onPressed: () => _seekRelative(const Duration(seconds: -10)),
          ),
          const SizedBox(width: 28),
        ],
        _VideoPlayPauseOrb(
          size: fullscreen ? 68 : 54,
          playing: _playing,
          loading: _buffering,
          quality: quality,
          inkMode: inkMode,
          semanticLabel: _playing ? l10n.pauseMedia : l10n.playVideo,
          onTap: () {
            unawaited(_player.playOrPause());
            _scheduleAutoHide();
          },
        ),
        if (fullscreen) ...[
          const SizedBox(width: 28),
          _VideoGlassOrbIconButton(
            icon: Icons.forward_10_rounded,
            semanticLabel: l10n.forward10s,
            size: 50,
            iconSize: 26,
            quality: quality,
            inkMode: inkMode,
            onPressed: () => _seekRelative(const Duration(seconds: 10)),
          ),
        ],
      ],
    );

    final bottomDock = _buildBottomDock(
      fullscreen: fullscreen,
      quality: quality,
      inkMode: inkMode,
      reduced: reduced,
      fadeDuration: fadeDuration,
    );

    final Widget overlayColumn = Column(
      children: [
        if (inkMode)
          topBar
        else
          MoyueFloatingGlassMotion(
            visible: _visible,
            hiddenOffset: reduced ? Offset.zero : const Offset(0, -0.22),
            duration: fadeDuration,
            child: topBar,
          ),
        Expanded(
          child: Center(
            child: inkMode
                ? centerCluster
                : MoyueFloatingGlassMotion(
                    visible: _visible,
                    hiddenOffset: Offset.zero,
                    duration: fadeDuration,
                    child: centerCluster,
                  ),
          ),
        ),
        bottomDock,
      ],
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        // Full-frame tap surface to show or hide iOS-style controls.
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _toggleControls,
          child: const SizedBox.expand(),
        ),
        // Subtle top/bottom edge scrims while controls are visible.
        if (!inkMode)
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: _visible ? 1.0 : 0.0,
              duration: fadeDuration,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.28, 0.68, 1.0],
                    colors: [
                      Color(0x6E000000),
                      Color(0x00000000),
                      Color(0x00000000),
                      Color(0x88000000),
                    ],
                  ),
                ),
              ),
            ),
          ),
        // Standalone buffering spinner when controls are hidden.
        if (_buffering && !_visible)
          IgnorePointer(
            child: Center(
              child: _VideoPlayPauseOrb(
                size: fullscreen ? 64 : 52,
                playing: _playing,
                loading: true,
                quality: quality,
                inkMode: inkMode,
                semanticLabel: l10n.audioBuffering,
                onTap: null,
              ),
            ),
          ),
        // Main Liquid Glass overlay chrome (never wrapped in OpacityLayer).
        SafeArea(
          top: fullscreen,
          bottom: fullscreen,
          left: fullscreen,
          right: fullscreen,
          child: Padding(
            padding: EdgeInsets.all(inset),
            child: inkMode
                ? Visibility(
                    visible: _visible,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: overlayColumn,
                  )
                : overlayColumn,
          ),
        ),
      ],
    );
  }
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
  static const double _cardHeight = 108;

  double? _dragMs;
  double? _lastSliderLocalX;
  bool _buttonPressed = false;
  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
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
      _rate = 1.0;
      return;
    }
    final state = player.state;
    _playing = state.playing;
    _buffering = state.buffering;
    _position = state.position;
    _duration = state.duration;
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

  Future<void> _openSpeedSheet() async {
    final player = widget.player;
    if (player == null) return;
    final selected = await _showPlaybackSpeedSheet(
      context,
      currentRate: _rate,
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

    final (String rightTimeKey, String rightTimeText) = isIdle
        ? ('hint', l10n.audioTapToPlay)
        : isActive && maxMs > 0
        ? ('dur', _formatMediaTime(_duration))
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
                            label: _formatPlaybackRate(_rate),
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
          const SizedBox(height: 2),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildAudioSlider(
                context,
                canSeek: isActive && maxMs > 0,
                playedRatio: playedRatio,
                maxMs: maxMs,
                inkMode: inkMode,
                dark: dark,
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isActive
                        ? _formatMediaTime(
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

  Widget _buildAudioSlider(
    BuildContext context, {
    required bool canSeek,
    required double playedRatio,
    required double maxMs,
    required bool inkMode,
    required bool dark,
  }) {
    final colors = Theme.of(context).colorScheme;
    final reduced = moyueReduceMotionOf(context);
    const thumbRadius = 10.0;
    const sliderHeight = thumbRadius * 2 + 16.0;

    if (inkMode) {
      return SizedBox(
        height: sliderHeight,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: colors.onSurface,
            inactiveTrackColor: colors.onSurface.withValues(alpha: 0.20),
            disabledActiveTrackColor: colors.onSurface.withValues(alpha: 0.25),
            disabledInactiveTrackColor: colors.onSurface.withValues(
              alpha: 0.16,
            ),
            thumbColor: colors.onSurface,
            disabledThumbColor: colors.onSurface.withValues(alpha: 0.35),
            overlayShape: SliderComponentShape.noOverlay,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(
            value: playedRatio.clamp(0.0, 1.0),
            onChangeStart: canSeek
                ? (v) => setState(() => _dragMs = v * maxMs)
                : null,
            onChanged: canSeek
                ? (v) => setState(() => _dragMs = v * maxMs)
                : null,
            onChangeEnd: canSeek
                ? (v) {
                    setState(() => _dragMs = null);
                    unawaited(
                      widget.player?.seek(
                        Duration(milliseconds: (v * maxMs).round()),
                      ),
                    );
                  }
                : null,
          ),
        ),
      );
    }

    return SizedBox(
      height: sliderHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isRtl = Directionality.of(context) == TextDirection.rtl;
          double fractionForLocalX(double localX) {
            final trackWidth = math.max(
              1.0,
              constraints.maxWidth - thumbRadius * 2,
            );
            final raw = ((localX - thumbRadius) / trackWidth).clamp(0.0, 1.0);
            return isRtl ? 1.0 - raw : raw;
          }

          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _lastSliderLocalX = e.localPosition.dx,
            onPointerMove: (e) => _lastSliderLocalX = e.localPosition.dx,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: canSeek
                  ? (details) {
                      final target = fractionForLocalX(
                        details.localPosition.dx,
                      );
                      setState(() => _dragMs = null);
                      unawaited(
                        widget.player?.seek(
                          Duration(milliseconds: (target * maxMs).round()),
                        ),
                      );
                    }
                  : null,
              child: GlassSlider(
                value: playedRatio.clamp(0.0, 1.0),
                activeColor: colors.onSurface,
                inactiveColor: colors.onSurface.withValues(
                  alpha: dark ? 0.16 : 0.12,
                ),
                thumbColor: Colors.white,
                trackHeight: 5,
                thumbRadius: thumbRadius,
                useOwnLayer: true,
                settings: moyueGlassSettings(context),
                interactionBehavior: reduced
                    ? GlassInteractionBehavior.none
                    : GlassInteractionBehavior.full,
                onChangeStart: canSeek
                    ? (v) {
                        final localX = _lastSliderLocalX;
                        final initial = localX != null
                            ? fractionForLocalX(localX)
                            : v;
                        setState(() => _dragMs = initial * maxMs);
                      }
                    : null,
                onChanged: canSeek
                    ? (v) => setState(() => _dragMs = v * maxMs)
                    : null,
                onChangeEnd: canSeek
                    ? (v) {
                        _lastSliderLocalX = null;
                        setState(() => _dragMs = null);
                        unawaited(
                          widget.player?.seek(
                            Duration(milliseconds: (v * maxMs).round()),
                          ),
                        );
                      }
                    : null,
              ),
            ),
          );
        },
      ),
    );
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
