import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/models/book_models.dart';

/// Pure geometric solver for cylindrical EPUB page curl.
///
/// The fold crease is the perpendicular bisector of the line segment from the
/// resting [corner] to the dragged [touch] point, with left-spine clamping so
/// the binding edge never detaches from the viewport.
class EpubCurlGeometry {
  EpubCurlGeometry({
    required this.size,
    required Offset corner,
    required Offset touch,
  }) : assert(corner != touch),
       midpoint = (corner + touch) / 2,
       _halfDistance = (corner - touch).distance / 2,
       normal = (corner - touch) / (corner - touch).distance;

  final Size size;
  final Offset midpoint;
  final Offset normal;
  final double _halfDistance;

  /// Maximum cylindrical roll radius scales with the viewport's shortest side.
  static double maxCurlRadius(Size size) => size.shortestSide * 0.10;

  /// Parabolic lift trajectory for tap-to-turn so corners lift gracefully and
  /// flatten cleanly to zero curvature at both endpoints.
  static Offset tapTouch(
    Size size,
    double progress, {
    required bool backward,
    required bool fromTop,
  }) {
    final t = (backward ? 1.0 - progress : progress).clamp(0.0, 1.0);
    final lift = size.shortestSide * 0.26 * 4.0 * t * (1.0 - t);
    final x = size.width * (1.0 - 2.0 * t);
    final y = fromTop ? lift : size.height - lift;
    return Offset(x, y);
  }

  /// Flattens vertical tilt faster than horizontal settle so the diagonal
  /// crease dissolves naturally before the final frame.
  static Offset settleTouch(
    Offset from,
    Offset to,
    double t, {
    required bool unfolded,
  }) {
    final point = Offset.lerp(from, to, t)!;
    if (!unfolded) return point;
    return Offset(point.dx, to.dy + (point.dy - to.dy) * (1.0 - t));
  }

  /// Constrains a dragged corner [touch] so the crease always leaves enough
  /// clearance to the left binding edge.
  static Offset constrainTouch(Size size, Offset corner, Offset touch) {
    final maxR = maxCurlRadius(size);
    final side = corner.dx == 0 ? 1.0 : -1.0;
    final inward = ((touch.dx - corner.dx) * side).clamp(
      0.0,
      math.max(0.0, 2.0 * (size.width - maxR)),
    );
    final smallBend = math.sqrt(1.5 * size.width * inward);
    final distLimit = smallBend <= 6.0 * maxR
        ? smallBend
        : math.sqrt(maxR * maxR + 2.0 * size.width * inward) - maxR;
    final heightLimit = math.min(
      size.shortestSide,
      math.sqrt(math.max(0.0, distLimit * distLimit - inward * inward)),
    );
    return Offset(
      corner.dx + side * inward,
      touch.dy
          .clamp(
            math.max(0.0, corner.dy - heightLimit),
            math.min(size.height, corner.dy + heightLimit),
          )
          .toDouble(),
    );
  }

  /// Maps a live finger coordinate to the effective free-edge curl touch point.
  ///
  /// When [edgeCurl] is true (drag started near the middle vertical band), the
  /// sheet rolls smoothly across the page with gentle tilt constrained to the
  /// binding spine; otherwise it curls from the upper or lower corner.
  static Offset dragTouch(
    Size size,
    Offset corner,
    Offset finger, {
    required bool edgeCurl,
  }) {
    if (edgeCurl) {
      final x = finger.dx.clamp(-size.width, size.width).toDouble();
      final tilt = (size.width - x) * 0.20;
      final reach = math.max(0.0, size.width * size.width - x * x);
      final low =
          size.height -
          math.sqrt(reach + math.pow(size.height - corner.dy, 2));
      final high = math.sqrt(reach + corner.dy * corner.dy);
      final y = (corner.dy + (finger.dy - corner.dy).clamp(-tilt, tilt))
          .clamp(math.max(0.0, low), math.min(size.height, high))
          .toDouble();
      return Offset(x, y);
    }
    return constrainTouch(size, corner, finger);
  }

  double _signedDistance(Offset point) =>
      (point - midpoint).dx * normal.dx + (point - midpoint).dy * normal.dy;

