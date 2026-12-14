class FeedSource {
  const FeedSource({
    required this.id,
    required this.title,
    required this.url,
    this.unreadCount = 0,
    this.rawFilePath,
    this.indexHash,
    this.siteUrl,
    this.iconUrl,
    this.hasCustomTitle = false,
    this.lastRefreshedAt,
  });

  final String id;
  final String title;
  final Uri url;
  final int unreadCount;
  final String? rawFilePath;
  final String? indexHash;
  final Uri? siteUrl;
  final Uri? iconUrl;
  final bool hasCustomTitle;
  final DateTime? lastRefreshedAt;

  FeedSource copyWith({
    String? title,
    Uri? url,
    int? unreadCount,
    String? rawFilePath,
    String? indexHash,
    Uri? siteUrl,
    Uri? iconUrl,
    bool? hasCustomTitle,
    DateTime? lastRefreshedAt,
    bool clearLastRefreshedAt = false,
  }) => FeedSource(
    id: id,
    title: title ?? this.title,
    url: url ?? this.url,
    unreadCount: unreadCount ?? this.unreadCount,
    rawFilePath: rawFilePath ?? this.rawFilePath,
    indexHash: indexHash ?? this.indexHash,
    siteUrl: siteUrl ?? this.siteUrl,
    iconUrl: iconUrl ?? this.iconUrl,
    hasCustomTitle: hasCustomTitle ?? this.hasCustomTitle,
    lastRefreshedAt: clearLastRefreshedAt
        ? null
        : (lastRefreshedAt ?? this.lastRefreshedAt),
  );
}

typedef IndexedFeed = ({FeedSource source, List<FeedArticle> articles});

class FeedArticle {
  const FeedArticle({
    required this.id,
    required this.sourceId,
    required this.sourceTitle,
    required this.title,
    required this.summary,
    required this.link,
    required this.publishedAt,
    this.contentHtml,
    this.indexedBody,
    this.author,
  });

  final String id;
  final String sourceId;
  final String sourceTitle;
  final String title;
  final String summary;
  final Uri? link;
  final DateTime? publishedAt;
  final String? contentHtml;
  final ({String hash, int ordinal})? indexedBody;

  FeedArticle withBody(String html) => FeedArticle(
    id: id,
    sourceId: sourceId,
    sourceTitle: sourceTitle,
    title: title,
    summary: summary,
    link: link,
    publishedAt: publishedAt,
    author: author,
    contentHtml: html,
  );
  final String? author;
}
