import 'dart:convert';

import 'package:moyue_application/models/feed_models.dart';

enum RssContentOrigin {
  cache,
  feedFullText,
  httpReadability,
  webViewReadability,
  summaryFallback,
}

enum RssBlockType {
  heading,
  paragraph,
  blockquote,
  listItem,
  codeBlock,
  mathBlock,
  image,
  divider,
}

class RssContentBlock {
  const RssContentBlock({
    required this.type,
    this.text = '',
    this.level = 0,
    this.ordered = false,
    this.imageUrl,
    this.language,
  });

  final RssBlockType type;
  final String text;
  final int level;
  final bool ordered;
  final String? imageUrl;
  final String? language;

  bool get isImage => type == RssBlockType.image;

  Map<String, Object?> toJson() => {
    'type': type.name,
    'text': text,
    'level': level,
    'ordered': ordered,
    if (imageUrl != null) 'imageUrl': imageUrl,
    if (language != null && language!.isNotEmpty) 'language': language,
  };

  factory RssContentBlock.fromJson(Map<String, Object?> json) {
    final typeName = json['type'] as String? ?? RssBlockType.paragraph.name;
    final type = RssBlockType.values.firstWhere(
      (value) => value.name == typeName,
      orElse: () => RssBlockType.paragraph,
    );
    return RssContentBlock(
      type: type,
      text: json['text'] as String? ?? '',
      level: (json['level'] as num?)?.toInt() ?? 0,
      ordered: json['ordered'] as bool? ?? false,
      imageUrl: json['imageUrl'] as String?,
      language: json['language'] as String?,
    );
  }
}

class RssReaderArticle {
  const RssReaderArticle({
    required this.articleId,
    required this.title,
    required this.sourceTitle,
    required this.blocks,
    required this.origin,
    required this.extractedAt,
    this.author,
    this.publishedAt,
    this.link,
  });

  final String articleId;
  final String title;
  final String sourceTitle;
  final String? author;
  final DateTime? publishedAt;
  final Uri? link;
  final List<RssContentBlock> blocks;
  final RssContentOrigin origin;
  final DateTime extractedAt;

  int get textLength => blocks.fold<int>(
    0,
    (sum, block) => block.isImage ? sum : sum + block.text.trim().length,
  );

  int get imageCount => blocks.where((block) => block.isImage).length;

  bool get isSubstantial =>
      textLength >= 180 ||
      (textLength >= 80 &&
          blocks.where((b) => !b.isImage && b.text.trim().length >= 16).length >=
              2);

  RssReaderArticle copyWith({
    String? title,
    String? sourceTitle,
    String? author,
    DateTime? publishedAt,
    Uri? link,
    List<RssContentBlock>? blocks,
    RssContentOrigin? origin,
    DateTime? extractedAt,
  }) => RssReaderArticle(
    articleId: articleId,
    title: title ?? this.title,
    sourceTitle: sourceTitle ?? this.sourceTitle,
    author: author ?? this.author,
    publishedAt: publishedAt ?? this.publishedAt,
    link: link ?? this.link,
    blocks: blocks ?? this.blocks,
    origin: origin ?? this.origin,
    extractedAt: extractedAt ?? this.extractedAt,
  );

