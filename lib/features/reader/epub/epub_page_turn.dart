import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/models/book_models.dart';

typedef EpubCurlDrag = ({Offset corner, Offset touch});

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
          size.height - math.sqrt(reach + math.pow(size.height - corner.dy, 2));
      final high = math.sqrt(reach + corner.dy * corner.dy);
      final y = (corner.dy + (finger.dy - corner.dy).clamp(-tilt, tilt))
          .clamp(math.max(0.0, low), math.min(size.height, high))
          .toDouble();
      return Offset(x, y);
    }
    return constrainTouch(size, corner, finger);
  }

  /// 拖动中的卷页位置也是松手动画的起点。
  static EpubCurlDrag dragPoints(
    Size size,
    Offset start,
    Offset current, {
    required bool isForward,
  }) {
    final edgeCurl =
        start.dy >= size.height * 0.30 && start.dy <= size.height * 0.70;
    final cornerY = start.dy < size.height * 0.45 ? 0.0 : size.height;
    final corner = Offset(size.width, edgeCurl ? start.dy : cornerY);
    final delta = current - start;
    final x = isForward
        ? size.width + math.min(0.0, delta.dx) * 1.65
        : -size.width + math.max(0.0, delta.dx) * 2;
    final virtualX = x.clamp(-size.width, size.width);
    final blend = ((size.width - virtualX) / math.max(1.0, size.width * 0.25))
        .clamp(0.0, 1.0);
    final y = edgeCurl
        ? current.dy
        : ui.lerpDouble(corner.dy, current.dy, blend)!;
    final touch = dragTouch(
      size,
      corner,
      Offset(virtualX, y),
      edgeCurl: edgeCurl,
    );
    return (corner: corner, touch: touch);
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
  static final _warming = <EpubPageTurnStyle, Future<void>>{};

  static ui.FragmentProgram? get curlProgram => _curlProgram;
  static ui.FragmentProgram? get inkWashProgram => _inkWashProgram;

  static EpubPageTurnStyle? requiredStyle(
    EpubReaderSettings settings, {
    required bool reduced,
  }) {
    if (reduced || settings.readingMode != EpubReadingMode.paged) return null;
    return switch (settings.pageTurnStyle) {
      EpubPageTurnStyle.cover || EpubPageTurnStyle.slide => null,
      EpubPageTurnStyle.curl ||
      EpubPageTurnStyle.inkWash => settings.pageTurnStyle,
    };
  }

  static Future<void> warmUp(EpubPageTurnStyle style) =>
      _warming.putIfAbsent(style, () async {
        try {
          switch (style) {
            case EpubPageTurnStyle.curl:
              _curlProgram = await ui.FragmentProgram.fromAsset(
                'assets/shaders/epub_page_curl.frag',
              );
            case EpubPageTurnStyle.inkWash:
              _inkWashProgram = await ui.FragmentProgram.fromAsset(
                'assets/shaders/epub_ink_wash.frag',
              );
            case EpubPageTurnStyle.cover:
            case EpubPageTurnStyle.slide:
              return;
          }
        } on Object {
          // Keep the existing painter fallback on unsupported renderers.
        }
      });
}

/// Renders the active EPUB page-turn style while keeping [livePage] anchored
/// at a fixed slot in the tree so controllers and HTML state stay mounted.
class EpubPageTurnLayer extends StatelessWidget {
  const EpubPageTurnLayer({
    super.key,
    required this.style,
    required this.livePage,
    required this.size,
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
    this.curlDrag,
    this.settlingCommit = true,
    this.settleStartProgress = 0.0,
  });

  final EpubPageTurnStyle style;
  final Widget livePage;
  final Size size;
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
  final EpubCurlDrag? curlDrag;
  final bool settlingCommit;
  final double settleStartProgress;

