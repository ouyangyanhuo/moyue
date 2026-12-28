part of 'library_page.dart';

/// VSync-locked edge auto-scroller driven by [Ticker] so 60/90/120Hz screens
/// scroll smoothly without timer-phase jitter during long drags.
class _DragEdgeAutoScroller {
  _DragEdgeAutoScroller(this.controller, TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick);
  }

  final ScrollController controller;
  late final Ticker _ticker;
  Duration? _lastElapsed;
  double _velocityPxPerSec = 0;

  void update({
    required double globalY,
    required double topThreshold,
    required double bottomThreshold,
  }) {
    const zoneExtent = 68.0;
    const maxVelocity = 720.0;
    if (globalY < topThreshold) {
      final ratio = ((topThreshold - globalY) / zoneExtent).clamp(0.25, 1.0);
      _velocityPxPerSec = -maxVelocity * ratio;
    } else if (globalY > bottomThreshold) {
      final ratio = ((globalY - bottomThreshold) / zoneExtent).clamp(0.25, 1.0);
      _velocityPxPerSec = maxVelocity * ratio;
    } else {
      stop();
      return;
    }
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final previous = _lastElapsed;
    _lastElapsed = elapsed;
    if (previous == null || !controller.hasClients || _velocityPxPerSec == 0) {
      return;
    }
    final dt = ((elapsed - previous).inMicroseconds / 1000000.0).clamp(
      0.0,
      0.05,
    );
    if (dt <= 0) return;
    final position = controller.position;
    final next = (position.pixels + _velocityPxPerSec * dt).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((next - position.pixels).abs() >= 0.25) {
      controller.jumpTo(next);
    }
  }

  void stop() {
    if (_ticker.isActive) _ticker.stop();
    _lastElapsed = null;
    _velocityPxPerSec = 0;
  }

  void dispose() {
    _ticker.dispose();
  }
}

/// Pure GPU-composited micro-motion for rows reacting to an active drag:
/// - Neighbors around an insertion gap gently part (±3px via TransformLayer)
/// - Folder targeted for drop-inside softly swells to 1.015x (TransformLayer)
/// - Animated insertion hairline fades and extends cleanly without layout reflow
///
/// Allocates zero [AnimationController]s and zero compositor layers on idle
/// rows while keeping the widget tree shape strictly constant so an active
/// [LongPressDraggable] is never unmounted.
class _ReorderRowMotion extends StatefulWidget {
  const _ReorderRowMotion({
    required this.shift,
    required this.swell,
    required this.showLeadingLine,
    required this.showTrailingLine,
    required this.child,
    this.horizontal = false,
  });

  final double shift;
  final bool horizontal;
  final bool swell;
  final bool showLeadingLine;
  final bool showTrailingLine;
  final Widget child;

  @override
  State<_ReorderRowMotion> createState() => _ReorderRowMotionState();
}

class _ReorderRowMotionState extends State<_ReorderRowMotion>
    with SingleTickerProviderStateMixin {
  static const Duration _motionDuration = Duration(milliseconds: 120);

  AnimationController? _controller;
  double _fromShift = 0.0;
  double _toShift = 0.0;
  double _fromScale = 1.0;
  double _toScale = 1.0;
  bool _initialized = false;

  double _currentShift() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return _toShift;
    final t = Curves.easeOutCubic.transform(controller.value);
    return _fromShift + (_toShift - _fromShift) * t;
  }

  double _currentScale() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return _toScale;
    final t = Curves.easeOutCubic.transform(controller.value);
    return _fromScale + (_toScale - _fromScale) * t;
  }

  void _syncTargets({required bool animate}) {
    final motionDisabled =
        MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
    final targetShift = motionDisabled ? 0.0 : widget.shift;
    final targetScale = (!motionDisabled && widget.swell) ? 1.02 : 1.0;
    if (targetShift == _toShift && targetScale == _toScale) return;

    if (!animate || motionDisabled) {
      _fromShift = _toShift = targetShift;
      _fromScale = _toScale = targetScale;
      _controller?.value = 1;
      return;
    }

    _fromShift = _currentShift();
    _fromScale = _currentScale();
    _toShift = targetShift;
    _toScale = targetScale;
    final controller = _controller ??= AnimationController(
      vsync: this,
      duration: _motionDuration,
    );
    controller.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTargets(animate: _initialized);
    _initialized = true;
  }

  @override
  void didUpdateWidget(covariant _ReorderRowMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shift != widget.shift ||
        oldWidget.swell != widget.swell ||
        oldWidget.horizontal != widget.horizontal) {
      _syncTargets(animate: true);
    }
  }

  ({Offset offset, double scale}) _resolveTransform() {
    final shift = _currentShift();
    final scale = _currentScale();
    if (shift == 0.0 && scale == 1.0) {
      return const (offset: Offset.zero, scale: 1.0);
    }
    return (
      offset: widget.horizontal ? Offset(shift, 0) : Offset(0, shift),
      scale: scale,
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ReorderInsertionOverlay(
      showLeading: widget.showLeadingLine,
      showTrailing: widget.showTrailingLine,
      horizontal: widget.horizontal,
      child: MoyueCompositorTransform(
        listenable: _controller ?? kAlwaysCompleteAnimation,
        resolve: _resolveTransform,
        alwaysComposite: false,
        child: widget.child,
      ),
    );
  }
}