  /// Effective cylindrical roll radius at the current fold position, tapering
  /// cleanly to zero near rest, the left spine, and full completion.
  double get curlRadius {
    final spineX = normal.dx > 0 ? 0.0 : size.width;
    final spineClearance = -math.max(
      _signedDistance(Offset(spineX, 0)),
      _signedDistance(Offset(spineX, size.height)),
    );
    final farCorner = Offset(
      normal.dx > 0 ? size.width : 0.0,
      normal.dy > 0 ? size.height : 0.0,
    );
    final cornerClearance = _signedDistance(farCorner);
    return math.max(
      0.0,
      math.min(
        math.min(maxCurlRadius(size), _halfDistance / 3.0),
        math.min(spineClearance, cornerClearance),
      ),
    );
  }
}

/// Computes the maximum distance from [center] to any corner of [size], plus
/// the ink-wash feather margin so the reveal finishes cleanly past every edge.
double epubInkWashFullRadius(Size size, Offset center, {double edge = 48.0}) {
  final dx = math.max(center.dx.abs(), (size.width - center.dx).abs());
  final dy = math.max(center.dy.abs(), (size.height - center.dy).abs());
  return math.sqrt(dx * dx + dy * dy) + edge;
}

/// Lazily loads and caches the EPUB page-turn fragment programs.
abstract final class EpubPageTurnShaders {
  static ui.FragmentProgram? _curlProgram;
  static ui.FragmentProgram? _inkWashProgram;
  static Future<void>? _warming;

  static ui.FragmentProgram? get curlProgram => _curlProgram;
  static ui.FragmentProgram? get inkWashProgram => _inkWashProgram;

  static Future<void> warmUp() => _warming ??= _loadAll();

  static Future<void> _loadAll() async {
    try {
      _curlProgram ??= await ui.FragmentProgram.fromAsset(
        'assets/shaders/epub_page_curl.frag',
      );
    } on Object {
      // Fall back cleanly if the runtime lacks shader support.
    }
    try {
      _inkWashProgram ??= await ui.FragmentProgram.fromAsset(
        'assets/shaders/epub_ink_wash.frag',
      );
    } on Object {
      // Fall back cleanly to a soft radial gradient mask.
    }
  }
}

/// Renders the active EPUB page-turn style while keeping [livePage] anchored
/// at a fixed slot in the tree so controllers and HTML state stay mounted.
class EpubPageTurnLayer extends StatelessWidget {
  const EpubPageTurnLayer({
    super.key,
    required this.style,
    required this.livePage,
    required this.width,
    required this.height,
    required this.progress,
    required this.isForward,
    required this.activeTurn,
    required this.isDragging,
    required this.dragEdgeBounce,
    required this.dragDx,
    required this.isDark,
    required this.paperColor,
    required this.inkColor,
    required this.departingSnapshot,
    required this.arrivingSnapshot,
    this.touchStart,
    this.touchCurrent,
    this.fromTop = false,
    this.edgeCurl = false,
    this.settleFrom,
    this.settlingCommit = true,
    this.settleStartProgress = 0.0,
  });

  final EpubPageTurnStyle style;
  final Widget livePage;
  final double width;
  final double height;
  final double progress;
  final bool isForward;
  final bool activeTurn;
  final bool isDragging;
  final bool dragEdgeBounce;
  final double dragDx;
  final bool isDark;
  final Color paperColor;
  final Color inkColor;
  final ui.Image? departingSnapshot;
  final ui.Image? arrivingSnapshot;
  final Offset? touchStart;
  final Offset? touchCurrent;
  final bool fromTop;
  final bool edgeCurl;
  final Offset? settleFrom;
  final bool settlingCommit;
  final double settleStartProgress;

  Widget _buildRawSnapshot(ui.Image image, {Key? key}) => IgnorePointer(
    child: RawImage(
      key: key,
      image: image,
      fit: BoxFit.fill,
      width: width,
      height: height,
    ),
  );

