import 'dart:typed_data';

const nativeMarkdownAvailable = false;

Uint32List scanMarkdown(String source, int target, bool chunksOnly) =>
    throw UnsupportedError('Markdown native index');
