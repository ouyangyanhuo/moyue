class FeedSource {
  const FeedSource({
    required this.id,
    required this.title,
    required this.url,
    this.unreadCount = 0,
    this.rawFilePath,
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
  final Uri? siteUrl;
  final Uri? iconUrl;
  final bool hasCustomTitle;
  final DateTime? lastRefreshedAt;

  FeedSource copyWith({
    String? title,
    Uri? url,
    int? unreadCount,
    String? rawFilePath,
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
    siteUrl: siteUrl ?? this.siteUrl,
    iconUrl: iconUrl ?? this.iconUrl,
    hasCustomTitle: hasCustomTitle ?? this.hasCustomTitle,
    lastRefreshedAt: clearLastRefreshedAt
        ? null
        : (lastRefreshedAt ?? this.lastRefreshedAt),
  );
}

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
  final String? author;
}