class _ReorderInsertionOverlay extends StatelessWidget {
  const _ReorderInsertionOverlay({
    required this.showLeading,
    required this.showTrailing,
    required this.child,
    this.horizontal = false,
  });

  final bool showLeading;
  final bool showTrailing;
  final bool horizontal;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!showLeading && !showTrailing) {
      // Always keep the same Stack wrapper around child so toggling insertion
      // lines never reparents or unmounts stateful descendants.
      return Stack(clipBehavior: Clip.none, children: [child]);
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final lineColor = inkMode ? colors.onSurface : colors.primary;

    Widget dot() => Container(
      width: 6.5,
      height: 6.5,
      decoration: BoxDecoration(color: lineColor, shape: BoxShape.circle),
    );

    Widget indicator({required bool leading}) {
      if (horizontal) {
        final bar = Column(
          key: ValueKey(
            leading ? 'reorder-insert-line-left' : 'reorder-insert-line-right',
          ),
          children: [
            if (!inkMode) dot(),
            Expanded(
              child: Container(
                width: 2.5,
                decoration: BoxDecoration(
                  color: lineColor,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
            ),
            if (!inkMode) dot(),
          ],
        );
        return Positioned(
          top: 8,
          bottom: 8,
          left: leading ? -8.5 : null,
          right: leading ? null : -8.5,
          child: IgnorePointer(
            child: inkMode || reduced
                ? bar
                : TweenAnimationBuilder<double>(
                    key: ValueKey(
                      leading ? 'anim-line-left' : 'anim-line-right',
                    ),
                    tween: Tween<double>(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 120),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, built) => Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scaleY: 0.78 + 0.22 * t,
                        alignment: Alignment.center,
                        child: built,
                      ),
                    ),
                    child: bar,
                  ),
          ),
        );
      }
      final bar = Row(
        key: ValueKey(
          leading ? 'reorder-insert-line-top' : 'reorder-insert-line-bottom',
        ),
        children: [
          if (!inkMode) dot(),
          Expanded(
            child: Container(
              height: 2.5,
              decoration: BoxDecoration(
                color: lineColor,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
          ),
          if (!inkMode) dot(),
        ],
      );
      return Positioned(
        left: 10,
        right: 10,
        top: leading ? -2 : null,
        bottom: leading ? null : -3,
        child: IgnorePointer(
          child: inkMode || reduced
              ? bar
              : TweenAnimationBuilder<double>(
                  key: ValueKey(leading ? 'anim-line-top' : 'anim-line-bottom'),
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, built) => Opacity(
                    opacity: t,
                    child: Transform.scale(
                      scaleX: 0.84 + 0.16 * t,
                      alignment: Alignment.center,
                      child: built,
                    ),
                  ),
                  child: bar,
                ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (showLeading) indicator(leading: true),
        if (showTrailing) indicator(leading: false),
      ],
    );
  }
}

/// Renders subtle stacked paper layers and a crisp count badge when dragging
/// multiple selected items together.
class _DragFeedbackStack extends StatelessWidget {
  const _DragFeedbackStack({
    required this.count,
    required this.child,
    this.danger = false,
    this.showBottomBar = true,
    this.borderRadius,
  });

  final int count;
  final bool danger;
  final bool showBottomBar;
  final BorderRadius? borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 1) return child;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final layers = math.min(count - 1, 2);
    final layerRadius = borderRadius ?? BorderRadius.circular(inkMode ? 4 : 12);
    final barColor = danger && !inkMode
        ? colors.error
        : inkMode
        ? colors.onSurface
        : colors.primary;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var i = layers; i >= 1; i--)
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(i * 4.5, i * 5.5),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: inkMode
                      ? colors.surface
                      : colors.surfaceContainerHigh.withValues(
                          alpha: i == 1 ? 0.92 : 0.78,
                        ),
                  borderRadius: layerRadius,
                  border: Border.all(
                    color: inkMode
                        ? colors.onSurface.withValues(alpha: 0.5)
                        : colors.outlineVariant.withValues(alpha: 0.65),
                    width: 0.8,
                  ),
                ),
                child: showBottomBar
                    ? Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
                          child: Container(
                            height: 2,
                            decoration: BoxDecoration(
                              color: barColor.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
            ),
          ),
        child,
        Positioned(
          top: -8,
          right: -6,
          child: AnimatedContainer(
            key: const ValueKey('drag-selection-count-badge'),
            duration: inkMode
                ? Duration.zero
                : const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: danger && !inkMode
                  ? colors.error
                  : inkMode
                  ? colors.onSurface
                  : colors.primary,
              borderRadius: BorderRadius.circular(13),
              boxShadow: inkMode
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            alignment: Alignment.center,
            child: Text(
              '$count',
              style: theme.textTheme.labelMedium?.copyWith(
                color: danger && !inkMode
                    ? colors.onError
                    : inkMode
                    ? colors.surface
                    : colors.onPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Flutter reads [data] when it creates the drag avatar. Snapshot the current
/// selection then so building or scrolling a row needs no selection scan.
class _DeferredLongPressDraggable<T extends Object>
    extends LongPressDraggable<T> {
  _DeferredLongPressDraggable({
    required this.buildData,
    required super.child,
    required super.feedback,
    this.onDragStartMetrics,
    super.delay = const Duration(milliseconds: 280),
    super.childWhenDragging,
    super.hapticFeedbackOnStart,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.onDragCompleted,
    super.onDraggableCanceled,
    super.maxSimultaneousDrags = 1,
  }) : super(
         dragAnchorStrategy: (draggable, context, position) {
           final raw = childDragAnchorStrategy(draggable, context, position);
           final box = context.findRenderObject();
           final width = box is RenderBox && box.hasSize
               ? box.size.width
               : null;
           // Compensate for PaperSelectableRow's 3px vertical outer padding so
           // the elevated feedback card spawns at the exact visual Y of the row.
           final aligned = Offset(raw.dx, math.max(0.0, raw.dy - 3.0));
           onDragStartMetrics?.call(aligned, width, position);
           return aligned;
         },
       );

  final T Function() buildData;
  final void Function(Offset offset, double? width, Offset globalPosition)?
  onDragStartMetrics;

  @override
  T get data => buildData();
}

/// Lifts a dragged card smoothly to `1.02x` with gentle horizontal velocity
/// micro-tilt, morphs into a compact paper slip pill when approaching the
/// bottom Drop Dock so drop targets stay unobstructed, and caches the card in
/// a [RepaintBoundary] for fluid fingertip tracking.
class _DragFeedbackAvatar extends StatelessWidget {
  const _DragFeedbackAvatar({
    required this.avatarState,
    required this.count,
    required this.fullWidth,
    required this.anchorOffset,
    required this.compactTitle,
    required this.buildFullCard,
  });

  final ValueListenable<_DragAvatarState> avatarState;
  final int count;
  final double fullWidth;
  final Offset anchorOffset;
  final String compactTitle;
  final Widget Function(bool dangerBar) buildFullCard;

  static const double _compactWidth = 204.0;

  @override
  Widget build(BuildContext context) {
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    return ValueListenableBuilder<_DragAvatarState>(
      valueListenable: avatarState,
      builder: (context, state, _) {
        final compact = !inkMode && state.compact;
        final targetScale = inkMode || reduced
            ? 1.0
            : state.armedDelete
            ? 0.88
            : state.armedMove
            ? 0.92
            : compact
            ? 0.96
            : 1.02;
        final compactDx = compact
            ? (anchorOffset.dx - _compactWidth * 0.5)
                  .clamp(0.0, math.max(0.0, fullWidth - _compactWidth))
                  .toDouble()
            : 0.0;
        final compactDy = compact
            ? (anchorOffset.dy - 36.0).clamp(-20.0, 48.0).toDouble()
            : 0.0;

        final cardBody = compact
            ? _CompactDragSlip(
                title: compactTitle,
                count: count,
                danger: state.armedDelete,
              )
            : SizedBox(
                width: fullWidth,
                child: buildFullCard(state.armedDelete),
              );

        final stacked = RepaintBoundary(
          key: const ValueKey('drag-feedback-repaint-boundary'),
          child: _DragFeedbackStack(
            count: count,
            danger: state.armedDelete,
            showBottomBar: !compact,
            borderRadius: compact ? BorderRadius.circular(24) : null,
            child: cardBody,
          ),
        );

        if (inkMode || reduced) {
          return stacked;
        }

        return TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 1.0, end: targetScale),
          duration: MoyueMotion.duration(
            context,
            const Duration(milliseconds: 170),
          ),
          curve: Curves.easeOutCubic,
          builder: (context, scale, child) => AnimatedContainer(
            duration: MoyueMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: Curves.easeOutCubic,
            transform: Matrix4.identity()
              ..translateByDouble(compactDx, compactDy, 0.0, 1.0),
            child: Transform.rotate(
              angle: state.tiltRad,
              child: Transform.scale(scale: scale, child: child),
            ),
          ),
          child: stacked,
        );
      },
    );
  }
}

class _CompactDragSlip extends StatelessWidget {
  const _CompactDragSlip({
    required this.title,
    required this.count,
    required this.danger,
  });

  final String title;
  final int count;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final zh = context.l10n.localeName.startsWith('zh');

    return Material(
      key: const ValueKey('drag-compact-slip'),
      color: dark ? colors.surfaceContainerHigh : colors.surfaceContainerLowest,
      elevation: 8,
      shadowColor: danger
          ? colors.error.withValues(alpha: 0.26)
          : Colors.black.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: danger
              ? colors.error
              : colors.onSurface.withValues(alpha: dark ? 0.20 : 0.15),
          width: danger ? 1.25 : 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: _DragFeedbackAvatar._compactWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (count > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    zh ? '共 $count 项已打包' : '$count items bundled',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DragBarReveal extends StatelessWidget {
  const _DragBarReveal({
    required this.inkMode,
    required this.reduced,
    required this.child,
  });

  final bool inkMode;
  final bool reduced;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (inkMode) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduced
          ? MoyueMotion.reducedFade
          : MoyueMotion.duration(context, const Duration(milliseconds: 220)),
      curve: MoyueMotion.continuityCurve,
      builder: (context, t, builtChild) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        alwaysIncludeSemantics: true,
        child: reduced
            ? builtChild
            : Transform.translate(
                offset: Offset(0, (1.0 - t) * 14.0),
                child: builtChild,
              ),
      ),
      child: child,
    );
  }
}

class _HeaderGlassTextPill extends StatelessWidget {
  const _HeaderGlassTextPill({
    required this.label,
    required this.inkMode,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool inkMode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(inkMode ? 6 : 21);
    final content = InkWell(
      onTap: onPressed,
      borderRadius: radius,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.onSurface,
            ),
          ),
        ),
      ),
    );

    return MoyueGlassSurface(
      height: 42,
      inkHeight: 40,
      inkMode: inkMode,
      wrapGlassMaterial: true,
      child: content,
    );
  }
}

