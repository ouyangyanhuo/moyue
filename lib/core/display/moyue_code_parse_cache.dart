import 'package:highlighting/highlighting.dart' as syntax;
import 'package:highlighting/languages/all.dart' as languages;

/// Cache syntax, not styled spans: theme/font changes still apply immediately.
/// Both source length and token count contribute to the retention budget.
class MoyueCodeParseCache {
  MoyueCodeParseCache({this.maximumEntries = 64, this.maximumWeight = 524288})
    : assert(maximumEntries > 0),
      assert(maximumWeight > 0);

  final int maximumEntries;
  final int maximumWeight;
  final _entries = <(String, String), (List<syntax.Node>, int)>{};
  int _weight = 0;
  int _parseCount = 0;

  int get entryCount => _entries.length;
  int get retainedWeight => _weight;
  int get parseCount => _parseCount;

  /// Returned nodes are shared read-only templates; callers only style them.
  List<syntax.Node> resolve(String language, String source) {
    final normalized = languages.builtinLanguages.containsKey(language)
        ? language
        : 'plaintext';
    final key = (normalized, source);
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached.$1;
    }
    _parseCount++;
    // Same parser and options as the original code block renderer.
    // ignore: invalid_use_of_internal_member
    final result = syntax.highlight.highlight(normalized, source, true);
    final nodes = List<syntax.Node>.unmodifiable(result.nodes ?? const []);
    var weight = source.length * 2;
    final pending = <syntax.Node>[...nodes];
    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      weight += 64 + (node.value?.length ?? 0) * 2;
      pending.addAll(node.children);
    }
    // Oversized blocks render normally but cannot evict the entire hot cache.
    if (weight > maximumWeight) return nodes;
    while (_entries.isNotEmpty &&
        (_entries.length >= maximumEntries ||
            _weight + weight > maximumWeight)) {
      _weight -= _entries.remove(_entries.keys.first)!.$2;
    }
    _entries[key] = (nodes, weight);
    _weight += weight;
    return nodes;
  }

  void clear() {
    _entries.clear();
    _weight = 0;
  }
}

final moyueCodeParseCache = MoyueCodeParseCache();