  /// Converts the extracted reader article into clean Markdown for saving
  /// directly into Moyue's local library. When [imageUrlOverrides] maps a
  /// remote image URL to a local relative path (e.g. `images/rss_xxxx.jpg`),
  /// the local path is written instead.
  String toMarkdown({
    bool includeImages = true,
    Map<String, String> imageUrlOverrides = const {},
  }) {
    final buffer = StringBuffer();
    final cleanTitle = title.trim().isEmpty ? sourceTitle.trim() : title.trim();
    if (cleanTitle.isNotEmpty) {
      buffer.writeln('# $cleanTitle');
      buffer.writeln();
    }

    final meta = <String>[];
    if (sourceTitle.trim().isNotEmpty) meta.add(sourceTitle.trim());
    if (author != null && author!.trim().isNotEmpty) meta.add(author!.trim());
    if (publishedAt != null) {
      final d = publishedAt!.toLocal();
      final mm = d.month.toString().padLeft(2, '0');
      final dd = d.day.toString().padLeft(2, '0');
      meta.add('${d.year}-$mm-$dd');
    }
    if (meta.isNotEmpty || link != null) {
      if (meta.isNotEmpty) {
        buffer.writeln('> ${meta.join('  ')}');
      }
      if (link != null) {
        buffer.writeln('> 原文链接：<$link>');
      }
      buffer.writeln();
    }

    for (final block in blocks) {
      switch (block.type) {
        case RssBlockType.heading:
          final depth = block.level.clamp(2, 4);
          buffer.writeln('${'#' * depth} ${block.text.trim()}');
          buffer.writeln();
        case RssBlockType.paragraph:
          final text = block.text.trim();
          if (text.isNotEmpty) {
            buffer.writeln(text);
            buffer.writeln();
          }
        case RssBlockType.blockquote:
          final lines = block.text
              .trim()
              .split('\n')
              .map((line) => '> ${line.trim()}')
              .join('\n');
          if (lines.isNotEmpty) {
            buffer.writeln(lines);
            buffer.writeln();
          }
        case RssBlockType.listItem:
          final prefix = block.ordered ? '${block.level > 0 ? block.level : 1}.' : '-';
          buffer.writeln('$prefix ${block.text.trim()}');
          buffer.writeln();
        case RssBlockType.codeBlock:
          final lang = block.language?.trim() ?? '';
          buffer.writeln('```$lang');
          buffer.writeln(block.text.trimRight());
          buffer.writeln('```');
          buffer.writeln();
        case RssBlockType.mathBlock:
          final tex = block.text.trim();
          if (tex.isNotEmpty) {
            buffer.writeln(r'$$');
            buffer.writeln(tex);
            buffer.writeln(r'$$');
            buffer.writeln();
          }
        case RssBlockType.image:
          if (includeImages &&
              block.imageUrl != null &&
              block.imageUrl!.isNotEmpty) {
            final alt = block.text.trim().replaceAll('[', '').replaceAll(']', '');
            final targetUrl =
                imageUrlOverrides[block.imageUrl!] ?? block.imageUrl!;
            buffer.writeln('![$alt]($targetUrl)');
            buffer.writeln();
          }
        case RssBlockType.divider:
          buffer.writeln('---');
          buffer.writeln();
      }
    }

    return buffer.toString().trimRight();
  }

  Map<String, Object?> toJson() => {
    'articleId': articleId,
    'title': title,
    'sourceTitle': sourceTitle,
    if (author != null) 'author': author,
    if (publishedAt != null) 'publishedAt': publishedAt!.toIso8601String(),
    if (link != null) 'link': link.toString(),
    'blocks': blocks.map((block) => block.toJson()).toList(growable: false),
    'origin': origin.name,
    'extractedAt': extractedAt.toIso8601String(),
  };

  String encodeJson() => jsonEncode(toJson());

  static RssReaderArticle? decodeJson(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final typed = map.cast<String, Object?>();
      final rawBlocks = typed['blocks'];
      if (rawBlocks is! List) return null;
      final blocks = <RssContentBlock>[];
      for (final item in rawBlocks) {
        if (item is Map) {
          blocks.add(RssContentBlock.fromJson(item.cast<String, Object?>()));
        }
      }
      final originName =
          typed['origin'] as String? ?? RssContentOrigin.cache.name;
      final origin = RssContentOrigin.values.firstWhere(
        (value) => value.name == originName,
        orElse: () => RssContentOrigin.cache,
      );
      return RssReaderArticle(
        articleId: typed['articleId'] as String? ?? '',
        title: typed['title'] as String? ?? '',
        sourceTitle: typed['sourceTitle'] as String? ?? '',
        author: typed['author'] as String?,
        publishedAt: typed['publishedAt'] is String
            ? DateTime.tryParse(typed['publishedAt'] as String)
            : null,
        link: typed['link'] is String
            ? Uri.tryParse(typed['link'] as String)
            : null,
        blocks: blocks,
        origin: origin,
        extractedAt: typed['extractedAt'] is String
            ? DateTime.tryParse(typed['extractedAt'] as String) ??
                  DateTime.now()
            : DateTime.now(),
      );
    } on Object {
      return null;
    }
  }

  factory RssReaderArticle.fromSummaryFallback(FeedArticle article) {
    final summary = article.summary.trim();
    return RssReaderArticle(
      articleId: article.id,
      title: article.title,
      sourceTitle: article.sourceTitle,
      author: article.author,
      publishedAt: article.publishedAt,
      link: article.link,
      blocks: summary.isEmpty
          ? const []
          : [RssContentBlock(type: RssBlockType.paragraph, text: summary)],
      origin: RssContentOrigin.summaryFallback,
      extractedAt: DateTime.now(),
    );
  }
}