class _SelectionBarAction {
  const _SelectionBarAction({
    this.key,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onPressed,
    this.destructive = false,
  });

  final Key? key;
  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onPressed;
  final bool destructive;
}

/// Thumb-reachable bottom Liquid Glass action bar shown in multi-select mode,
/// anchored in the exact same bottom slot as the Dock and Magnetic Drop Dock.
class _SelectionGlassBar extends StatelessWidget {
  const _SelectionGlassBar({
    required this.inkMode,
    required this.actions,
    super.key,
  });

  final bool inkMode;
  final List<_SelectionBarAction> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in actions)
            Semantics(
              key: action.key,
              button: true,
              label: action.semanticLabel,
              excludeSemantics: true,
              child: Tooltip(
                message: action.semanticLabel,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: action.onPressed,
                    borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            action.icon,
                            size: 18,
                            color: action.destructive && !inkMode
                                ? colors.error
                                : colors.onSurface,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            action.label,
                            maxLines: 1,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: action.destructive && !inkMode
                                  ? colors.error
                                  : colors.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return MoyueGlassSurface(
      height: 58,
      inkHeight: 54,
      inkMode: inkMode,
      inkBorderWidth: 1.2,
      holdMargin: const EdgeInsets.symmetric(vertical: 16),
      fallbackWidth: 280,
      child: row,
    );
  }
}

