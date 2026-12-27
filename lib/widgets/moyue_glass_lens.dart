import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Keep one clock running across pointer updates. Restarting animateWith on
/// each move can leave every frame at t=0 until the finger stops moving.
class MoyueGlassSpring extends ChangeNotifier {
  MoyueGlassSpring(TickerProvider vsync, double initialValue)
    : _value = initialValue,
      _target = initialValue {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  double _value;
  double get value => _value;
  double _velocity = 0;
  double get velocity => _velocity;
  double _target;
  late SpringDescription _spring;
  SpringSimulation? _simulation;
  Duration _previous = Duration.zero;
  Duration _start = Duration.zero;

  void springTo(double target, SpringDescription spring) {
    if (_target == target && (!_ticker.isActive || _spring == spring)) return;
    _target = target;
    _spring = spring;
    // Multiple pointer samples in a frame only need one new simulation.
    _simulation = null;
    if (!_ticker.isActive) {
      _previous = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    if (_simulation == null) {
      _start = _previous;
      _simulation = SpringSimulation(_spring, value, _target, velocity);
    }
    _previous = elapsed;
    final seconds =
        (elapsed - _start).inMicroseconds / Duration.microsecondsPerSecond;
    final simulation = _simulation!;
    if (simulation.isDone(seconds)) {
      jumpTo(_target);
      return;
    }
    _value = simulation.x(seconds);
    _velocity = simulation.dx(seconds);
    notifyListeners();
  }

  void jumpTo(double target) {
    if (!_ticker.isActive && value == target) return;
    _ticker.stop();
    _simulation = null;
    _target = _value = target;
    _velocity = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// Shared by the home dock and the reader/editor action groups. Their slot
/// geometry differs, but all moving lenses sample a fixed strip of the bar.
class MoyueGlassLensTrack extends StatelessWidget {
  const MoyueGlassLensTrack({
    super.key,
    required this.motion,
    required this.barSize,
    required this.restSize,
    required this.shadowColor,
    required this.frame,
    this.axis = Axis.horizontal,
    this.restingIndicator,
    this.shadowBlur = 14,
    this.shadowOffset = 4,
    this.frostedBase = false,
  });

  final Listenable motion;
  final Size barSize;
  final Size restSize;
  final Color shadowColor;
  final Axis axis;
  final ({double center, double lift, Size size}) Function() frame;
  final Widget? restingIndicator;
  final double shadowBlur;
  final double shadowOffset;
  final bool frostedBase;

  @override
  Widget build(BuildContext context) {
    final style = frostedBase ? null : moyuePrismLensStyle(context);
    final corridor = (Offset.zero & barSize).inflate(24);
    // Filter subpixel spring noise from the constraints, never the position.
    final steps = MediaQuery.devicePixelRatioOf(context) * 4;
    double snap(double delta) => (delta * steps).roundToDouble() / steps;

    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: 0,
      maxWidth: double.infinity,
      minHeight: 0,
      maxHeight: double.infinity,
      child: ListenableBuilder(
        listenable: motion,
        child: restingIndicator,
        builder: (context, resting) {
          final (:center, :lift, :size) = frame();
          final raised = lift > 0.01;
          if (!raised && resting == null) return const SizedBox.shrink();
          final width = raised
              ? restSize.width + snap(size.width - restSize.width)
              : restSize.width;
          final height = raised
              ? restSize.height + snap(size.height - restSize.height)
              : restSize.height;
          final offset = axis == Axis.horizontal
              ? Offset(center - width / 2, (barSize.height - height) / 2)
              : Offset((barSize.width - width) / 2, center - height / 2);
          return Transform.translate(
            offset: offset,
            child: SizedBox(
              width: width,
              height: height,
              child: raised
                  ? prism.LiquidGlass(
                      style: frostedBase
                          ? moyuePrismFrostedLensStyle(context, lift: lift)
                          : (lift == 1 ? style! : style!.scale(lift)),
                      hold: corridor.shift(-offset),
                      steadyFrost: true,
                      shadows: [
                        BoxShadow(
                          color: shadowColor.withValues(alpha: 0.14 * lift),
                          blurRadius: shadowBlur,
                          offset: Offset(0, shadowOffset),
                        ),
                      ],
                    )
                  : resting,
            ),
          );
        },
      ),
    );
  }
}
