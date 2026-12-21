import 'package:html/dom.dart' as dom;

const nativeHtmlAvailable = false;
dom.Document parse(String html, Set<dom.Element>? blocks) =>
    throw UnsupportedError('HTML FFI');