class _MagneticDropZone extends StatelessWidget {
  const _MagneticDropZone({
    required this.inkMode,
    required this.icon,
    required this.label,
    required this.active,
    this.proximity = false,
    this.destructive = false,
    this.height = 58,
  });

  final bool inkMode;
  final IconData icon;
  final String label;
  final bool active;
  final bool proximity;
  final bool destructive;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = moyueReduceMotionOf(context);
    final radiusValue = inkMode ? 6.0 : height * 0.5;
    final radius = BorderRadius.circular(radiusValue);
    final duration = inkMode || reduced
        ? Duration.zero
        : moyueMotionDuration(context, const Duration(milliseconds: 170));

    final Color foreground;
    final Color fillOverlay;
    final Color borderColor;
    if (inkMode) {
      foreground = active ? colors.surface : colors.onSurface;
      fillOverlay = active ? colors.onSurface : colors.surface;
      borderColor = colors.onSurface;
    } else if (destructive) {
      foreground = active ? colors.onError : colors.error;
      fillOverlay = active ? colors.error : Colors.transparent;
      borderColor = active
          ? colors.error
          : colors.error.withValues(alpha: proximity ? 0.42 : 0.24);
    } else {
      foreground = active ? colors.primary : colors.onSurface;
      fillOverlay = active
          ? colors.primary.withValues(alpha: 0.16)
          : Colors.transparent;
      borderColor = active ? colors.primary : Colors.transparent;
    }