  Widget _buildEdgeShadow(double edgeX, double t) {
    final shadowFade = 1.0 - ((t - 0.82).clamp(0.0, 0.18) / 0.18);
    final shadowAlpha = (shadowFade * (isDark ? 0.34 : 0.14)).clamp(0.0, 0.4);
    if (shadowAlpha <= 0.005) return const SizedBox.shrink();
    return Positioned(
      left: edgeX,
      top: 0,
      bottom: 0,
      width: 18,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.black.withValues(alpha: shadowAlpha),
                Colors.transparent,
              ],
            ),
          ),
        ),
      ),
    );
  }

  ({Offset corner, Offset touch}) _resolveCurlPoints(Size size, double t) {
    final start = touchStart ?? Offset(size.width * 0.85, size.height * 0.75);
    final corner = edgeCurl
        ? Offset(
            size.width,
            start.dy.clamp(size.height * 0.12, size.height * 0.88),
          )
        : Offset(size.width, fromTop ? 0.0 : size.height);

    if (isDragging && touchCurrent != null) {
      final delta = touchCurrent! - start;
      final double virtualX;
      if (isForward) {
        virtualX = (size.width + math.min(0.0, delta.dx) * 1.65).clamp(
          -size.width,
          size.width,
        );
      } else {
        virtualX = (-size.width + math.max(0.0, delta.dx) * 2.0).clamp(
          -size.width,
          size.width,
        );
      }
      final blendY = ((size.width - virtualX) / math.max(1.0, size.width * 0.25))
          .clamp(0.0, 1.0);
      final targetY = edgeCurl
          ? corner.dy + delta.dy
          : ui.lerpDouble(corner.dy, touchCurrent!.dy, blendY)!;
      final dragged = EpubCurlGeometry.dragTouch(
        size,
        corner,
        Offset(virtualX, targetY),
        edgeCurl: edgeCurl,
      );
      if ((dragged - corner).distance < 1.0) {
        return (corner: corner, touch: corner - const Offset(1.0, 0.0));
      }
      return (corner: corner, touch: dragged);
    }

    if (settleFrom != null) {
      final target = isForward
          ? (settlingCommit ? Offset(-size.width, corner.dy) : corner)
          : (settlingCommit ? corner : Offset(-size.width, corner.dy));
      final span = settlingCommit
          ? (1.0 - settleStartProgress)
          : settleStartProgress;
      final localT = span <= 0.001
          ? 1.0
          : ((settlingCommit
                        ? (t - settleStartProgress)
                        : (settleStartProgress - t)) /
                    span)
                .clamp(0.0, 1.0);
      final settled = EpubCurlGeometry.settleTouch(
        settleFrom!,
        target,
        localT,
        unfolded: isForward ? !settlingCommit : settlingCommit,
      );
      if ((settled - corner).distance < 1.0) {
        return (corner: corner, touch: corner - const Offset(1.0, 0.0));
      }
      return (corner: corner, touch: settled);
    }

    final tap = EpubCurlGeometry.tapTouch(
      size,
      t,
      backward: !isForward,
      fromTop: fromTop,
    );
    if ((tap - corner).distance < 1.0) {
      return (corner: corner, touch: corner - const Offset(1.0, 0.0));
    }
    return (corner: corner, touch: tap);
  }

  @override
  Widget build(BuildContext context) {
    final t = progress.clamp(0.0, 1.0);
    final snapshot = departingSnapshot;
    final size = Size(width, height);

    if (dragEdgeBounce) {
      final bounceOffset = (dragDx * 0.16).clamp(-48.0, 48.0);
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(
            child: Transform.translate(
              key: const ValueKey('book-cover-live-transform'),
              offset: Offset(bounceOffset, 0),
              child: livePage,
            ),
          ),
        ],
      );
    }

    if (!activeTurn || snapshot == null) {
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(
            child: Transform.translate(
              key: const ValueKey('book-cover-live-transform'),
              offset: Offset.zero,
              child: livePage,
            ),
          ),
        ],
      );
    }

    switch (style) {
      case EpubPageTurnStyle.cover:
        final liveOffsetX = !isForward ? -width * (1.0 - t) : 0.0;
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            if (!isForward)
              Positioned.fill(
                child: _buildRawSnapshot(
                  snapshot,
                  key: const ValueKey('book-cover-turn-snapshot'),
                ),
              ),
            Positioned.fill(
              child: Transform.translate(
                key: const ValueKey('book-cover-live-transform'),
                offset: Offset(liveOffsetX, 0),
                child: livePage,
              ),
            ),
            if (!isForward) _buildEdgeShadow(width * t, t),
            if (isForward)
              Positioned.fill(
                child: Transform.translate(
                  key: const ValueKey('book-cover-snapshot-transform'),
                  offset: Offset(-width * t, 0),
                  child: _buildRawSnapshot(
                    snapshot,
                    key: const ValueKey('book-cover-turn-snapshot'),
                  ),
                ),
              ),
            if (isForward) _buildEdgeShadow(width * (1.0 - t), t),
          ],
        );

      case EpubPageTurnStyle.slide:
        final liveOffsetX = isForward ? width * (1.0 - t) : -width * (1.0 - t);
        final snapOffsetX = isForward ? -width * t : width * t;
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: Transform.translate(
                key: const ValueKey('book-cover-live-transform'),
                offset: Offset(liveOffsetX, 0),
                child: livePage,
              ),
            ),
            Positioned.fill(
              child: Transform.translate(
                key: const ValueKey('book-slide-snapshot-transform'),
                offset: Offset(snapOffsetX, 0),
                child: _buildRawSnapshot(
                  snapshot,
                  key: const ValueKey('book-cover-turn-snapshot'),
                ),
              ),
            ),
          ],
        );

      case EpubPageTurnStyle.curl:
        final target = arrivingSnapshot;
        final curlPoints = _resolveCurlPoints(size, t);
        final geometry = EpubCurlGeometry(
          size: size,
          corner: curlPoints.corner,
          touch: curlPoints.touch,
        );
        final pixelRatio = MediaQuery.devicePixelRatioOf(context);
        final curlProgram = EpubPageTurnShaders.curlProgram;
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: Transform.translate(
                key: const ValueKey('book-cover-live-transform'),
                offset: Offset.zero,
                child: livePage,
              ),
            ),
            if (target == null)
              Positioned.fill(
                child: _buildRawSnapshot(
                  snapshot,
                  key: const ValueKey('book-cover-turn-snapshot'),
                ),
              )
            else if (curlProgram != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _EpubCurlShaderView(
                    key: const ValueKey('book-curl-turn-layer'),
                    program: curlProgram,
                    turning: isForward ? snapshot : target,
                    under: isForward ? target : snapshot,
                    geometry: geometry,
                    pixelRatio: pixelRatio,
                    paperColor: paperColor,
                    isDark: isDark,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: const ValueKey('book-curl-turn-layer'),
                    willChange: true,
                    painter: _EpubCurlFallbackPainter(
                      turning: isForward ? snapshot : target,
                      under: isForward ? target : snapshot,
                      geometry: geometry,
                      paperColor: paperColor,
                      isDark: isDark,
                    ),
                  ),
                ),
              ),
          ],
        );

      case EpubPageTurnStyle.inkWash:
        final target = arrivingSnapshot;
        final defaultCenter = isForward
            ? Offset(width * 0.84, height * 0.56)
            : Offset(width * 0.16, height * 0.56);
        final center = touchStart ?? defaultCenter;
        final fullRadius = epubInkWashFullRadius(size, center);
        final radius = fullRadius * t;
        final inkProgram = EpubPageTurnShaders.inkWashProgram;
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: Transform.translate(
                key: const ValueKey('book-cover-live-transform'),
                offset: Offset.zero,
                child: livePage,
              ),
            ),
            if (target == null)
              Positioned.fill(
                child: _buildRawSnapshot(
                  snapshot,
                  key: const ValueKey('book-cover-turn-snapshot'),
                ),
              )
            else if (inkProgram != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _EpubInkWashShaderView(
                    key: const ValueKey('book-ink-wash-turn-layer'),
                    program: inkProgram,
                    fromImage: snapshot,
                    toImage: target,
                    center: center,
                    radius: radius,
                    edge: 48.0,
                    isDark: isDark,
                    inkColor: inkColor,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: const ValueKey('book-ink-wash-turn-layer'),
                    willChange: true,
                    painter: _EpubInkWashFallbackPainter(
                      fromImage: snapshot,
                      toImage: target,
                      center: center,
                      radius: radius,
                      inkColor: inkColor,
                    ),
                  ),
                ),
              ),
          ],
        );
    }
  }
}

