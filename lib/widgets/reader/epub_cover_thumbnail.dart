import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

/// Shared in-memory LRU cache for book cover thumbnail bytes so scrolling the
/// library never flickers or re-reads cover blobs from disk.
typedef _Cover = ({Uint8List bytes, Size size});
final _coverBytesCache = <String, _Cover>{};
final _pendingCovers = <String, Future<_Cover?>>{};
const _coverBudget = 12 * 1024 * 1024;
int _coverBytes = 0;

Future<_Cover?> _loadCover(String path) =>
    _pendingCovers.putIfAbsent(path, () async {
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? descriptor;
      try {
        final bytes = await MoyueStorageService.instance.readBookCover(path);
        if (bytes == null || bytes.isEmpty) return null;
        buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final cover = (
          bytes: bytes,
          size: Size(descriptor.width.toDouble(), descriptor.height.toDouble()),
        );
        if (bytes.length <= _coverBudget) {
          _coverBytesCache[path] = cover;
          _coverBytes += bytes.length;
          while (_coverBytesCache.length > 80 || _coverBytes > _coverBudget) {
            _coverBytes -= _coverBytesCache
                .remove(_coverBytesCache.keys.first)!
                .bytes
                .length;
          }
        }
        return cover;
      } on Object {
        return null;
      } finally {
        descriptor?.dispose();
        buffer?.dispose();
        _pendingCovers.remove(path);
      }
    });

const ColorFilter _inkMonochromeFilter = ColorFilter.matrix(<double>[
  0.33,
  0.59,
  0.11,
  0,
  -14,
  0.33,
  0.59,
  0.11,
  0,
  -14,
  0.33,
  0.59,
  0.11,
  0,
  -14,
  0,
  0,
  0,
  1,
  0,
]);

String formatBookWordCount(int chars, {required bool chinese}) {
  if (chars <= 0) return chinese ? '0 字' : '0 chars';
  if (chinese) {
    if (chars >= 10000) {
      final wan = chars / 10000.0;
      return wan >= 100
          ? '${wan.toStringAsFixed(0)} 万字'
          : '${wan.toStringAsFixed(1)} 万字';
    }
    return '$chars 字';
  }
  if (chars >= 1000000) return '${(chars / 1000000.0).toStringAsFixed(1)}M';
  if (chars >= 1000) return '${(chars / 1000.0).toStringAsFixed(1)}K';
  return '$chars';
}

String formatBookFileSize(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}

/// Compact paper-framed cover thumbnail for EPUB books.
///
/// Renders the extracted cover image when available, or a restrained paper-only
/// typographic cover (first character inside a thin hairline frame) when the
/// EPUB does not bundle cover artwork.
class EpubCoverThumbnail extends StatefulWidget {
  const EpubCoverThumbnail({
    required this.title,
    this.coverBlobPath,
    this.width = 42,
    this.height = 58,
    this.deferReveal,
    super.key,
  });

  final String title;
  final String? coverBlobPath;
  final double width;
  final double height;

  /// Optional motion gate (e.g. [MoyueListReorderTracker.animating]).
  /// Disk loading still runs immediately in the background, but applying an
  /// uncached cover via [setState] waits until this notifier becomes false so
  /// list entrance animations stay free of mid-flight image decodes.
  final ValueListenable<bool>? deferReveal;

  @override
  State<EpubCoverThumbnail> createState() => _EpubCoverThumbnailState();
}

class _EpubCoverThumbnailState extends State<EpubCoverThumbnail> {
  _Cover? _cover;
  _Cover? _pendingCover;
  String? _loadedPath;
  ValueListenable<bool>? _listeningGate;

  @override
  void initState() {
    super.initState();
    _syncCover();
  }