    final inner = AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: fillOverlay,
        borderRadius: radius,
        border: Border.all(
          color: borderColor,
          width: inkMode ? 1.2 : (active || destructive ? 1.1 : 0.0),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedRotation(
            turns: destructive && !inkMode && !reduced
                ? (active ? -0.045 : (proximity ? -0.02 : 0.0))
                : 0.0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: Icon(icon, size: 19, color: foreground),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );

    final capsule = inkMode
        ? inner
        : MoyueGlassSurface(
            height: height,
            inkMode: false,
            holdMargin: const EdgeInsets.symmetric(vertical: 16),
            fallbackWidth: 180,
            child: inner,
          );

    final targetScale = inkMode || reduced
        ? 1.0
        : active
        ? 1.045
        : proximity
        ? 1.02
        : 1.0;

    return AnimatedScale(
      scale: targetScale,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: capsule,
    );
  }
}

class _DragGlassPill extends StatelessWidget {
  const _DragGlassPill({
    required this.inkMode,
    required this.children,
    this.height = 46,
  });

  final bool inkMode;
  final List<Widget> children;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dividerColor = inkMode
        ? colors.onSurface.withValues(alpha: 0.35)
        : colors.outlineVariant.withValues(alpha: 0.65);

    final rowChildren = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rowChildren.add(
          Center(child: Container(width: 0.6, height: 18, color: dividerColor)),
        );
      }
      rowChildren.add(children[i]);
    }
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rowChildren,
    );

    return MoyueGlassSurface(
      height: height,
      inkMode: inkMode,
      inkBorderRadius: 4,
      inkBorderWidth: 1.0,
      wrapInkMaterial: false,
      holdMargin: const EdgeInsets.symmetric(vertical: 16),
      fallbackWidth: 240,
      child: content,
    );
  }
}

