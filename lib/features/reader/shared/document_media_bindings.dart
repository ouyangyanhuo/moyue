import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/document_media_player.dart';

class DocumentMediaBindings {
  const DocumentMediaBindings({
    this.documentTitle,
    this.thumbnailScope,
    this.loadMedia,
    this.loadResource,
    this.onInteraction,
  });

  factory DocumentMediaBindings.forDocument(
    ReadingDocument? document, {
    VoidCallback? onInteraction,
  }) {
    final store = MoyueStorageService.instance;
    return DocumentMediaBindings(
      documentTitle: document?.title,
      thumbnailScope: document == null ? null : (document.id, document.updatedAt),
      loadMedia: document == null
          ? null
          : (link) => store.linkedMedia(document, link),
      loadResource: document == null
          ? null
          : (link) => store.readLinkedResource(document, link),
      onInteraction: onInteraction,
    );
  }

  final String? documentTitle;
  final Object? thumbnailScope;
  final DocumentMediaLoader? loadMedia;
  final Future<Uint8List?> Function(String source)? loadResource;
  final VoidCallback? onInteraction;

  Map<String, MarkdownElementBuilder> get builders => buildersForScope('doc');

  Map<String, MarkdownElementBuilder> buildersForScope(String scope) {
    final allocator = _MediaInstanceAllocator(scope);
    return {
      _blockTag: _MediaBuilder(this, block: true, allocator: allocator),
      _inlineTag: _MediaBuilder(this, block: false, allocator: allocator),
    };
  }

  Widget? fromUri(Uri uri, String? title, {String? instanceKey}) {
    final kind = DocumentMediaKind.fromUri(uri);
    if (kind == null) return null;
    return DocumentMediaPlayer(
      kind: kind,
      sources: [uri.toString()],
      thumbnailScope: thumbnailScope,
      instanceKey: instanceKey,
      title: title,
      artist: documentTitle,
      loadMedia: loadMedia,
      loadResource: loadResource,
      onInteraction: onInteraction,
    );
  }

  Widget fromElement(dom.Element element, {String? instanceKey}) {
    final attrs = element.attributes;
    return DocumentMediaPlayer(
      kind: element.localName == 'audio'
          ? DocumentMediaKind.audio
          : DocumentMediaKind.video,
      sources: [
        ?attrs['src'],
        for (final source in element.querySelectorAll('source[src]'))
          source.attributes['src']!,
      ],
      instanceKey: instanceKey,
      title: attrs['title'] ?? attrs['aria-label'],
      artist: documentTitle,
      poster: attrs['poster'],
      thumbnailScope: thumbnailScope,
      loadMedia: loadMedia,
      loadResource: loadResource,
      onInteraction: onInteraction,
    );
  }

  Future<bool> openLink(BuildContext context, Uri? uri, {String? title}) async {
    onInteraction?.call();
    final player = uri == null ? null : fromUri(uri, title);
    if (player == null) return openMoyueExternalLink(context, uri);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: player,
      ),
    );
    return true;
  }
}

const _blockTag = 'moyue-media-block';
const _inlineTag = 'moyue-media-inline';
const _markup = r'<(audio|video)\b[^>]*?(?:/>|>[\s\S]*?</\1\s*>|>)';

/// Use Markdown syntaxes rather than rewriting source, so code fences and
/// inline code stay literal and reader offsets still refer to the original.
class MediaBlockSyntax extends md.BlockSyntax {
  @override
  final pattern = RegExp(r'^ {0,3}<(audio|video)\b', caseSensitive: false);
  static final _single = RegExp(
    '^$_markup'
    r'$',
    caseSensitive: false,
  );

  @override
  md.Node? parse(md.BlockParser parser) {
    final first = parser.current.content.trim();
    final tag = pattern.firstMatch(first)!.group(1)!.toLowerCase();
    var count = 1;
    var markup = first;
    if (!first.endsWith('/>') && !first.toLowerCase().contains('</$tag')) {
      final buffer = StringBuffer(first);
      for (var i = 1; i < 64; i++) {
        final line = parser.peek(i)?.content;
        if (line == null || line.trim().isEmpty) break;
        buffer.write('\n$line');
        if (line.toLowerCase().contains('</$tag')) {
          markup = buffer.toString().trimRight();
          count = i + 1;
          break;
        }
      }
    }
    if (!_single.hasMatch(markup)) return null;
    for (var i = 0; i < count; i++) {
      parser.advance();
    }
    return md.Element.empty(_blockTag)..attributes['markup'] = markup;
  }
}

class MediaInlineSyntax extends md.InlineSyntax {
  MediaInlineSyntax()
    : super(_markup, startCharacter: 0x3c, caseSensitive: false);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(
      md.Element.empty(_inlineTag)..attributes['markup'] = match[0]!,
    );
    return true;
  }
}

class _MediaInstanceAllocator {
  _MediaInstanceAllocator(this.scope);

  final String scope;
  int _counter = 0;

  String next() => '$scope:tag:${_counter++}';
}

class _MediaBuilder extends MarkdownElementBuilder {
  _MediaBuilder(this.bindings, {required this.block, required this.allocator});
  final DocumentMediaBindings bindings;
  final bool block;
  final _MediaInstanceAllocator allocator;

  @override
  bool isBlockElement() => block;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final fragment = html.parseFragment(element.attributes['markup']!);
    final players = fragment.children
        .where((e) => e.localName == 'audio' || e.localName == 'video')
        .map((e) => bindings.fromElement(e, instanceKey: allocator.next()))
        .toList();
    if (players.isEmpty) return const SizedBox.shrink();
    if (players.length == 1) return players.single;
    return Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: players);
  }
}
