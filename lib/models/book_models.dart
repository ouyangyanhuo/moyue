import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EpubReadingMode { paged, scroll }

enum EpubPageTurnStyle {
  cover,
  slide,
  curl,
  inkWash;

  static EpubPageTurnStyle fromCode(Object? code) {
    for (final value in values) {
      if (value.name == code) return value;
    }
    return EpubPageTurnStyle.cover;
  }
}

@immutable
class BookTocEntry {
  const BookTocEntry({
    required this.title,
    required this.chapterIndex,
    this.anchor,
    this.level = 0,
    this.children = const [],
  });

  final String title;
  final int chapterIndex;
  final String? anchor;
  final int level;
  final List<BookTocEntry> children;

  Map<String, Object?> toJson() => {
    't': title,
    'c': chapterIndex,
    if (anchor != null && anchor!.isNotEmpty) 'a': anchor,
    if (level > 0) 'l': level,
    if (children.isNotEmpty)
      'k': [for (final child in children) child.toJson()],
  };

  static BookTocEntry fromJson(Map<String, Object?> json) {
    final rawChildren = json['k'];
    return BookTocEntry(
      title: (json['t'] as String?) ?? '',
      chapterIndex: (json['c'] as num?)?.toInt() ?? 0,
      anchor: json['a'] as String?,
      level: (json['l'] as num?)?.toInt() ?? 0,
      children: rawChildren is List
          ? [
              for (final item in rawChildren)
                if (item is Map)
                  BookTocEntry.fromJson(item.cast<String, Object?>()),
            ]
          : const [],
    );
  }

  /// Flattens the nested TOC tree into display order with resolved indentation
  /// depth (`0..3`).
  static List<BookTocEntry> flatten(
    List<BookTocEntry> entries, [
    int depth = 0,
  ]) {
    final out = <BookTocEntry>[];
    for (final entry in entries) {
      final resolvedLevel = entry.level > 0 ? entry.level : depth;
      out.add(
        BookTocEntry(
          title: entry.title,
          chapterIndex: entry.chapterIndex,
          anchor: entry.anchor,
          level: resolvedLevel.clamp(0, 3),
        ),
      );
      if (entry.children.isNotEmpty) {
        out.addAll(flatten(entry.children, resolvedLevel + 1));
      }
    }
    return out;
  }

  static String encodeList(List<BookTocEntry> entries) =>
      jsonEncode([for (final entry in entries) entry.toJson()]);

  static List<BookTocEntry> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map) BookTocEntry.fromJson(item.cast<String, Object?>()),
      ];
    } on Object {
      return const [];
    }
  }
}

@immutable
class BookSpineItem {
  const BookSpineItem({
    required this.index,
    required this.title,
    required this.charCount,
    this.href,
  });

  final int index;
  final String title;
  final int charCount;

  /// EPUB archive-relative path for this chapter.
  final String? href;

  Map<String, Object?> toJson() => {
    'i': index,
    't': title,
    'n': charCount,
    if (href != null) 'h': href,
  };

  static BookSpineItem fromJson(Map<String, Object?> json) => BookSpineItem(
    index: (json['i'] as num?)?.toInt() ?? 0,
    title: (json['t'] as String?) ?? '',
    charCount: (json['n'] as num?)?.toInt() ?? 0,
    href: json['h'] as String?,
  );

  static String encodeList(List<BookSpineItem> items) =>
      jsonEncode([for (final item in items) item.toJson()]);

  static List<BookSpineItem> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map) BookSpineItem.fromJson(item.cast<String, Object?>()),
      ];
    } on Object {
      return const [];
    }
  }
}

@immutable
class BookIndexData {
  const BookIndexData({
    required this.documentId,
    this.author,
    this.description,
    this.coverBlobPath,
    this.encoding,
    required this.chapterCount,
    required this.totalChars,
    required this.fileSizeBytes,
    required this.toc,
    required this.spine,
    this.contentHash,
    this.indexedEpub = false,
  });

