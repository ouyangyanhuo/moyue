import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Tracks both frame-synchronized IME height ([liveInset]) for smooth
/// keyboard-bound dock positioning and settled height ([settledInset]) for
/// scroll clearance and caret reveal.
///
/// Android 11+ streams native `WindowInsetsAnimation.Callback` progress and
/// boundary events (with a failsafe timer if an OEM ROM drops `onEnd`). Other
/// platforms use `WidgetsBindingObserver.didChangeMetrics` with deduplication
/// so unrelated window metric changes never cause toolbar flicker.
class EditorKeyboardController extends ChangeNotifier
    with WidgetsBindingObserver {
  EditorKeyboardController(this.view) {
    unawaited(_connect());
  }

  static const Duration _nativeFailsafeDuration = Duration(milliseconds: 900);
  static const Duration _fallbackSettleDuration = Duration(milliseconds: 80);

  final FlutterView view;
  StreamSubscription<dynamic>? _subscription;
  Timer? _settleTimer;
  Timer? _nativeFailsafeTimer;
  bool _fallback = false;
  bool _disposed = false;
  bool _animating = false;
  double _liveInset = 0;
  double _settledInset = 0;

  bool get animating => _animating;
  double get liveInset => _liveInset;
  double get settledInset => _settledInset;
  double get inset => _liveInset;

  double _currentViewInset() {
    final dpr = view.devicePixelRatio;
    if (dpr <= 0) return 0;
    return (view.viewInsets.bottom / dpr).clamp(0.0, double.infinity);
  }

  Future<void> _connect() async {
    var supported = false;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        supported =
            await const MethodChannel('com.moyue.application/system')
                .invokeMethod<bool>('editorKeyboardEventsSupported') ??
            false;
      } on MissingPluginException {
        // Older hosts and widget tests don't install the native observer.
      } on PlatformException {
        // Keep the editor usable if the host cannot establish the channel.
      }
    }
    if (_disposed) return;
    if (!supported) {
      _useFallback();
      return;
    }
    _subscription = const EventChannel('com.moyue.application/editor_keyboard')
        .receiveBroadcastStream()
        .listen(_nativeEvent, onError: _useFallback, onDone: _useFallback);
  }

  void _armNativeFailsafe() {
    _nativeFailsafeTimer?.cancel();
    _nativeFailsafeTimer = Timer(_nativeFailsafeDuration, () {
      if (_disposed || !_animating) return;
      final fallbackInset = _currentViewInset();
      final next = fallbackInset > 0 ? fallbackInset : _liveInset;
      _update(liveInset: next, settledInset: next, animating: false);
    });
  }

  void _nativeEvent(dynamic event) {
    if (_disposed || event is! Map) return;
    final phase = event['phase'];
    if (phase == 'changing') {
      _armNativeFailsafe();
      _update(
        liveInset: _liveInset,
        settledInset: _settledInset,
        animating: true,
      );
    } else if (phase == 'progress') {
      final pixels = event['bottom'];
      if (pixels is num) {
        final dpr = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
        final next = (pixels / dpr).clamp(0.0, double.infinity);
        _armNativeFailsafe();
        _update(liveInset: next, settledInset: _settledInset, animating: true);
      }
    } else if (phase == 'settled') {
      _nativeFailsafeTimer?.cancel();
      final pixels = event['bottom'];
      if (pixels is num) {
        final dpr = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
        final next = (pixels / dpr).clamp(0.0, double.infinity);
        _update(liveInset: next, settledInset: next, animating: false);
      }
    }
  }

  void _useFallback([Object? error, StackTrace? stack]) {
    if (_disposed || _fallback) return;
    _fallback = true;
    _nativeFailsafeTimer?.cancel();
    WidgetsBinding.instance.addObserver(this);
    final initial = _currentViewInset();
    _update(liveInset: initial, settledInset: initial, animating: false);
  }

  @override
  void didChangeMetrics() {
    if (!_fallback || _disposed) return;
    final next = _currentViewInset();
    // Ignore unrelated window metric updates (e.g., focus or status bar tweaks)
    // when the keyboard inset has not changed.
    if ((next - _liveInset).abs() < 0.5 && !_animating) {
      return;
    }
    _update(liveInset: next, settledInset: _settledInset, animating: true);
    _settleTimer?.cancel();
    _settleTimer = Timer(_fallbackSettleDuration, () {
      final settled = _currentViewInset();
      _update(liveInset: settled, settledInset: settled, animating: false);
    });
  }

  void _update({
    required double liveInset,
    required double settledInset,
    required bool animating,
  }) {
    if (_disposed ||
        (_liveInset == liveInset &&
            _settledInset == settledInset &&
            _animating == animating)) {
      return;
    }
    _liveInset = liveInset;
    _settledInset = settledInset;
    _animating = animating;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_fallback) WidgetsBinding.instance.removeObserver(this);
    _settleTimer?.cancel();
    _nativeFailsafeTimer?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
