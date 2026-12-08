import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

OverlayEntry? _activeFloatingToastEntry;
Object? _activeFloatingToastOwner;
VoidCallback? _activeFloatingToastRemover;

/// Shows a non-blocking floating overlay toast safely in both Material
/// [Scaffold] routes and non-Scaffold shells (such as `GlassScaffold` in
/// `MoyueShell`), never popping a modal dialog and never throwing
/// `'_scaffolds.isNotEmpty'`.
void showMoyueSnackBar(
  BuildContext context,
  String message, {
  String? title,
  Duration? duration,
  Object? owner,
  bool autoDismiss = true,
  ValueListenable<String>? messageListenable,
}) {
  if (!context.mounted) return;
  final effectiveDuration =
      duration ?? Duration(seconds: title == null ? 3 : 4);
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay != null) {
    showMoyueOverlayMessage(
      overlay,
      message,
      title: title,
      duration: effectiveDuration,
      owner: owner,
      autoDismiss: autoDismiss,
      messageListenable: messageListenable,
    );
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger != null && Scaffold.maybeOf(context) != null) {
    final text = title == null ? message : '$title：$message';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: effectiveDuration),
      );
  }
}

/// Inserts a floating pill toast directly into [overlay] without requiring an
/// ancestor Material [Scaffold]. Any previous toast is replaced cleanly.
void showMoyueOverlayMessage(
  OverlayState overlay,
  String message, {
  String? title,
  Duration duration = const Duration(seconds: 3),
  Object? owner,
  bool autoDismiss = true,
  ValueListenable<String>? messageListenable,
}) {
  if (!overlay.mounted) return;
  dismissMoyueOverlayMessage();
  late final OverlayEntry entry;
  var removed = false;
  void removeOnce() {
    if (removed) return;
    removed = true;
    if (identical(_activeFloatingToastEntry, entry)) {
      _activeFloatingToastEntry = null;
      _activeFloatingToastOwner = null;
      _activeFloatingToastRemover = null;
    }
    if (entry.mounted) {
      entry.remove();
    }
  }

  entry = OverlayEntry(
    builder: (context) => _FloatingToastPill(
      title: title,
      message: message,
      messageListenable: messageListenable,
      duration: duration,
      autoDismiss: autoDismiss,
      onFinished: removeOnce,
    ),
  );
  _activeFloatingToastEntry = entry;
  _activeFloatingToastOwner = owner;
  _activeFloatingToastRemover = removeOnce;
  overlay.insert(entry);
}

/// Dismisses the active floating overlay toast. When [owner] is provided,
/// only dismisses the toast if it was posted by that same [owner].
void dismissMoyueOverlayMessage({Object? owner}) {
  if (owner != null && !identical(_activeFloatingToastOwner, owner)) {
    return;
  }
  final remover = _activeFloatingToastRemover;
  _activeFloatingToastEntry = null;
  _activeFloatingToastOwner = null;
  _activeFloatingToastRemover = null;
  remover?.call();
}

/// Shared floating status pill used by both transient overlay messages and the
/// double-back exit confirmation toast so visual tone stays consistent.
class MoyueFloatingPill extends StatelessWidget {
  const MoyueFloatingPill({
    required this.message,
    this.title,
    super.key,
  });

  final String? title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Material(
        key: const ValueKey('moyue-floating-toast'),
        color: theme.colorScheme.inverseSurface.withValues(
          alpha: inkMode ? 1 : 0.9,
        ),
        elevation: inkMode ? 0 : 2,
        shadowColor: Colors.black.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: title == null
              ? Text(
                  message,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onInverseSurface,
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title!,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onInverseSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onInverseSurface.withValues(
                          alpha: 0.9,
                        ),
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _FloatingToastPill extends StatefulWidget {
  const _FloatingToastPill({
    required this.message,
    required this.duration,
    required this.onFinished,
    this.title,
    this.autoDismiss = true,
    this.messageListenable,
  });

  final String? title;
  final String message;
  final ValueListenable<String>? messageListenable;
  final Duration duration;
  final bool autoDismiss;
  final VoidCallback onFinished;

  @override
  State<_FloatingToastPill> createState() => _FloatingToastPillState();
}

class _FloatingToastPillState extends State<_FloatingToastPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  Timer? _dismissTimer;
  bool _started = false;
  bool _dismissing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final motionDuration = moyueMotionDuration(
      context,
      const Duration(milliseconds: 180),
    );
    _controller.duration = motionDuration;
    if (motionDuration == Duration.zero) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
    if (widget.autoDismiss) {
      _dismissTimer = Timer(widget.duration, _beginDismiss);
    }
  }

  Future<void> _beginDismiss() async {
    if (!mounted || _dismissing) return;
    _dismissing = true;
    if (_controller.duration == Duration.zero) {
      widget.onFinished();
      return;
    }
    try {
      await _controller.reverse();
    } on TickerCanceled {
      return;
    }
    if (mounted) {
      widget.onFinished();
    }
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: 20,
      right: 20,
      bottom: bottomPadding + (inkMode ? 84 : 106),
      child: IgnorePointer(
        child: Center(
          child: FadeTransition(
            opacity: _curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.12),
                end: Offset.zero,
              ).animate(_curved),
              child: widget.messageListenable == null
                  ? MoyueFloatingPill(
                      title: widget.title,
                      message: widget.message,
                    )
                  : ValueListenableBuilder<String>(
                      valueListenable: widget.messageListenable!,
                      builder: (context, liveMessage, _) => MoyueFloatingPill(
                        title: widget.title,
                        message: liveMessage,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact document message: the content itself is passive, while tapping
/// anywhere around it dismisses the message.
class MoyueTransientMessageOverlay extends StatelessWidget {
  const MoyueTransientMessageOverlay({
    required this.message,
    required this.bottomInset,
    required this.onDismiss,
    super.key,
  });

  final String? message;
  final double bottomInset;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: message == null,
      child: AnimatedSwitcher(
        duration: moyueMotionDuration(
          context,
          const Duration(milliseconds: 180),
        ),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.06),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: message == null
            ? const SizedBox.shrink(key: ValueKey('moyue-message-empty'))
            : _MessageSurface(
                key: const ValueKey('moyue-message-visible'),
                message: message!,
                bottomInset: bottomInset,
                onDismiss: onDismiss,
              ),
      ),
    );
  }
}

class _MessageSurface extends StatelessWidget {
  const _MessageSurface({
    required this.message,
    required this.bottomInset,
    required this.onDismiss,
    super.key,
  });

  final String message;
  final double bottomInset;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      GestureDetector(
        key: const ValueKey('moyue-message-outside-area'),
        behavior: HitTestBehavior.opaque,
        onTap: onDismiss,
      ),
      Positioned(
        left: 24,
        right: 24,
        bottom: bottomInset,
        child: Center(
          child: GestureDetector(
            key: const ValueKey('moyue-message-content'),
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Material(
                color: Theme.of(context).colorScheme.inverseSurface,
                elevation: 3,
                shadowColor: Colors.black.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onInverseSurface,
                      height: 1.3,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