  final String documentId;
  final String? author;
  final String? description;
  final String? coverBlobPath;
  final String? encoding;
  final int chapterCount;
  final int totalChars;
  final int fileSizeBytes;
  final List<BookTocEntry> toc;
  final List<BookSpineItem> spine;
  final String? contentHash;
  final bool indexedEpub;

  static final _prefixes = Expando<List<int>>();

  List<int> get _chapterOffsets => _prefixes[this] ??= () {
    final offsets = <int>[0];
    for (final chapter in spine) {
      offsets.add(offsets.last + chapter.charCount);
    }
    return offsets;
  }();

  /// Cumulative character offset before [chapterIndex], used to map chapter +
  /// intra-chapter fraction to a monotonic `0.0..1.0` whole-book progress.
  double bookFractionFor({
    required int chapterIndex,
    required double chapterFraction,
  }) {
    if (spine.isEmpty) return 0;
    final clampedIndex = chapterIndex.clamp(0, spine.length - 1);
    final offsets = _chapterOffsets;
    final total = totalChars > 0 ? totalChars : offsets.last;
    if (total <= 0) {
      return ((clampedIndex + chapterFraction.clamp(0.0, 1.0)) / spine.length)
          .clamp(0.0, 1.0);
    }
    final before = offsets[clampedIndex];
    final current = spine[clampedIndex].charCount;
    return ((before + current * chapterFraction.clamp(0.0, 1.0)) / total).clamp(
      0.0,
      1.0,
    );
  }

  /// Resolves a whole-book fraction (`0.0..1.0`) back to a chapter index and
  /// intra-chapter fraction (`0.0..1.0`).
  ({int chapterIndex, double chapterFraction}) locateFraction(double fraction) {
    if (spine.isEmpty) return (chapterIndex: 0, chapterFraction: 0);
    final f = fraction.clamp(0.0, 1.0);
    final offsets = _chapterOffsets;
    final total = totalChars > 0 ? totalChars : offsets.last;
    if (total <= 0) {
      final scaled = f * spine.length;
      final index = scaled.floor().clamp(0, spine.length - 1);
      return (
        chapterIndex: index,
        chapterFraction: (scaled - index).clamp(0.0, 1.0),
      );
    }
    final targetChar = f * total;
    var low = 0;
    var high = spine.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (offsets[middle + 1] < targetChar) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final length = spine[low].charCount;
    return (
      chapterIndex: low,
      chapterFraction: length > 0
          ? ((targetChar - offsets[low]) / length).clamp(0.0, 1.0)
          : 0.0,
    );
  }
}

@immutable
class BookFootnote {
  const BookFootnote({
    required this.id,
    required this.label,
    required this.text,
  });

  final String id;
  final String label;
  final String text;
}

@immutable
class BookChapterContent {
  const BookChapterContent({
    required this.chapterIndex,
    required this.title,
    required this.charCount,
    this._html,
    this.epubSections = const [],
    this.epubAnchorSections = const {},
    this.baseDir = '',
    this.footnotes = const {},
    this.epubPositionIds = const {},
  });

  final int chapterIndex;
  final String title;
  final int charCount;

  /// Cleaned XHTML markup for EPUB chapters.
  final String? _html;
  final List<String> epubSections;
  final Map<String, int> epubAnchorSections;
  String? get html =>
      _html ?? (epubSections.isEmpty ? null : epubSections.join());
  // 缓存计费只读取连续缓冲区大小，避免为了统计长度提前解码整章。
  int get htmlLength {
    final sections = epubSections;
    if (sections is HtmlSections) return (sections.byteLength + 1) ~/ 2;
    return _html?.length ?? sections.fold(0, (n, s) => n + s.length);
  }

  /// Archive-relative base directory of the chapter XHTML (for resolving
  /// relative image paths in EPUB).
  final String baseDir;

  /// Map from footnote ID (without leading `#`) to resolved footnote entry.
  final Map<String, BookFootnote> footnotes;
  final Set<String> epubPositionIds;

