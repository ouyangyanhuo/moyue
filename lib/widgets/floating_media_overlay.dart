import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/widgets/moyue_live_liquid_glass.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Active audio/video playback session hosted above a scrolling reader page so
/// playback survives widget unmounting (e.g. segmented Markdown chunks) and
/// seamlessly surfaces an edge-docked floating mini-player when scrolled away.
class MoyueFloatingMediaSession {
  MoyueFloatingMediaSession({
    required this.mediaKey,
    required this.kind,
    required this.title,
    required this.player,
    this.videoController,
  });

  final String mediaKey;
  final DocumentMediaKind kind;
  final String title;
  final Player player;
  final VideoController? videoController;
  Object? returnAnchor;
}

class MoyueFloatingMediaController extends ChangeNotifier {
  MoyueFloatingMediaController({
    this.onCaptureReturnAnchor,
    this.onJumpToReturnAnchor,
    this.onInteraction,
  });

  Object? Function()? onCaptureReturnAnchor;
  Future<void> Function(Object? anchor)? onJumpToReturnAnchor;
  VoidCallback? onInteraction;

  MoyueFloatingMediaSession? _session;
  BuildContext? _inlineContext;
  VoidCallback? _inlineClosedCallback;
  bool _inlineVisible = true;
  bool _disposed = false;
  Future<void>? _closing;

  MoyueFloatingMediaSession? get session => _session;
  bool get inlineVisible => _inlineVisible;
  bool get shouldShowFloating => _session != null && !_inlineVisible;
  Future<void>? get pendingDisposal => _closing;

  bool isSessionKey(String mediaKey) => _session?.mediaKey == mediaKey;

  Future<void> activateSession(
    MoyueFloatingMediaSession next, {
    required BuildContext inlineContext,
    required VoidCallback onClosed,
  }) async {
    if (_disposed) {
      unawaited(next.player.dispose());
      return;
    }
    final old = _session;
    final oldCallback = _inlineClosedCallback;
    _session = next;
    _inlineContext = inlineContext;
    _inlineClosedCallback = onClosed;
    _inlineVisible = true;
    next.returnAnchor ??= onCaptureReturnAnchor?.call();
    if (old != null && old.player != next.player) {
      oldCallback?.call();
      _disposePlayer(old.player);
    }
    notifyListeners();
  }

  /// Re-attaches a newly mounted inline player (e.g. after scrolling back to a
  /// segmented Markdown chunk) to the still-running session.
  MoyueFloatingMediaSession? attachInline(
    String mediaKey, {
    required BuildContext inlineContext,
    required VoidCallback onClosed,
  }) {
    final current = _session;
    if (current == null || current.mediaKey != mediaKey) return null;
    if (_inlineContext != null &&
        _inlineContext != inlineContext &&
        _inlineContext!.mounted) {
      return null;
    }
    _inlineContext = inlineContext;
    _inlineClosedCallback = onClosed;
    return current;
  }