class _EpubCurlShaderView extends StatefulWidget {
  const _EpubCurlShaderView({
    super.key,
    required this.program,
    required this.turning,
    required this.under,
    required this.geometry,
    required this.pixelRatio,
    required this.paperColor,
    required this.isDark,
  });

  final ui.FragmentProgram program;
  final ui.Image turning;
  final ui.Image under;
  final EpubCurlGeometry geometry;
  final double pixelRatio;
  final Color paperColor;
  final bool isDark;

  @override
  State<_EpubCurlShaderView> createState() => _EpubCurlShaderViewState();
}

class _EpubCurlShaderViewState extends State<_EpubCurlShaderView> {
  late final ui.FragmentShader _shader = widget.program.fragmentShader();

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      willChange: true,
      painter: _EpubCurlShaderPainter(
        shader: _shader,
        turning: widget.turning,
        under: widget.under,
        geometry: widget.geometry,
        pixelRatio: widget.pixelRatio,
        paperColor: widget.paperColor,
        isDark: widget.isDark,
      ),
    );
  }
}

class _EpubCurlShaderPainter extends CustomPainter {
  const _EpubCurlShaderPainter({
    required this.shader,
    required this.turning,
    required this.under,
    required this.geometry,
    required this.pixelRatio,
    required this.paperColor,
    required this.isDark,
  });