class _DragPillSegment extends StatelessWidget {
  const _DragPillSegment({
    required this.icon,
    required this.label,
    required this.active,
  });

  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final foreground = active && !inkMode ? colors.primary : colors.onSurface;
    final iconColor = active
        ? (inkMode ? colors.onSurface : colors.primary)
        : colors.onSurfaceVariant;
    final activeBg = inkMode
        ? colors.onSurface.withValues(alpha: 0.14)
        : colors.primary.withValues(alpha: 0.14);
    return AnimatedContainer(
      duration: inkMode
          ? Duration.zero
          : moyueMotionDuration(context, const Duration(milliseconds: 120)),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: active ? activeBg : Colors.transparent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 17, color: iconColor),
          const SizedBox(width: 6),
          Text(
            label,
            maxLines: 1,
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderMovePayload {
  const _FolderMovePayload({
    required this.sourceRoot,
    this.documents = const [],
    this.directories = const [],
  });

  final LibraryFolder sourceRoot;
  final List<ReadingDocument> documents;
  final List<String> directories;

  bool isBlockedSubtree(LibraryFolder root, String logicalPath) {
    if (root.id != sourceRoot.id) return false;
    for (final directory in directories) {
      if (logicalPath == directory || logicalPath.startsWith('$directory/')) {
        return true;
      }
    }
    return false;
  }

  bool canMoveTo(MoveDestination target) {
    if (target.isLibrary) {
      return documents.isNotEmpty || directories.isNotEmpty;
    }
    final targetFolder = target.folder!;
    if (targetFolder.id != sourceRoot.id) {
      return documents.isNotEmpty || directories.isNotEmpty;
    }
    if (isBlockedSubtree(targetFolder, target.logicalPath)) return false;
    final hasMovableDirectory = directories.any((directory) {
      final slash = directory.lastIndexOf('/');
      final parent = slash < 0 ? '' : directory.substring(0, slash);
      return parent != target.logicalPath;
    });
    final hasMovableDocument = documents.any((document) {
      final logicalPath = document.logicalPath ?? '';
      final slash = logicalPath.lastIndexOf('/');
      final parent = slash < 0 ? '' : logicalPath.substring(0, slash);
      return document.folderId != targetFolder.id ||
          parent != target.logicalPath;
    });
    return hasMovableDirectory || hasMovableDocument;
  }
}

class _LibraryMovePayload {
  const _LibraryMovePayload({required this.documents, required this.folders});

  final List<ReadingDocument> documents;
  final List<LibraryFolder> folders;

  bool isBlockedSubtree(LibraryFolder root, String logicalPath) =>
      folders.any((folder) => folder.id == root.id);

  bool canMoveTo(MoveDestination target) {
    if (target.isLibrary) return false;
    final targetFolder = target.folder!;
    if (isBlockedSubtree(targetFolder, target.logicalPath)) return false;
    return documents.isNotEmpty || folders.isNotEmpty;
  }
}

void _showDeleteFailureNotice(
  BuildContext context, {
  required int total,
  required int failed,
}) {
  if (!context.mounted || failed <= 0) return;
  final completed = total - failed;
  showMoyueSnackBar(
    context,
    completed <= 0
        ? context.l10n.deleteOperationFailed
        : context.l10n.deletePartiallyFailed(completed, failed),
  );
}

Future<void> _showNotice(
  BuildContext context,
  String title,
  String message,
) async {
  showMoyueSnackBar(context, message, title: title);
}

class _LibraryLoadingPlaceholder extends StatelessWidget {
  const _LibraryLoadingPlaceholder({this.horizontalInset = 28.0});

  final double horizontalInset;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.onSurface.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(6),
      ),
    );
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalInset,
          4,
          horizontalInset,
          12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final width in const [156.0, 195.0, 124.0, 178.0])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    bar(40, 40),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          bar(width, 12),
                          const SizedBox(height: 8),
                          bar(84, 8),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
