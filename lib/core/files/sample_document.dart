import 'package:flutter/widgets.dart';

/// Built-in sample Markdown document offered from the empty library state so
/// first-time users can immediately experience typography, TOC, code blocks,
/// and LaTeX math rendering.
abstract final class MoyueSampleDocument {
  static String titleFor(Locale locale) =>
      locale.languageCode == 'zh' ? '欢迎使用墨阅' : 'Welcome to Moyue';

  static String contentFor(Locale locale) => locale.languageCode == 'zh'
      ? _zhContent
      : _enContent;

  static const _zhContent = '''
# 欢迎使用墨阅

这是一份内置示例文档，用来展示墨阅在移动端纸面上的基础排版效果。你可以随时编辑、分享，或在书库中删除它。

> 正文始终停留在安静的纸张表面，只把交互留给必要的工具层。

## 常用操作

- **沉浸阅读**：轻点正文空白处，可以收起或呼出顶部标题与底部工具栏。
- **目录跳转**：点按左下角目录按钮，可按标题层级快速定位段落。
- **字号与进度**：底部可随时调整正文字号；退出后会自动记住上次读到的位置。
- **长按整理**：在书库中长按文档或文件夹，拖动即可归类到目标目录。

## 代码高亮

墨阅支持多套编辑器风格的代码块配色，并可一键复制：

```dart
double readingFraction(double offset, double extent) {
  if (extent <= 0) return 0;
  return (offset / extent).clamp(0.0, 1.0);
}
```

## 数学公式

Markdown 中的行内公式如 \$E = mc^2\$，以及独立公式块均由原生引擎直接渲染，无需加载浏览器内核：

\$\$
\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
\$\$

## 下一步

1. 点击右上角编辑按钮，试试 Markdown 实时预览与快捷格式栏。
2. 回到书库，通过底部 `+` 导入你自己的 `.md`、`.html` 或 `.moyue` 文档包。
3. 在「设置」中按习惯切换主题色、字体风格、夜间外观或墨模式。
''';

  static const _enContent = '''
# Welcome to Moyue

This built-in sample document demonstrates Moyue's native paper typography. Feel free to edit, share, or remove it from your library anytime.

> Body text stays on a calm, solid paper surface while floating glass is reserved for navigation and tools.

## Everyday Gestures

- **Immersive reading**: Tap the document body to hide or reveal the floating header and toolbar.
- **Table of contents**: Open the outline from the bottom-left button to jump straight to any heading.
- **Progress memory**: Your scroll position and text size are saved automatically per document.
- **Drag to organize**: Long-press any document or folder in the library to drag it into another folder.

## Syntax Highlighting

Code blocks support multiple editor color themes and one-tap copy:

```dart
double readingFraction(double offset, double extent) {
  if (extent <= 0) return 0;
  return (offset / extent).clamp(0.0, 1.0);
}
```

## Math Typesetting

Inline math like \$E = mc^2\$ and display equations render natively without a WebView:

\$\$
\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
\$\$

## Next Steps

1. Tap the edit button in the top-right corner to try the Markdown editor and live preview.
2. Return to your library and tap `+` to import `.md`, `.html`, or `.moyue` packages.
3. Visit **Settings** to customize accent colors, font styles, night appearance, or Ink mode.
''';
}