  final ui.FragmentShader shader;
  final ui.Image turning;
  final ui.Image under;
  final EpubCurlGeometry geometry;
  final double pixelRatio;
  final Color paperColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, geometry.midpoint.dx)
      ..setFloat(3, geometry.midpoint.dy)
      ..setFloat(4, geometry.normal.dx)
      ..setFloat(5, geometry.normal.dy)
      ..setFloat(6, geometry.curlRadius)
      ..setFloat(7, 1.0 / math.max(1.0, pixelRatio))
      ..setFloat(8, paperColor.r)
      ..setFloat(9, paperColor.g)
      ..setFloat(10, paperColor.b)
      ..setFloat(11, isDark ? 1.0 : 0.0)
      ..setImageSampler(0, turning, filterQuality: FilterQuality.low)
      ..setImageSampler(1, under, filterQuality: FilterQuality.low);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_EpubCurlShaderPainter oldDelegate) =>
      oldDelegate.turning != turning ||
      oldDelegate.under != under ||
      oldDelegate.geometry.midpoint != geometry.midpoint ||
      oldDelegate.geometry.normal != geometry.normal ||
      oldDelegate.geometry.curlRadius != geometry.curlRadius ||
      oldDelegate.paperColor != paperColor ||
      oldDelegate.isDark != isDark;
}

class _EpubCurlFallbackPainter extends CustomPainter {
  const _EpubCurlFallbackPainter({
    required this.turning,
    required this.under,
    required this.geometry,
    required this.paperColor,
    required this.isDark,
  });

  final ui.Image turning;
  final ui.Image under;
  final EpubCurlGeometry geometry;
  final Color paperColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Offset.zero & size;
    final srcUnder = Rect.fromLTWH(
      0,
      0,
      under.width.toDouble(),
      under.height.toDouble(),
    );
    final srcTurning = Rect.fromLTWH(
      0,
      0,
      turning.width.toDouble(),
      turning.height.toDouble(),
    );
    canvas.drawImageRect(under, srcUnder, dst, Paint());