  // 已分块的章节只保存分块，避免同时存储拼接后的整章 HTML。
  Map<String, Object?> toCache() => {
    'index': chapterIndex,
    'title': title,
    'count': charCount,
    'html': _html,
    'sections': epubSections,
    'anchors': epubAnchorSections,
    'base': baseDir,
    'positions': epubPositionIds.toList(),
    'notes': [
      for (final n in footnotes.values) [n.id, n.label, n.text],
    ],
  };

  factory BookChapterContent.fromCache(Map<String, dynamic> data) {
    return BookChapterContent(
      chapterIndex: data['index'],
      title: data['title'],
      charCount: data['count'],
      html: data['html'],
      baseDir: data['base'],
      epubSections: List<String>.from(data['sections']),
      epubAnchorSections: Map<String, int>.from(data['anchors']),
      epubPositionIds: Set<String>.from(data['positions']),
      footnotes: {
        for (final n in data['notes'])
          n[0] as String: BookFootnote(id: n[0], label: n[1], text: n[2]),
      },
    );
  }
}

@immutable
class BookContentPosition {
  const BookContentPosition(
    this.blockId,
    this.textOffset, {
    this.imageFraction,
    this.anchorDy = 0,
  });

  final String blockId;
  final int textOffset;

  /// Relative position of the reading line within a potentially multi-page image.
  final double? imageFraction;

  /// Signed distance from the reading line to the caret or image top.
  /// Preserves a partial line at either chapter boundary across re-layouts.
  final double anchorDy;

  String encode() => jsonEncode({
    'block': blockId,
    'offset': textOffset,
    if (imageFraction != null) 'imageFraction': imageFraction,
    if (anchorDy != 0) 'anchorDy': anchorDy,
  });

  static BookContentPosition? decode(String? raw) {
    if (raw == null) return null;
    try {
      final value = jsonDecode(raw);
      if (value case {'block': final String block, 'offset': final int offset}
          when block.isNotEmpty && offset >= 0) {
        final fraction = value['imageFraction'];
        final dy = value['anchorDy'];
        return BookContentPosition(
          block,
          offset,
          anchorDy: dy is num && dy.isFinite ? dy.toDouble() : 0,
          imageFraction: fraction is num && fraction >= 0 && fraction <= 1
              ? fraction.toDouble()
              : null,
        );
      }
    } on FormatException {
      // Old bookmarks have no content address.
    }
    return null;
  }
}

@immutable
class BookBookmark {
  const BookBookmark({
    required this.id,
    required this.documentId,
    required this.chapterIndex,
    required this.charOffset,
    required this.fraction,
    required this.chapterTitle,
    required this.excerpt,
    required this.createdAt,
    this.contentPosition,
  });

  final String id;
  final String documentId;
  final int chapterIndex;
  final int charOffset;
  final double fraction;
  final String chapterTitle;
  final String excerpt;
  final DateTime createdAt;
  final BookContentPosition? contentPosition;
}

@immutable
class EpubReaderSettings {
  const EpubReaderSettings({
    this.readingMode = EpubReadingMode.paged,
    this.pageTurnStyle = EpubPageTurnStyle.cover,
    this.fontSize = 17.0,
    this.lineHeight = 1.82,
    this.horizontalPadding = 22.0,
    this.firstLineIndent = true,
    this.showHeaderFooter = true,
    this.tapToTurnPage = true,
  });

  final EpubReadingMode readingMode;
  final EpubPageTurnStyle pageTurnStyle;
  final double fontSize;
  final double lineHeight;
  final double horizontalPadding;
  final bool firstLineIndent;
  final bool showHeaderFooter;
  final bool tapToTurnPage;

