import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';

/// Shared in-memory LRU cache for book cover thumbnail bytes so scrolling the
/// library never flickers or re-reads cover blobs from disk.
final LinkedHashMap<String, Uint8List?> _coverBytesCache =
    LinkedHashMap<String, Uint8List?>();
const int _maxCachedCovers = 80;

const ColorFilter _inkMonochromeFilter = ColorFilter.matrix(<double>[
  0.33, 0.59, 0.11, 0, -14,
  0.33, 0.59, 0.11, 0, -14,
  0.33, 0.59, 0.11, 0, -14,
  0, 0, 0, 1, 0,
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
class BookCoverThumbnail extends StatefulWidget {
  const BookCoverThumbnail({
    required this.title,
    this.coverBlobPath,
    this.width = 42,
    this.height = 58,
    super.key,
  });

  final String title;
  final String? coverBlobPath;
  final double width;
  final double height;

  @override
  State<BookCoverThumbnail> createState() => _BookCoverThumbnailState();
}

class _BookCoverThumbnailState extends State<BookCoverThumbnail> {
  Uint8List? _bytes;
  String? _loadedPath;

  @override
  void initState() {
    super.initState();
    _syncCover();
  }

  @override
  void didUpdateWidget(covariant BookCoverThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverBlobPath != widget.coverBlobPath) {
      _syncCover();
    }
  }

  void _syncCover() {
    final path = widget.coverBlobPath;
    if (path == null || path.isEmpty) {
      _bytes = null;
      _loadedPath = null;
      return;
    }
    if (_coverBytesCache.containsKey(path)) {
      final cached = _coverBytesCache.remove(path);
      _coverBytesCache[path] = cached;
      _bytes = cached;
      _loadedPath = path;
      return;
    }
    _bytes = null;
    _loadedPath = path;
    MoyueStorageService.instance.readBlobBytes(path).then((loaded) {
      _rememberCover(path, loaded);
      if (!mounted || _loadedPath != path) return;
      setState(() => _bytes = loaded);
    });
  }

  static void _rememberCover(String path, Uint8List? bytes) {
    _coverBytesCache.remove(path);
    _coverBytesCache[path] = bytes;
    while (_coverBytesCache.length > _maxCachedCovers) {
      _coverBytesCache.remove(_coverBytesCache.keys.first);
    }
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
    final bytes = _bytes;
    if (bytes != null && bytes.isNotEmpty) {
      final img = Image.memory(
        bytes,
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