  Widget _snapshot(ui.Image image) => IgnorePointer(
    child: RawImage(
      key: const ValueKey('book-cover-turn-snapshot'),
      image: image,
      fit: BoxFit.fill,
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

  EpubCurlGeometry _curlGeometry(double t) {
    final drag = curlDrag;
    final Offset corner;
    Offset touch;
    if (drag == null) {
      final fromTop = (touchStart?.dy ?? size.height) < size.height * 0.45;
      corner = Offset(size.width, fromTop ? 0 : size.height);
      touch = EpubCurlGeometry.tapTouch(
        size,
        t,
        backward: !isForward,
        fromTop: fromTop,
      );
    } else {
      corner = drag.corner;
      touch = drag.touch;
      if (!isDragging) {
        final unfolded = isForward != settlingCommit;
        final target = unfolded ? corner : Offset(-size.width, corner.dy);
        final span = settlingCommit
            ? 1 - settleStartProgress
            : settleStartProgress;
        final localT = span <= 0.001
            ? 1.0
            : ((t - settleStartProgress).abs() / span).clamp(0.0, 1.0);
        touch = EpubCurlGeometry.settleTouch(
          touch,
          target,
          localT,
          unfolded: unfolded,
        );
      }
    }
    // 起止点重合时无法计算折痕法向量。
    if ((touch - corner).distance < 1) touch = corner - const Offset(1, 0);
    return EpubCurlGeometry(size: size, corner: corner, touch: touch);
  }

  Widget _curl(BuildContext context, ui.Image from, ui.Image to, double t) {
    final geometry = _curlGeometry(t);
    final turning = isForward ? from : to;
    final under = isForward ? to : from;
    const key = ValueKey('book-curl-turn-layer');
    final program = EpubPageTurnShaders.curlProgram;
    if (program == null) {
      return CustomPaint(
        key: key,
        willChange: true,
        painter: _EpubCurlFallbackPainter(
          turning: turning,
          under: under,
          geometry: geometry,
          paperColor: paperColor,
          isDark: isDark,
        ),
      );
    }
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return _PageTurnShader(
      key: key,
      program: program,
      painter: (shader) => _EpubCurlShaderPainter(
        shader: shader,
        turning: turning,
        under: under,
        geometry: geometry,
        pixelRatio: pixelRatio,
        paperColor: paperColor,
        isDark: isDark,
      ),
    );
  }

  Widget _inkWash(ui.Image from, ui.Image to, double t) {
    final center =
        touchStart ??
        Offset(size.width * (isForward ? 0.84 : 0.16), size.height * 0.56);
    const edge = 48.0;
    final radius = epubInkWashFullRadius(size, center, edge: edge) * t;
    const key = ValueKey('book-ink-wash-turn-layer');
    final program = EpubPageTurnShaders.inkWashProgram;
    if (program == null) {
      return CustomPaint(
        key: key,
        willChange: true,
        painter: _EpubInkWashFallbackPainter(
          fromImage: from,
          toImage: to,
          center: center,
          radius: radius,
          inkColor: inkColor,
        ),
      );
    }
    return _PageTurnShader(
      key: key,
      program: program,
      painter: (shader) => _EpubInkWashShaderPainter(
        shader: shader,
        fromImage: from,
        toImage: to,
        center: center,
        radius: radius,
        edge: edge,
        isDark: isDark,
        inkColor: inkColor,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = progress;
    final width = size.width;
    final from = departingSnapshot;
    final to = arrivingSnapshot;
    double liveX = 0;
    Widget? behind;
    Widget? overlay;
    Widget? shadow;
    if (dragEdgeBounce) {
      liveX = (dragDx * 0.16).clamp(-48.0, 48.0);
    } else if (activeTurn && from != null) {
      switch (style) {
        case EpubPageTurnStyle.cover:
          if (isForward) {
            overlay = Transform.translate(
              key: const ValueKey('book-cover-snapshot-transform'),
              offset: Offset(-width * t, 0),
              child: _snapshot(from),
            );
          } else {
            behind = _snapshot(from);
            liveX = -width * (1 - t);
          }
          shadow = _buildEdgeShadow(width * (isForward ? 1 - t : t), t);
        case EpubPageTurnStyle.slide:
          final distance = isForward ? width : -width;
          liveX = distance * (1 - t);
          overlay = Transform.translate(
            key: const ValueKey('book-slide-snapshot-transform'),
            offset: Offset(-distance * t, 0),
            child: _snapshot(from),
          );
        case EpubPageTurnStyle.curl:
        case EpubPageTurnStyle.inkWash:
          if (to == null) {
            overlay = _snapshot(from);
          } else {
            overlay = IgnorePointer(
              child: style == EpubPageTurnStyle.curl
                  ? _curl(context, from, to, t)
                  : _inkWash(from, to, t),
            );
          }
      }
    }

    // 正文始终挂在同一个带键的节点下，翻页只改变位移和快照层。
    return Stack(
      fit: StackFit.expand,
      children: [
        ?behind,
        Transform.translate(
          key: const ValueKey('book-cover-live-transform'),
          offset: Offset(liveX, 0),
          child: livePage,
        ),
        ?overlay,
        ?shadow,
      ],
    );
  }
}

/// 两种特效各用独立的键，同一次动画只创建一个着色器。
class _PageTurnShader extends StatefulWidget {
  const _PageTurnShader({
    required super.key,
    required this.program,
    required this.painter,
  });

  final ui.FragmentProgram program;
  final CustomPainter Function(ui.FragmentShader) painter;

  @override
  State<_PageTurnShader> createState() => _PageTurnShaderState();
}

class _PageTurnShaderState extends State<_PageTurnShader> {
  late final _shader = widget.program.fragmentShader();

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(willChange: true, painter: widget.painter(_shader));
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
      Rect.fromLTWH(
        0,
        0,
        fromImage.width.toDouble(),
        fromImage.height.toDouble(),
      ),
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