  /// Called when an inline widget unmounts while scrolled out of view.
  /// Keeps the session playing and hands presentation to the floating overlay.
  void detachInline(String mediaKey, BuildContext inlineContext) {
    if (_disposed) return;
    if (_session?.mediaKey != mediaKey || _inlineContext != inlineContext) {
      return;
    }
    _inlineContext = null;
    _inlineClosedCallback = null;
    if (_inlineVisible) {
      _inlineVisible = false;
      // detachInline runs from an inline child's dispose(). Defer notifying
      // listeners until after the frame so tearing down the parent route (or
      // unmounting a SliverList chunk) never triggers setState or ancestor
      // lookups on a deactivated overlay element.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    }
  }

  void setInlineVisible(String mediaKey, bool visible) {
    if (_disposed) return;
    if (_session?.mediaKey != mediaKey || _inlineVisible == visible) return;
    _inlineVisible = visible;
    notifyListeners();
  }

  Future<void> jumpToInline() async {
    onInteraction?.call();
    final ctx = _inlineContext;
    if (ctx != null && ctx.mounted) {
      final duration = MoyueMotion.duration(
        ctx,
        const Duration(milliseconds: 340),
      );
      await Scrollable.ensureVisible(
        ctx,
        duration: duration,
        curve: Curves.easeOutCubic,
        alignment: 0.35,
      );
      return;
    }
    final anchor = _session?.returnAnchor;
    if (anchor != null && onJumpToReturnAnchor != null) {
      await onJumpToReturnAnchor!(anchor);
    }
  }

  Future<void> closeSession({bool notifyInline = true}) async {
    final old = _session;
    final oldCallback = _inlineClosedCallback;
    _session = null;
    _inlineContext = null;
    _inlineClosedCallback = null;
    _inlineVisible = true;
    if (!_disposed) notifyListeners();
    if (notifyInline) oldCallback?.call();
    if (old != null) {
      await _disposePlayer(old.player);
    }
  }

  Future<void> _disposePlayer(Player player) {
    final future = player
        .dispose()
        .catchError((Object error) {
          debugPrint('Floating media disposal failed: $error');
        })
        .whenComplete(() => _closing = null);
    _closing = future;
    return future;
  }

  @override
  void dispose() {
    _disposed = true;
    final old = _session;
    _session = null;
    _inlineContext = null;
    _inlineClosedCallback = null;
    if (old != null) {
      unawaited(
        old.player.dispose().catchError((Object error) {
          debugPrint('Floating media disposal failed: $error');
        }),
      );
    }
    super.dispose();
  }
}

class MoyueFloatingMediaScope extends InheritedWidget {
  const MoyueFloatingMediaScope({
    required this.controller,
    required super.child,
    super.key,
  });

  final MoyueFloatingMediaController controller;

  static MoyueFloatingMediaController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MoyueFloatingMediaScope>()
      ?.controller;

  @override
  bool updateShouldNotify(MoyueFloatingMediaScope oldWidget) =>
      controller != oldWidget.controller;
}

/// Hosts a reader subtree and overlays a WeChat-style edge-docked floating
/// audio capsule or video PiP window whenever the active media card scrolls
/// out of view.
class MoyueFloatingMediaHost extends StatefulWidget {
  const MoyueFloatingMediaHost({
    required this.child,
    this.onCaptureReturnAnchor,
    this.onJumpToReturnAnchor,
    this.onInteraction,
    this.topClearance = 88,
    this.bottomClearance = 78,
    super.key,
  });

  final Widget child;
  final Object? Function()? onCaptureReturnAnchor;
  final Future<void> Function(Object? anchor)? onJumpToReturnAnchor;
  final VoidCallback? onInteraction;
  final double topClearance;
  final double bottomClearance;

  @override
  State<MoyueFloatingMediaHost> createState() => _MoyueFloatingMediaHostState();
}

class _MoyueFloatingMediaHostState extends State<MoyueFloatingMediaHost> {
  late final MoyueFloatingMediaController _controller;

  @override
  void initState() {
    super.initState();
    _controller = MoyueFloatingMediaController(
      onCaptureReturnAnchor: widget.onCaptureReturnAnchor,
      onJumpToReturnAnchor: widget.onJumpToReturnAnchor,
      onInteraction: widget.onInteraction,
    );
  }

  @override
  void didUpdateWidget(MoyueFloatingMediaHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller
      ..onCaptureReturnAnchor = widget.onCaptureReturnAnchor
      ..onJumpToReturnAnchor = widget.onJumpToReturnAnchor
      ..onInteraction = widget.onInteraction;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MoyueFloatingMediaScope(
      controller: _controller,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          _FloatingMediaOverlayLayer(
            controller: _controller,
            topClearance: widget.topClearance,
            bottomClearance: widget.bottomClearance,
          ),
        ],
      ),
    );
  }
}

class _FloatingMediaOverlayLayer extends StatefulWidget {
  const _FloatingMediaOverlayLayer({
    required this.controller,
    required this.topClearance,
    required this.bottomClearance,
  });

  final MoyueFloatingMediaController controller;
  final double topClearance;
  final double bottomClearance;

  @override
  State<_FloatingMediaOverlayLayer> createState() =>
      _FloatingMediaOverlayLayerState();
}