    final clipX = geometry.midpoint.dx.clamp(0.0, size.width);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, clipX, size.height));
    canvas.drawImageRect(turning, srcTurning, dst, Paint());
    canvas.restore();

    final radius = geometry.curlRadius;
    if (radius > 0.5 && clipX > 1.0 && clipX < size.width - 1.0) {
      final foldRect = Rect.fromLTRB(
        math.max(0.0, clipX - radius),
        0,
        math.min(size.width, clipX + radius * 1.4),
        size.height,
      );
      canvas.drawRect(
        foldRect,
        Paint()
          ..shader = ui.Gradient.linear(
            foldRect.centerLeft,
            foldRect.centerRight,
            [
              paperColor.withValues(alpha: 0.0),
              paperColor.withValues(alpha: 0.72),
              Colors.black.withValues(alpha: isDark ? 0.36 : 0.16),
              Colors.transparent,
            ],
            const [0.0, 0.42, 0.62, 1.0],
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_EpubCurlFallbackPainter oldDelegate) =>
      oldDelegate.turning != turning ||
      oldDelegate.under != under ||
      oldDelegate.geometry.midpoint != geometry.midpoint ||
      oldDelegate.geometry.curlRadius != geometry.curlRadius;
}

class _EpubInkWashShaderView extends StatefulWidget {
  const _EpubInkWashShaderView({
    super.key,
    required this.program,
    required this.fromImage,
    required this.toImage,
    required this.center,
    required this.radius,
    required this.edge,
    required this.isDark,
    required this.inkColor,
  });

  final ui.FragmentProgram program;
  final ui.Image fromImage;
  final ui.Image toImage;
  final Offset center;
  final double radius;
  final double edge;
  final bool isDark;
  final Color inkColor;

  @override
  State<_EpubInkWashShaderView> createState() => _EpubInkWashShaderViewState();
}

class _EpubInkWashShaderViewState extends State<_EpubInkWashShaderView> {
  late final ui.FragmentShader _shader = widget.program.fragmentShader();

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      willChange: true,
      painter: _EpubInkWashShaderPainter(
        shader: _shader,
        fromImage: widget.fromImage,
        toImage: widget.toImage,
        center: widget.center,
        radius: widget.radius,
        edge: widget.edge,
        isDark: widget.isDark,
        inkColor: widget.inkColor,
      ),
    );
  }
}

class _EpubInkWashShaderPainter extends CustomPainter {
  const _EpubInkWashShaderPainter({
    required this.shader,
    required this.fromImage,
    required this.toImage,
    required this.center,
    required this.radius,
    required this.edge,
    required this.isDark,
    required this.inkColor,
  });

  final ui.FragmentShader shader;
  final ui.Image fromImage;
  final ui.Image toImage;
  final Offset center;
  final double radius;
  final double edge;
  final bool isDark;
  final Color inkColor;

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, center.dx)
      ..setFloat(3, center.dy)
      ..setFloat(4, radius)
      ..setFloat(5, edge)
      ..setFloat(6, isDark ? 1.0 : 0.0)
      ..setFloat(7, inkColor.r)
      ..setFloat(8, inkColor.g)
      ..setFloat(9, inkColor.b)
      ..setImageSampler(0, fromImage, filterQuality: FilterQuality.low)
      ..setImageSampler(1, toImage, filterQuality: FilterQuality.low);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_EpubInkWashShaderPainter oldDelegate) =>
      oldDelegate.fromImage != fromImage ||
      oldDelegate.toImage != toImage ||
      oldDelegate.center != center ||
      oldDelegate.radius != radius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.inkColor != inkColor;
}

class _EpubInkWashFallbackPainter extends CustomPainter {
  const _EpubInkWashFallbackPainter({
    required this.fromImage,
    required this.toImage,
    required this.center,
    required this.radius,
    required this.inkColor,
  });

  final ui.Image fromImage;
  final ui.Image toImage;
  final Offset center;
  final double radius;
  final Color inkColor;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Offset.zero & size;
    canvas.drawImageRect(
      fromImage,
      Rect.fromLTWH(0, 0, fromImage.width.toDouble(), fromImage.height.toDouble()),
      dst,
      Paint(),
    );
    if (radius <= 0.5) return;
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
    );
    canvas.drawImageRect(
      toImage,
      Rect.fromLTWH(0, 0, toImage.width.toDouble(), toImage.height.toDouble()),
      dst,
      Paint(),
    );
    canvas.restore();
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = inkColor.withValues(alpha: 0.16),
    );
  }

  @override
  bool shouldRepaint(_EpubInkWashFallbackPainter oldDelegate) =>
      oldDelegate.fromImage != fromImage ||
      oldDelegate.toImage != toImage ||
      oldDelegate.center != center ||
      oldDelegate.radius != radius;
}
