import 'dart:typed_data';

const nativeRssAvailable = false;

Uint8List extractRss(String html, bool fragment) =>
    throw UnsupportedError('当前平台没有原生 RSS 提取器');