class _FloatingMediaOverlayLayerState extends State<_FloatingMediaOverlayLayer>
    with SingleTickerProviderStateMixin {
  static const double _audioExpandedWidth = 200;
  static const double _audioTuckedVisibleWidth = 42;
  static const double _audioHeight = 46;
  static const double _videoExpandedWidth = 168;
  static const double _videoExpandedHeight = 94.5;
  static const double _videoTuckedVisibleWidth = 40;
  static const double _videoTuckedHeight = 46;
  static const double _edgeMargin = 10;

  late final AnimationController _presence = AnimationController(
    vsync: this,
    value: widget.controller.shouldShowFloating ? 1.0 : 0.0,
  )..addStatusListener(_onPresenceStatus);

  late final CurvedAnimation _slideCurve = CurvedAnimation(
    parent: _presence,
    curve: MoyueMotion.continuityCurve,
    reverseCurve: Curves.easeInCubic,
  );

  bool _isActive = true;
  Duration _enterDuration = const Duration(milliseconds: 300);
  Duration _exitDuration = const Duration(milliseconds: 240);

  bool _dockRight = true;
  bool _userMovedDock = false;
  bool _tucked = false;
  double? _restingTop;
  double? _dragLeft;
  double? _dragTop;
  bool _dragging = false;

  bool _videoControlsVisible = false;
  Timer? _videoCtrlTimer;

  MoyueFloatingMediaSession? _boundSession;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _bindSession(widget.controller.session);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    if (!_userMovedDock) {
      _dockRight = !leftHanded;
    }
    _enterDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 300),
    );
    _exitDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 240),
    );
  }

  @override
  void activate() {
    super.activate();
    _isActive = true;
  }

  @override
  void deactivate() {
    _isActive = false;
    super.deactivate();
  }

  @override
  void didUpdateWidget(_FloatingMediaOverlayLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _bindSession(widget.controller.session);
    }
  }

  @override
  void dispose() {
    _isActive = false;
    _videoCtrlTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _unbindSession();
    _slideCurve.dispose();
    _presence.dispose();
    super.dispose();
  }

  void _onPresenceStatus(AnimationStatus status) {
    if (mounted && _isActive) setState(() {});
  }

  void _syncPresence(bool show) {
    if (!mounted || !_isActive) return;
    final duration = show ? _enterDuration : _exitDuration;
    if (duration == Duration.zero) {
      _presence.value = show ? 1.0 : 0.0;
    } else if (show) {
      _presence.animateTo(1.0, duration: duration, curve: Curves.linear);
    } else {
      _presence.animateBack(0.0, duration: duration, curve: Curves.linear);
    }
  }

  void _onControllerChanged() {
    if (!mounted || !_isActive) return;
    final next = widget.controller.session;
    if (next != _boundSession) {
      _tucked = false;
      _videoControlsVisible = false;
      _videoCtrlTimer?.cancel();
      _bindSession(next);
    }
    final show = widget.controller.shouldShowFloating && next != null;
    if (!show && _videoControlsVisible) {
      _videoCtrlTimer?.cancel();
      _videoControlsVisible = false;
    }
    if (next == null) {
      _presence.value = 0.0;
    } else {
      _syncPresence(show);
    }
    if (mounted && _isActive) setState(() {});
  }

  void _bindSession(MoyueFloatingMediaSession? session) {
    _unbindSession();
    _boundSession = session;
    if (session == null) {
      _playing = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      return;
    }
    final player = session.player;
    _playing = player.state.playing;
    _position = player.state.position;
    _duration = player.state.duration;
    _subs.addAll([
      player.stream.playing.listen((value) {
        if (mounted && _playing != value) {
          setState(() => _playing = value);
          if (!value) {
            _videoCtrlTimer?.cancel();
          } else if (_videoControlsVisible) {
            _scheduleHideVideoControls();
          }
        }
      }),
      player.stream.position.listen((value) {
        if (mounted && _position != value) setState(() => _position = value);
      }),
      player.stream.duration.listen((value) {
        if (mounted && _duration != value) setState(() => _duration = value);
      }),
    ]);
  }

  void _unbindSession() {
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    _boundSession = null;
  }

  void _scheduleHideVideoControls() {
    _videoCtrlTimer?.cancel();
    if (!_playing) return;
    _videoCtrlTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing) {
        setState(() => _videoControlsVisible = false);
      }
    });
  }

  void _revealVideoControls() {
    setState(() => _videoControlsVisible = true);
    _scheduleHideVideoControls();
  }

  String _formatShortTime(Duration value) {
    final totalSeconds = math.max(0, value.inSeconds);
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.controller.session;
    final show = widget.controller.shouldShowFloating && session != null;
    if (session == null || (!show && _presence.isDismissed)) {
      return const SizedBox.shrink();
    }

    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final screenW = size.width;
    final screenH = size.height;
    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    final isVideo =
        session.kind == DocumentMediaKind.video &&
        session.videoController != null;

    final double expandedAudioWidth = math.min(
      _audioExpandedWidth,
      screenW - 24,
    );
    final double expandedVideoWidth = math.min(
      _videoExpandedWidth,
      screenW - 24,
    );

    // When tucked in glass mode, hide the entire outer semicircle (radius =
    // height / 2) past the screen edge so the visible slice forms a clean
    // semicircle seamlessly joined to a straight rectangle flush with the bezel.
    final double boxHeight = isVideo
        ? (_tucked ? _videoTuckedHeight : _videoExpandedHeight)
        : _audioHeight;
    final double tuckBleed = inkMode ? 0.0 : boxHeight / 2;
    final double boxWidth;
    if (isVideo) {
      boxWidth = _tucked
          ? (_videoTuckedVisibleWidth + tuckBleed)
          : expandedVideoWidth;
    } else {
      boxWidth = _tucked
          ? (_audioTuckedVisibleWidth + tuckBleed)
          : expandedAudioWidth;
    }

    final minTop = padding.top + widget.topClearance;
    final maxTop = math.max(
      minTop,
      screenH - padding.bottom - widget.bottomClearance - boxHeight,
    );
    final defaultTop = (maxTop - (isVideo ? 16 : 6)).clamp(minTop, maxTop);
    final clampedTop = (_restingTop ?? defaultTop).clamp(minTop, maxTop);

    final double restingLeft;
    if (_tucked) {
      restingLeft = _dockRight
          ? (screenW - boxWidth + tuckBleed)
          : -tuckBleed;
    } else {
      restingLeft = _dockRight
          ? (screenW - boxWidth - _edgeMargin)
          : _edgeMargin;
    }

    final currentLeft = _dragging ? (_dragLeft ?? restingLeft) : restingLeft;
    final currentTop = _dragging ? (_dragTop ?? clampedTop) : clampedTop;

    final posDuration = _dragging
        ? Duration.zero
        : MoyueMotion.duration(context, const Duration(milliseconds: 280));

    final Widget floatingChild = isVideo
        ? _buildVideoFloat(
            context,
            session: session,
            width: boxWidth,
            height: boxHeight,
            tuckBleed: tuckBleed,
            inkMode: inkMode,
            reduced: reduced,
          )
        : _buildAudioFloat(
            context,
            session: session,
            width: boxWidth,
            expandedWidth: expandedAudioWidth,
            height: boxHeight,
            tuckBleed: tuckBleed,
            inkMode: inkMode,
            reduced: reduced,
          );

    // Slide purely horizontally from/to the docked left or right screen edge.
    final hiddenOffset = reduced
        ? Offset.zero
        : Offset(_dockRight ? 1.25 : -1.25, 0);

    final bool usesGlassBody = !inkMode && (!isVideo || _tucked);

    Widget animatedChild;
    if (inkMode) {
      animatedChild = Visibility(
        visible: show,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: floatingChild,
      );
    } else if (usesGlassBody) {
      animatedChild = IgnorePointer(
        ignoring: !show,
        child: SlideTransition(
          position: _slideCurve.drive(
            Tween(begin: hiddenOffset, end: Offset.zero),
          ),
          child: prism.LiquidGlassFade(
            opacity: _presence,
            child: floatingChild,
          ),
        ),
      );
    } else {
      // Expanded video PiP is a live GPU texture box (not a full GlassContainer).
      // Slide cleanly horizontally from the docked edge with gentle scale & fade
      // while keeping the live Video texture mounted until fully dismissed.
      animatedChild = IgnorePointer(
        ignoring: !show,
        child: SlideTransition(
          position: _slideCurve.drive(
            Tween(begin: hiddenOffset, end: Offset.zero),
          ),
          child: FadeTransition(
            opacity: _slideCurve,
            child: ScaleTransition(
              alignment: _dockRight
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              scale: _slideCurve.drive(
                Tween(begin: reduced ? 1.0 : 0.94, end: 1.0),
              ),
              child: floatingChild,
            ),
          ),
        ),
      );
    }

    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedPositioned(
            duration: posDuration,
            curve: MoyueMotion.continuityCurve,
            left: currentLeft,
            top: currentTop,
            width: boxWidth,
            height: boxHeight,
            child: Listener(
              onPointerDown: (_) => widget.controller.onInteraction?.call(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) {
                  widget.controller.onInteraction?.call();
                  setState(() {
                    _dragging = true;
                    _dragLeft = restingLeft;
                    _dragTop = clampedTop;
                  });
                },
                onPanUpdate: (details) {
                  setState(() {
                    _dragLeft = (_dragLeft ?? restingLeft) + details.delta.dx;
                    _dragTop = ((_dragTop ?? clampedTop) + details.delta.dy)
                        .clamp(minTop, maxTop);
                  });
                },
                onPanEnd: (details) {
                  final left = _dragLeft ?? restingLeft;
                  final top = (_dragTop ?? clampedTop).clamp(minTop, maxTop);
                  final vx = details.velocity.pixelsPerSecond.dx;
                  final centerX = left + boxWidth / 2;
                  final nextRight = vx.abs() > 420
                      ? vx > 0
                      : centerX >= screenW / 2;
                  final pushedOut = nextRight
                      ? (left + boxWidth > screenW + 24 || vx > 720)
                      : (left < -24 || vx < -720);
                  final pulledIn = _tucked && !pushedOut;
                  if (pushedOut != _tucked) {
                    HapticFeedback.selectionClick();
                  }
                  setState(() {
                    _dragging = false;
                    _dockRight = nextRight;
                    _userMovedDock = true;
                    _restingTop = top;
                    _tucked = pushedOut ? true : (pulledIn ? false : _tucked);
                    _dragLeft = null;
                    _dragTop = null;
                    if (_tucked) {
                      _videoControlsVisible = false;
                      _videoCtrlTimer?.cancel();
                    }
                  });
                },
                onPanCancel: () {
                  setState(() {
                    _dragging = false;
                    _dragLeft = null;
                    _dragTop = null;
                  });
                },
                child: animatedChild,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioFloat(
    BuildContext context, {
    required MoyueFloatingMediaSession session,
    required double width,
    required double expandedWidth,
    required double height,
    required double tuckBleed,
    required bool inkMode,
    required bool reduced,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final maxMs = _duration.inMilliseconds;
    final ratio = maxMs > 0
        ? (_position.inMilliseconds / maxMs).clamp(0.0, 1.0)
        : 0.0;
    final switchDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 200),
    );

    // Keep the expanded Row laid out at its full [expandedWidth] inside a
    // clipped OverflowBox so shrinking the pill to the tucked ear never causes
    // a RenderFlex overflow while AnimatedSwitcher fades the row out.
    final Widget expandedRow = ClipRect(
      key: const ValueKey('audio-expanded'),
      child: OverflowBox(
        alignment: _dockRight ? Alignment.centerLeft : Alignment.centerRight,
        minWidth: expandedWidth,
        maxWidth: expandedWidth,
        minHeight: height,
        maxHeight: height,
        child: _buildExpandedAudioRow(
          context,
          session: session,
          ratio: ratio,
          inkMode: inkMode,
        ),
      ),
    );

    final Widget earContent = Semantics(
      key: const ValueKey('audio-ear'),
      button: true,
      label: l10n.expandFloatingPlayer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _tucked = false);
        },
        child: Padding(
          padding: EdgeInsets.only(
            left: _dockRight ? 6 : (tuckBleed + 6),
            right: _dockRight ? (tuckBleed + 6) : 6,
          ),
          child: Center(
            child: _AudioEarWave(
              playing: _playing && !inkMode && !reduced,
              color: colors.onSurface,
            ),
          ),
        ),
      ),
    );

    final Widget innerContent = AnimatedSwitcher(
      duration: switchDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: _tucked ? earContent : expandedRow,
    );

    if (inkMode) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: _tucked
              ? (_dockRight
                    ? const BorderRadius.horizontal(left: Radius.circular(23))
                    : const BorderRadius.horizontal(right: Radius.circular(23)))
              : BorderRadius.circular(4),
          border: Border.all(color: colors.onSurface),
        ),
        clipBehavior: Clip.antiAlias,
        child: innerContent,
      );
    }

    return _glassPill(context, width, height, innerContent);
  }

  Widget _glassPill(
    BuildContext context,
    double width,
    double height,
    Widget child,
  ) {
    final style = moyuePrismRegularStyle(context);
    final radius = BorderRadius.circular(height / 2);
    if (_dragging) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: style.tint.withValues(
            alpha: (style.tint.a + 0.18).clamp(0.45, 0.88),
          ),
          borderRadius: radius,
          border: Border.all(
            color: (isDark ? Colors.white : Colors.black).withValues(
              alpha: isDark ? 0.18 : 0.08,
            ),
            width: 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
    }

    final slideHold = _presence.isAnimating
        ? Rect.fromLTRB(-width - 40, -12, width * 2 + 40, height + 12)
        : null;
    return SizedBox(
      width: width,
      height: height,
      child: prism.LiquidGlass(
        style: style,
        borderRadius: radius,
        hold: slideHold,
        steadyFrost: true,
        child: child,
      ),
    );
  }

  Widget _buildExpandedAudioRow(
    BuildContext context, {
    required MoyueFloatingMediaSession session,
    required double ratio,
    required bool inkMode,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final iconDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 220),
    );

    final playControl = Semantics(
      button: true,
      label: _playing ? l10n.pauseMedia : l10n.playAudio,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          widget.controller.onInteraction?.call();
          unawaited(session.player.playOrPause());
        },
        child: SizedBox(
          width: 34,
          height: 34,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(34, 34),
                painter: _CircularProgressRingPainter(
                  progress: ratio,
                  trackColor: colors.onSurface.withValues(alpha: 0.14),
                  fillColor: colors.onSurface,
                ),
              ),
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: colors.onSurface,
                  borderRadius: BorderRadius.circular(inkMode ? 4 : 999),
                ),
                alignment: Alignment.center,
                child: AnimatedSwitcher(
                  duration: iconDuration,
                  child: Icon(
                    _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    key: ValueKey(_playing),
                    size: 16,
                    color: colors.surface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final titleArea = Expanded(
      child: Semantics(
        button: true,
        label: l10n.jumpToMediaPosition,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(widget.controller.jumpToInline()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _duration > Duration.zero
                      ? '${_formatShortTime(_position)} / ${_formatShortTime(_duration)}'
                      : _formatShortTime(_position),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10.5,
                    height: 1.2,
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final tuckBtn = Tooltip(
      message: l10n.tuckFloatingPlayer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _tucked = true);
        },
        child: SizedBox(
          width: 24,
          height: 32,
          child: Icon(
            _dockRight
                ? Icons.chevron_right_rounded
                : Icons.chevron_left_rounded,
            size: 18,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );

    final closeBtn = Tooltip(
      message: l10n.closeFloatingPlayer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(widget.controller.closeSession()),
        child: SizedBox(
          width: 24,
          height: 32,
          child: Icon(
            Icons.close_rounded,
            size: 15,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );

    return Padding(
      key: const ValueKey('audio-expanded'),
      padding: EdgeInsets.only(
        left: _dockRight ? 6 : 4,
        right: _dockRight ? 4 : 6,
      ),
      child: Row(
        children: _dockRight
            ? [playControl, titleArea, tuckBtn, closeBtn]
            : [closeBtn, tuckBtn, titleArea, playControl],
      ),
    );
  }

  Widget _buildVideoFloat(
    BuildContext context, {
    required MoyueFloatingMediaSession session,
    required double width,
    required double height,
    required double tuckBleed,
    required bool inkMode,
    required bool reduced,
  }) {
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final maxMs = _duration.inMilliseconds;
    final ratio = maxMs > 0
        ? (_position.inMilliseconds / maxMs).clamp(0.0, 1.0)
        : 0.0;

    if (_tucked) {
      final earContent = Semantics(
        button: true,
        label: l10n.expandFloatingPlayer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _tucked = false);
            _revealVideoControls();
          },
          child: Padding(
            padding: EdgeInsets.only(
              left: _dockRight ? 6 : (tuckBleed + 6),
              right: _dockRight ? (tuckBleed + 6) : 6,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _dockRight
                      ? Icons.chevron_left_rounded
                      : Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.onSurface,
                ),
                const SizedBox(width: 2),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _playing
                        ? colors.onSurface
                        : colors.onSurfaceVariant.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      if (inkMode) {
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: _dockRight
                ? BorderRadius.horizontal(left: Radius.circular(height / 2))
                : BorderRadius.horizontal(right: Radius.circular(height / 2)),
            border: Border.all(color: colors.onSurface),
          ),
          child: earContent,
        );
      }

      return _glassPill(context, width, height, earContent);
    }

    final radius = inkMode ? 4.0 : 14.0;
    final fadeDuration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 200),
    );
    final videoGlassStyle = moyueVideoGlassStyle(context);

    Widget miniOrb({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      double size = 26,
      double iconSize = 14,
    }) {
      if (inkMode) {
        return Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: colors.onSurface),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: iconSize, color: colors.onSurface),
            ),
          ),
        );
      }
      return _FloatingPipGlassOrb(
        icon: icon,
        iconSize: iconSize,
        label: label,
        size: size,
        reduced: reduced,
        style: videoGlassStyle,
        onTap: onTap,
      );
    }

    final Widget controlsStack = Stack(
      children: [
        Positioned(
          top: 6,
          left: 6,
          child: miniOrb(
            icon: Icons.close_rounded,
            label: l10n.closeFloatingPlayer,
            onTap: () => unawaited(widget.controller.closeSession()),
          ),
        ),
        Positioned(
          top: 6,
          right: 36,
          child: miniOrb(
            icon: Icons.north_east_rounded,
            label: l10n.jumpToMediaPosition,
            onTap: () => unawaited(widget.controller.jumpToInline()),
          ),
        ),
        Positioned(
          top: 6,
          right: 6,
          child: miniOrb(
            icon: _dockRight
                ? Icons.chevron_right_rounded
                : Icons.chevron_left_rounded,
            label: l10n.tuckFloatingPlayer,
            iconSize: 16,
            onTap: () {
              HapticFeedback.selectionClick();
              _videoCtrlTimer?.cancel();
              setState(() {
                _videoControlsVisible = false;
                _tucked = true;
              });
            },
          ),
        ),
        Center(
          child: miniOrb(
            icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            label: _playing ? l10n.pauseMedia : l10n.playVideo,
            size: 36,
            iconSize: 20,
            onTap: () {
              unawaited(session.player.playOrPause());
              _revealVideoControls();
            },
          ),
        ),
      ],
    );

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: inkMode ? colors.surface : const Color(0xFF171614),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: inkMode
              ? colors.onSurface
              : Colors.white.withValues(alpha: 0.22),
        ),
        boxShadow: inkMode
            ? null
            : const [
                BoxShadow(
                  color: Color(0x52000000),
                  blurRadius: 24,
                  offset: Offset(0, 10),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(math.max(0, radius - 1.0)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (session.videoController != null)
              Video(
                controller: session.videoController!,
                controls: NoVideoControls,
                pauseUponEnteringBackgroundMode: false,
              ),
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                widget.controller.onInteraction?.call();
                if (_videoControlsVisible) {
                  _videoCtrlTimer?.cancel();
                  setState(() => _videoControlsVisible = false);
                } else {
                  _revealVideoControls();
                }
              },
              child: const SizedBox.expand(),
            ),
            IgnorePointer(
              ignoring: !_videoControlsVisible,
              child: inkMode
                  ? AnimatedOpacity(
                      opacity: _videoControlsVisible ? 1.0 : 0.0,
                      duration: fadeDuration,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.72),
                        ),
                        child: controlsStack,
                      ),
                    )
                  : TweenAnimationBuilder<double>(
                      tween: Tween<double>(
                        end: _videoControlsVisible ? 1.0 : 0.0,
                      ),
                      duration: fadeDuration,
                      curve: Curves.easeOutCubic,
                      builder: (context, fade, child) {
                        if (fade <= 0.001) return const SizedBox.shrink();
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.27 * fade),
                          ),
                          child: MoyueLiveGlassFadeScope(
                            fade: fade,
                            child: child!,
                          ),
                        );
                      },
                      child: controlsStack,
                    ),
            ),
            Positioned(
              left: inkMode ? 6 : 10,
              right: inkMode ? 6 : 10,
              bottom: inkMode ? 4 : 6,
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(inkMode ? 1 : 999),
                  child: Container(
                    height: 3,
                    color: inkMode
                        ? colors.onSurface.withValues(alpha: 0.20)
                        : Colors.white.withValues(alpha: 0.24),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: ratio,
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: inkMode ? colors.onSurface : Colors.white,
                          borderRadius: BorderRadius.circular(
                            inkMode ? 1 : 999,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FloatingPipGlassOrb extends StatefulWidget {
  const _FloatingPipGlassOrb({
    required this.icon,
    required this.iconSize,
    required this.label,
    required this.size,
    required this.reduced,
    required this.style,
    required this.onTap,
  });

  final IconData icon;
  final double iconSize;
  final String label;
  final double size;
  final bool reduced;
  final prism.LiquidGlassStyle style;
  final VoidCallback onTap;

  @override
  State<_FloatingPipGlassOrb> createState() => _FloatingPipGlassOrbState();
}

class _FloatingPipGlassOrbState extends State<_FloatingPipGlassOrb> {
  int? _activePointer;

  void _onDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    setState(() => _activePointer = event.pointer);
  }

  void _onEnd(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    setState(() => _activePointer = null);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onTap,
      child: prism.ElasticPress(
        enabled: !widget.reduced,
        maxGrowth: 4,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onDown,
          onPointerUp: _onEnd,
          onPointerCancel: _onEnd,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: widget.onTap,
            child: SizedBox.square(
              dimension: widget.size,
              child: MoyueLiveLiquidGlass(
                style: widget.style,
                borderRadius: BorderRadius.circular(widget.size / 2),
                pressed: _activePointer != null,
                child: Center(
                  child: Icon(
                    widget.icon,
                    size: widget.iconSize,
                    color: Colors.white,
                    shadows: const [
                      Shadow(color: Color(0x66000000), blurRadius: 4),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CircularProgressRingPainter extends CustomPainter {
  const _CircularProgressRingPainter({
    required this.progress,
    required this.trackColor,
    required this.fillColor,
  });

  final double progress;
  final Color trackColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 2.6) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0.001) return;
    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      fillPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CircularProgressRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.fillColor != fillColor;
}

class _AudioEarWave extends StatefulWidget {
  const _AudioEarWave({required this.playing, required this.color});

  final bool playing;
  final Color color;

  @override
  State<_AudioEarWave> createState() => _AudioEarWaveState();
}

class _AudioEarWaveState extends State<_AudioEarWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _controller.repeat();
  }

  @override
  void didUpdateWidget(_AudioEarWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.playing && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value * 2 * math.pi;
        double barHeight(double phase) => widget.playing
            ? 5.0 + 9.0 * (0.5 + 0.5 * math.sin(t + phase))
            : 8.0;
        return SizedBox(
          height: 16,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(barHeight(0.0)),
              const SizedBox(width: 2.5),
              _bar(barHeight(2.1)),
              const SizedBox(width: 2.5),
              _bar(barHeight(4.2)),
            ],
          ),
        );
      },
    );
  }

  Widget _bar(double h) => Container(
    width: 2.8,
    height: h,
    decoration: BoxDecoration(
      color: widget.color,
      borderRadius: BorderRadius.circular(99),
    ),
  );
}