  @override
  void didUpdateWidget(covariant EpubCoverThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverBlobPath != widget.coverBlobPath) {
      _detachGate();
      _pendingCover = null;
      _syncCover();
      return;
    }
    if (oldWidget.deferReveal != widget.deferReveal && _pendingCover != null) {
      _detachGate();
      final nextGate = widget.deferReveal;
      if (nextGate != null && nextGate.value) {
        _attachGate(nextGate);
      } else {
        _cover = _pendingCover;
        _pendingCover = null;
      }
    }
  }

  void _attachGate(ValueListenable<bool> gate) {
    if (identical(_listeningGate, gate)) return;
    _detachGate();
    _listeningGate = gate;
    gate.addListener(_onGateChanged);
  }

  void _detachGate() {
    _listeningGate?.removeListener(_onGateChanged);
    _listeningGate = null;
  }

  void _onGateChanged() {
    final gate = _listeningGate;
    if (gate == null || gate.value) return;
    _detachGate();
    final pending = _pendingCover;
    _pendingCover = null;
    if (!mounted || pending == null) return;
    setState(() => _cover = pending);
  }

  void _syncCover() {
    final path = widget.coverBlobPath;
    _loadedPath = path;
    _cover = null;
    _pendingCover = null;
    if (path == null || path.isEmpty) return;
    final cached = _coverBytesCache.remove(path);
    if (cached != null) {
      _coverBytesCache[path] = cached;
      _cover = cached;
      return;
    }
    _loadCover(path).then((loaded) {
      if (!mounted || _loadedPath != path || loaded == null) return;
      final gate = widget.deferReveal;
      if (gate != null && gate.value) {
        _pendingCover = loaded;
        _attachGate(gate);
        return;
      }
      setState(() => _cover = loaded);
    });
  }

  @override
  void dispose() {
    _detachGate();
    _pendingCover = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final radius = BorderRadius.circular(inkMode ? 2 : 4);

    final borderColor = inkMode
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: dark ? 0.16 : 0.12);

    Widget inner;
    final cover = _cover;
    if (cover != null) {
      final img = Image.memory(
        cover.bytes,
        cacheWidth: readerImageDecodeWidth(
          source: cover.size,
          display: Size(widget.width, widget.height),
          pixelRatio: MediaQuery.devicePixelRatioOf(context),
          fit: BoxFit.cover,
        ),
        width: widget.width,
        height: widget.height,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _PaperDefaultCover(
          title: widget.title,
          width: widget.width,
          height: widget.height,
          inkMode: inkMode,
        ),
      );
      inner = inkMode
          ? ColorFiltered(colorFilter: _inkMonochromeFilter, child: img)
          : img;
    } else {
      inner = _PaperDefaultCover(
        title: widget.title,
        width: widget.width,
        height: widget.height,
        inkMode: inkMode,
      );
    }

    return Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: inkMode
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.36 : 0.12),
                  blurRadius: 5,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            inner,
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: borderColor,
                    width: inkMode ? 1.0 : 0.6,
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

class _PaperDefaultCover extends StatelessWidget {
  const _PaperDefaultCover({
    required this.title,
    required this.width,
    required this.height,
    required this.inkMode,
  });

  final String title;
  final double width;
  final double height;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final trimmed = title.trim();
    final glyph = trimmed.isEmpty ? '书' : trimmed.characters.first;
    final fontSize = (width * 0.38).clamp(14.0, 28.0);
    final frameInset = (width * 0.11).clamp(4.0, 8.0);

    return ColoredBox(
      color: inkMode
          ? colors.surface
          : Color.alphaBlend(
              colors.onSurface.withValues(alpha: 0.045),
              colors.surfaceContainerHigh,
            ),
      child: Padding(
        padding: EdgeInsets.all(frameInset),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              color: inkMode
                  ? colors.onSurface.withValues(alpha: 0.7)
                  : colors.onSurface.withValues(alpha: 0.22),
              width: 0.7,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                glyph,
                maxLines: 1,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  height: 1.1,
                  color: colors.onSurface,
                ),
              ),
              SizedBox(height: width * 0.08),
              Container(
                width: width * 0.28,
                height: 0.8,
                color: colors.onSurface.withValues(alpha: inkMode ? 0.8 : 0.32),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
