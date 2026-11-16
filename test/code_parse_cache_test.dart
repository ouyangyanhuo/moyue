import 'package:flutter_test/flutter_test.dart';
import 'package:highlighting/highlighting.dart' as syntax;
import 'package:moyue_application/core/display/moyue_code_parse_cache.dart';

String plain(List<syntax.Node> nodes) =>
    nodes.map((node) => '${node.value ?? ''}${plain(node.children)}').join();

void main() {
  test('rebuilds reuse syntax while preserving all source text', () {
    final cache = MoyueCodeParseCache();
    const code = 'const answer = 42; // 中文\nprint(answer);';
    final nodes = cache.resolve('dart', code);
    for (var i = 0; i < 120; i++) {
      expect(identical(cache.resolve('dart', code), nodes), isTrue);
    }
    expect(cache.parseCount, 1);
    expect(plain(nodes), code);
    cache.resolve('javascript', code);
    cache.resolve('dart', '$code\n');
    expect(cache.parseCount, 3);
  });

  test('LRU evicts old blocks, not recently read blocks', () {
    final cache = MoyueCodeParseCache(maximumEntries: 2);
    final a = cache.resolve('plaintext', 'a');
    cache.resolve('plaintext', 'b');
    cache.resolve('plaintext', 'a');
    cache.resolve('plaintext', 'c');
    expect(identical(cache.resolve('plaintext', 'a'), a), isTrue);
    cache.resolve('plaintext', 'b');
    expect(cache.parseCount, 4);
    expect(cache.entryCount, 2);
  });

  test('weight budget and explicit clear bound retained data', () {
    final cache = MoyueCodeParseCache(maximumWeight: 256);
    final small = cache.resolve('plaintext', 'small');
    final large = 'large ' * 200;
    expect(plain(cache.resolve('plaintext', large)), large);
    expect(identical(cache.resolve('plaintext', 'small'), small), isTrue);
    for (var i = 0; i < 20; i++) {
      cache.resolve('plaintext', '$i text');
      expect(cache.retainedWeight, lessThanOrEqualTo(256));
    }
    cache.clear();
    expect(cache.entryCount, 0);
    expect(cache.retainedWeight, 0);
  });

  test('unknown languages retain plaintext fallback', () {
    final cache = MoyueCodeParseCache();
    final nodes = cache.resolve('unknown-language', '<a>中文</a>');
    expect(plain(nodes), '<a>中文</a>');
    expect(identical(cache.resolve('plaintext', '<a>中文</a>'), nodes), isTrue);
  });
}