  EpubReaderSettings copyWith({
    EpubReadingMode? readingMode,
    EpubPageTurnStyle? pageTurnStyle,
    double? fontSize,
    double? lineHeight,
    double? horizontalPadding,
    bool? firstLineIndent,
    bool? showHeaderFooter,
    bool? tapToTurnPage,
  }) => EpubReaderSettings(
    readingMode: readingMode ?? this.readingMode,
    pageTurnStyle: pageTurnStyle ?? this.pageTurnStyle,
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    horizontalPadding: horizontalPadding ?? this.horizontalPadding,
    firstLineIndent: firstLineIndent ?? this.firstLineIndent,
    showHeaderFooter: showHeaderFooter ?? this.showHeaderFooter,
    tapToTurnPage: tapToTurnPage ?? this.tapToTurnPage,
  );

  @override
  bool operator ==(Object other) =>
      other is EpubReaderSettings &&
      other.readingMode == readingMode &&
      other.pageTurnStyle == pageTurnStyle &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.horizontalPadding == horizontalPadding &&
      other.firstLineIndent == firstLineIndent &&
      other.showHeaderFooter == showHeaderFooter &&
      other.tapToTurnPage == tapToTurnPage;

  @override
  int get hashCode => Object.hash(
    readingMode,
    pageTurnStyle,
    fontSize,
    lineHeight,
    horizontalPadding,
    firstLineIndent,
    showHeaderFooter,
    tapToTurnPage,
  );
}

class EpubReaderPreferences {
  EpubReaderPreferences._();
  static final instance = EpubReaderPreferences._();

  static const _storageKey = 'reader.book.settings.v1';
  SharedPreferencesAsync get _store => SharedPreferencesAsync();
  final ValueNotifier<EpubReaderSettings> notifier = ValueNotifier(
    const EpubReaderSettings(),
  );
  bool _loaded = false;

  EpubReaderSettings get current => notifier.value;

  Future<EpubReaderSettings> load() async {
    if (_loaded) return notifier.value;
    try {
      final raw = await _store.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final mode = decoded['mode'] == 'scroll'
              ? EpubReadingMode.scroll
              : EpubReadingMode.paged;
          final turnStyle = EpubPageTurnStyle.fromCode(decoded['turnStyle']);
          final fontSize = ((decoded['fontSize'] as num?)?.toDouble() ?? 17.0)
              .clamp(13.0, 26.0);
          final lineHeight =
              ((decoded['lineHeight'] as num?)?.toDouble() ?? 1.82).clamp(
                1.4,
                2.3,
              );
          final horizontalPadding =
              ((decoded['padding'] as num?)?.toDouble() ?? 22.0).clamp(
                12.0,
                38.0,
              );
          final indent = decoded['indent'] is bool
              ? decoded['indent'] as bool
              : true;
          final showHeaderFooter = decoded['headerFooter'] is bool
              ? decoded['headerFooter'] as bool
              : true;
          final tapToTurnPage = decoded['tapToTurnPage'] is bool
              ? decoded['tapToTurnPage'] as bool
              : true;
          notifier.value = EpubReaderSettings(
            readingMode: mode,
            pageTurnStyle: turnStyle,
            fontSize: fontSize,
            lineHeight: lineHeight,
            horizontalPadding: horizontalPadding,
            firstLineIndent: indent,
            showHeaderFooter: showHeaderFooter,
            tapToTurnPage: tapToTurnPage,
          );
        }
      }
    } on Object {
      // Fall back to defaults on corrupt or unavailable preferences.
    }
    _loaded = true;
    return notifier.value;
  }

  Future<void> update(EpubReaderSettings next) async {
    notifier.value = next;
    _loaded = true;
    try {
      await _store.setString(
        _storageKey,
        jsonEncode({
          'mode': next.readingMode.name,
          'turnStyle': next.pageTurnStyle.name,
          'fontSize': next.fontSize,
          'lineHeight': next.lineHeight,
          'padding': next.horizontalPadding,
          'indent': next.firstLineIndent,
          'headerFooter': next.showHeaderFooter,
          'tapToTurnPage': next.tapToTurnPage,
        }),
      );
    } on Object {
      // Ignore persistence failures in ephemeral test bindings.
    }
  }
}
