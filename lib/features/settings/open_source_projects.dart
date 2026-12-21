typedef OpenSourceProject = ({String name, String license, String source});

const moyueAuthor = 'Magneto';
const moyueProject = (
  license: 'AGPL-3.0',
  source: 'https://github.com/ouyangyanhuo/moyue',
);

/// Direct application dependencies and separately identified bundled projects.
/// Full package notices are available from Flutter's LicenseRegistry.
const openSourceProjects = <OpenSourceProject>[
  (
    name: 'Flutter',
    license: 'BSD-3-Clause',
    source: 'https://github.com/flutter/flutter',
  ),
  (
    name: 'flutter_localizations',
    license: 'BSD-3-Clause',
    source: 'https://github.com/flutter/flutter/tree/master/packages/flutter_localizations',
  ),
  (
    name: 'Material Icons (Flutter)',
    license: 'CC-BY-4.0',
    source: 'https://github.com/google/material-design-icons',
  ),
  (
    name: 'dynamic_color',
    license: 'Apache-2.0',
    source: 'https://github.com/material-foundation/flutter-packages/tree/main/packages/dynamic_color',
  ),
  (
    name: 'liquid_glass_widgets',
    license: 'MIT',
    source: 'https://github.com/sdegenaar/liquid_glass_widgets',
  ),
  (
    name: 'liquid_glass_renderer',
    license: 'MIT',
    source: 'https://github.com/whynotmake-it/flutter_liquid_glass/tree/main/packages/liquid_glass_renderer',
  ),
  (
    name: 'motor',
    license: 'MIT',
    source:
        'https://github.com/whynotmake-it/rivership/tree/main/packages/motor',
  ),
  (
    name: 'file_picker',
    license: 'MIT',
    source: 'https://github.com/vicajilau/flutter_file_picker',
  ),
  (
    name: 'media_kit',
    license: 'MIT',
    source: 'https://github.com/media-kit/media-kit/tree/main/media_kit',
  ),
  (
    name: 'media_kit_video',
    license: 'MIT',
    source: 'https://github.com/media-kit/media-kit/tree/main/media_kit_video',
  ),
  (
    name: 'AndroidX Media3 (ExoPlayer)',
    license: 'Apache-2.0',
    source: 'https://github.com/androidx/media',
  ),
  (
    name: 'media_kit_libs_ios_video',
    license: 'MIT',
    source: 'https://pub.dev/packages/media_kit_libs_ios_video',
  ),
  (
    name: 'media_kit_libs_macos_video',
    license: 'MIT',
    source: 'https://pub.dev/packages/media_kit_libs_macos_video',
  ),
  (
    name: 'media_kit_libs_linux',
    license: 'MIT',
    source: 'https://pub.dev/packages/media_kit_libs_linux',
  ),
  (
    name: 'media_kit_libs_windows_video',
    license: 'MIT',
    source: 'https://pub.dev/packages/media_kit_libs_windows_video',
  ),
  (
    name: 'flutter_markdown_plus',
    license: 'BSD-3-Clause',
    source: 'https://github.com/foresightmobile/flutter_markdown_plus',
  ),
  (
    name: 'markdown',
    license: 'BSD-3-Clause',
    source: 'https://github.com/dart-lang/tools/tree/main/pkgs/markdown',
  ),
  (
    name: 'flutter_math_fork',
    license: 'Apache-2.0',
    source: 'https://github.com/simpleclub/flutter_math',
  ),
  (name: 'KaTeX', license: 'MIT', source: 'https://github.com/KaTeX/KaTeX'),
  (
    name: 'flutter_highlighting',
    license: 'MIT',
    source: 'https://github.com/akvelon/dart-highlighting',
  ),
  (
    name: 'highlighting',
    license: 'MIT',
    source: 'https://github.com/akvelon/dart-highlighting',
  ),
  (
    name: 'Highlight.js',
    license: 'BSD-3-Clause',
    source: 'https://github.com/highlightjs/highlight.js',
  ),
  (
    name: 'flutter_widget_from_html_core',
    license: 'MIT',
    source: 'https://github.com/daohoangson/flutter_widget_from_html/tree/master/packages/core',
  ),
  (
    name: 'html',
    license: 'MIT',
    source: 'https://github.com/dart-lang/tools/tree/main/pkgs/html',
  ),
  (
    name: 'webview_flutter',
    license: 'BSD-3-Clause',
    source: 'https://github.com/flutter/packages/tree/main/packages/webview_flutter/webview_flutter',
  ),
  (
    name: 'webview_flutter_android',
    license: 'BSD-3-Clause',
    source: 'https://github.com/flutter/packages/tree/main/packages/webview_flutter/webview_flutter_android',
  ),
  (
    name: 'http',
    license: 'BSD-3-Clause',
    source: 'https://github.com/dart-lang/http/tree/master/pkgs/http',
  ),
  (
    name: 'rss_dart',
    license: 'MIT',
    source: 'https://github.com/ubuntu-flutter-community/rss.dart',
  ),
  (
    name: 'url_launcher',
    license: 'BSD-3-Clause',
    source: 'https://github.com/flutter/packages/tree/main/packages/url_launcher/url_launcher',
  ),
  (
    name: 'share_plus',
    license: 'BSD-3-Clause',
    source: 'https://github.com/fluttercommunity/plus_plugins/tree/main/packages/share_plus/share_plus',
  ),
  (
    name: 'shared_preferences',
    license: 'BSD-3-Clause',
    source: 'https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences',
  ),
  (
    name: 'archive',
    license: 'MIT',
    source: 'https://github.com/brendan-duncan/archive',
  ),
  (
    name: 'Lexbor',
    license: 'Apache-2.0',
    source: 'https://github.com/lexbor/lexbor',
  ),
  (
    name: 'zlib',
    license: 'Zlib',
    source: 'https://github.com/madler/zlib',
  ),
  (
    name: 'sha-2',
    license: 'Unlicense OR 0BSD',
    source: 'https://github.com/amosnier/sha-2',
  ),
  (
    name: 'ffi',
    license: 'BSD-3-Clause',
    source: 'https://github.com/dart-lang/native/tree/main/pkgs/ffi',
  ),
  (
    name: 'charset',
    license: 'Apache-2.0',
    source: 'https://github.com/shirne/charset-dart',
  ),
  (
    name: 'crypto',
    license: 'BSD-3-Clause',
    source: 'https://github.com/dart-lang/core/tree/main/pkgs/crypto',
  ),
  (
    name: 'path',
    license: 'BSD-3-Clause',
    source: 'https://github.com/dart-lang/core/tree/main/pkgs/path',
  ),
  (
    name: 'package_info_plus',
    license: 'BSD-3-Clause',
    source: 'https://github.com/fluttercommunity/plus_plugins/tree/main/packages/package_info_plus/package_info_plus',
  ),
  (
    name: 'sqflite',
    license: 'BSD-2-Clause',
    source: 'https://github.com/tekartik/sqflite/tree/master/sqflite',
  ),
  (
    name: 'sqflite_common_ffi_web',
    license: 'BSD-2-Clause',
    source: 'https://github.com/tekartik/sqflite/tree/master/packages_web/sqflite_common_ffi_web',
  ),
  (
    name: 'sqlite3 (Dart)',
    license: 'MIT',
    source: 'https://github.com/simolus3/sqlite3.dart/tree/main/sqlite3',
  ),
  (name: 'SQLite', license: 'Public domain', source: 'https://sqlite.org/src'),
  (
    name: 'intl',
    license: 'BSD-3-Clause',
    source: 'https://github.com/dart-lang/i18n/tree/main/pkgs/intl',
  ),
];
