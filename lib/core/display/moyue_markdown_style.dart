import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlighting/highlighting.dart' as syntax;
import 'package:moyue_application/core/display/moyue_code_parse_cache.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_code_theme_registry.dart';
import 'package:moyue_application/core/display/moyue_color_contrast.dart';
import 'package:moyue_application/core/display/moyue_markdown_theme_registry.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';

MoyueMarkdownThemeDefinition moyueMarkdownThemeOf(BuildContext context) {
  final id =
      DisplayPreferencesScope.maybeOf(context)?.markdownThemeId ??
      MoyueMarkdownThemeRegistry.defaultThemeId;
  return MoyueMarkdownThemeRegistry.resolve(id);
}

MoyueMarkdownPalette moyueMarkdownPaletteOf(BuildContext context) =>
    (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false)
    ? _inkMarkdownPalette(Theme.of(context))
    : moyueMarkdownThemeOf(context).palette(Theme.of(context).colorScheme);

MoyueCodeThemeDefinition moyueCodeThemeOf(BuildContext context) {
  final id =
      DisplayPreferencesScope.maybeOf(context)?.codeThemeId ??
      MoyueCodeThemeRegistry.defaultThemeId;
  return MoyueCodeThemeRegistry.resolve(id);
}

Map<String, TextStyle> moyueCodePaletteOf(BuildContext context) =>
    (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false)
    ? _inkCodePalette(Theme.of(context))
    : moyueCodeThemeOf(context).palette(Theme.of(context).brightness);

MoyueMarkdownPalette _inkMarkdownPalette(ThemeData theme) {
  final colors = theme.colorScheme;
  return MoyueMarkdownPalette(
    surface: colors.surface,
    foreground: colors.onSurface,
    mutedForeground: colors.onSurfaceVariant,
    heading: colors.onSurface,
    link: colors.primary,
    accent: colors.primary,
    blockquoteSurface: colors.surfaceContainerHigh,
    inlineCodeSurface: colors.surfaceContainerHighest,
    tableHeaderSurface: colors.surfaceContainerHigh,
    outline: colors.outlineVariant,
    inlineCodeForeground: colors.onSurface,
  ).normalized();
}

Map<String, TextStyle> _inkCodePalette(ThemeData theme) {
  final colors = theme.colorScheme;
  final foreground = colors.onSurface;
  final muted = colors.onSurfaceVariant;
  final accent = colors.primary;
  return <String, TextStyle>{
    'root': TextStyle(
      color: foreground,
      backgroundColor: colors.surfaceContainerHigh,
    ),
    'comment': TextStyle(color: muted, fontStyle: FontStyle.italic),
    'quote': TextStyle(color: muted),
    'keyword': TextStyle(color: foreground, fontWeight: FontWeight.w800),
    'selector-tag': TextStyle(color: foreground, fontWeight: FontWeight.w800),
    'literal': TextStyle(color: accent, fontWeight: FontWeight.w700),
    'number': TextStyle(color: accent),
    'string': TextStyle(color: colors.onSurfaceVariant),
    'doctag': TextStyle(color: colors.onSurfaceVariant),
    'title': TextStyle(color: foreground, fontWeight: FontWeight.w700),
    'section': TextStyle(color: foreground, fontWeight: FontWeight.w700),
    'type': TextStyle(color: accent, fontWeight: FontWeight.w600),
    'name': TextStyle(color: foreground),
    'attribute': TextStyle(color: accent),
    'variable': TextStyle(color: colors.onSurfaceVariant),
    'params': TextStyle(color: foreground),
    'meta': TextStyle(color: muted),
    'built_in': TextStyle(color: accent, fontWeight: FontWeight.w600),
    'symbol': TextStyle(color: accent),
    'bullet': TextStyle(color: foreground, fontWeight: FontWeight.w700),
  };
}

@immutable
class MoyueCodeBlockPalette {
  const MoyueCodeBlockPalette({
    required this.background,
    required this.headerBackground,
    required this.foreground,
    required this.mutedForeground,
    required this.outline,
    required this.accent,
    required this.syntaxStyles,
  });

  final Color background;
  final Color headerBackground;
  final Color foreground;
  final Color mutedForeground;
  final Color outline;
  final Color accent;
  final Map<String, TextStyle> syntaxStyles;
}

/// Converts arbitrary highlight.js palettes into a stable, readable code-card
/// palette. Every token is checked against its effective background, so a
/// side-loaded theme cannot render invisible comments, strings, or keys.
MoyueCodeBlockPalette normalizeMoyueCodeBlockPalette({
  required Map<String, TextStyle> source,
  required MoyueMarkdownPalette reader,
}) {
  final root = source['root'];
  final readerIsDark =
      ThemeData.estimateBrightnessForColor(reader.surface) == Brightness.dark;
  final rawBackground = moyueOpaqueOver(
    root?.backgroundColor ??
        (readerIsDark ? const Color(0xFF15171B) : const Color(0xFFF4F5F7)),
    reader.surface,
  );
  final codeIsDark =
      ThemeData.estimateBrightnessForColor(rawBackground) == Brightness.dark;
  final background = Color.lerp(
    reader.surface,
    rawBackground,
    readerIsDark == codeIsDark ? 0.92 : 0.985,
  )!;
  final fallbackForeground = readerIsDark
      ? const Color(0xFFF4F5F7)
      : const Color(0xFF20242A);
  final foreground = moyueEnsureContrast(
    root?.color ?? fallbackForeground,
    background,
    minimumRatio: 7,
  );
  final normalizedStyles = <String, TextStyle>{};
  for (final entry in source.entries) {
    final style = entry.value;
    final tokenBackground = style.backgroundColor == null
        ? background
        : moyueOpaqueOver(style.backgroundColor!, background);
    normalizedStyles[entry.key] = style.copyWith(
      color: moyueEnsureContrast(
        style.color ?? foreground,
        tokenBackground,
        minimumRatio: 4.5,
      ),
      backgroundColor: style.backgroundColor == null ? null : tokenBackground,
    );
  }
  normalizedStyles['root'] = (root ?? const TextStyle()).copyWith(
    color: foreground,
    backgroundColor: background,
  );
  final headerBackground = Color.alphaBlend(
    foreground.withValues(alpha: readerIsDark ? 0.055 : 0.04),
    background,
  );
  return MoyueCodeBlockPalette(
    background: background,
    headerBackground: headerBackground,
    foreground: foreground,
    mutedForeground: moyueEnsureContrast(
      Color.lerp(foreground, headerBackground, 0.46)!,
      headerBackground,
      minimumRatio: 4.5,
    ),
    outline: Color.alphaBlend(
      foreground.withValues(alpha: readerIsDark ? 0.15 : 0.11),
      background,
    ),
    accent: moyueEnsureContrast(
      reader.accent,
      headerBackground,
      minimumRatio: 3,
    ),
    syntaxStyles: Map.unmodifiable(normalizedStyles),
  );
}

/// Shared native Markdown presentation used by reading, editor preview, and
/// full-document image export. Themes change color only; typographic rhythm is
/// deliberately stable between every palette.
MarkdownStyleSheet buildMoyueMarkdownStyleSheet(BuildContext context) {
  final theme = Theme.of(context);
  final palette = moyueMarkdownPaletteOf(context);
  final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
  final body = theme.textTheme.bodyLarge!.copyWith(
    height: inkMode ? 1.9 : 1.76,
    color: palette.foreground,
    letterSpacing: inkMode ? 0.15 : 0.05,
  );
  final secondaryBody = theme.textTheme.bodyMedium!.copyWith(
    height: inkMode ? 1.82 : 1.68,
    color: palette.foreground,
  );
  final readerIsDark =
      ThemeData.estimateBrightnessForColor(palette.surface) == Brightness.dark;

  return MarkdownStyleSheet(
    p: body,
    pPadding: const EdgeInsets.only(bottom: 1),
    blockSpacing: inkMode ? 18 : 16,
    h1: theme.textTheme.headlineLarge?.copyWith(
      color: palette.heading,
      height: inkMode ? 1.28 : 1.2,
      fontWeight: inkMode ? FontWeight.w700 : FontWeight.w800,
      letterSpacing: inkMode ? 0 : -0.65,
    ),
    h1Padding: const EdgeInsets.only(top: 22, bottom: 9),
    h2: theme.textTheme.headlineMedium?.copyWith(
      color: palette.heading,
      height: inkMode ? 1.32 : 1.27,
      fontWeight: FontWeight.w700,
      letterSpacing: inkMode ? 0 : -0.38,
    ),
    h2Padding: const EdgeInsets.only(top: 18, bottom: 8),
    h3: theme.textTheme.titleLarge?.copyWith(
      color: palette.heading,
      height: 1.34,
      fontWeight: FontWeight.w700,
    ),
    h3Padding: const EdgeInsets.only(top: 14, bottom: 6),
    h4: theme.textTheme.titleMedium?.copyWith(
      color: palette.heading,
      height: 1.4,
      fontWeight: FontWeight.w700,
    ),
    h4Padding: const EdgeInsets.only(top: 11, bottom: 5),
    h5: body.copyWith(fontWeight: FontWeight.w700, color: palette.heading),
    h6: body.copyWith(
      fontWeight: FontWeight.w600,
      color: palette.mutedForeground,
    ),
    strong: body.copyWith(fontWeight: FontWeight.w700, color: palette.heading),
    em: body.copyWith(fontStyle: FontStyle.italic),
    del: body.copyWith(
      decoration: TextDecoration.lineThrough,
      decorationColor: palette.mutedForeground,
    ),
    a: body.copyWith(
      color: inkMode ? palette.heading : palette.link,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: inkMode
          ? palette.heading
          : palette.link.withValues(alpha: 0.52),
      decorationThickness: inkMode ? 1.0 : 1.15,
    ),
    blockquote: body.copyWith(
      color: palette.mutedForeground,
      height: inkMode ? 1.8 : 1.72,
      fontStyle: inkMode ? FontStyle.italic : null,
    ),
    blockquotePadding: inkMode
        ? const EdgeInsets.fromLTRB(18, 10, 14, 10)
        : const EdgeInsets.fromLTRB(16, 12, 16, 12),
    blockquoteDecoration: inkMode
        ? BoxDecoration(
            color: Colors.transparent,
            border: Border.symmetric(
              horizontal: BorderSide(
                color: palette.outline.withValues(alpha: 0.8),
                width: 0.8,
              ),
            ),
          )
        : BoxDecoration(
            color: palette.blockquoteSurface,
            border: Border.all(
              color: palette.outline.withValues(alpha: 0.45),
              width: 0.7,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
    // Inline code stays in the paragraph's TextSpan flow. Do not inherit
    // bodyMedium tracking/word spacing or introduce a separate line height.
    code: TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const [
        'Noto Sans Mono',
        'JetBrains Mono',
        'Courier New',
      ],
      fontSize: (body.fontSize ?? 17) * 0.9,
      letterSpacing: 0,
      wordSpacing: 0,
      fontWeight: FontWeight.w500,
      color: palette.inlineCodeForeground,
      backgroundColor: palette.inlineCodeSurface,
    ),
    // The custom builder owns the complete card, header, clipping and padding.
    codeblockPadding: EdgeInsets.zero,
    codeblockDecoration: BoxDecoration(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(inkMode ? 4 : 16),
      boxShadow: inkMode
          ? const []
          : [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: readerIsDark ? 0.2 : 0.065,
                ),
                blurRadius: 17,
                offset: const Offset(0, 6),
              ),
            ],
    ),
    listIndent: 27,
    listBullet: body.copyWith(
      color: palette.accent,
      fontWeight: FontWeight.w800,
    ),
    listBulletPadding: const EdgeInsets.only(right: 7),
    checkbox: body.copyWith(color: palette.accent),
    tableHead: secondaryBody.copyWith(
      color: palette.heading,
      fontWeight: FontWeight.w700,
    ),
    tableBody: secondaryBody,
    tableHeadAlign: TextAlign.start,
    tablePadding: const EdgeInsets.symmetric(vertical: 9),
    tableBorder: TableBorder.all(color: palette.outline, width: 0.8),
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    tableCellsDecoration: BoxDecoration(color: palette.surface),
    tableHeadCellsDecoration: BoxDecoration(color: palette.tableHeaderSurface),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: palette.outline.withValues(alpha: 0.82)),
      ),
    ),
  );
}

MoyueCodeBlockBuilder buildMoyueCodeBlockBuilder(BuildContext context) =>
    MoyueCodeBlockBuilder(
      palette: normalizeMoyueCodeBlockPalette(
        source: moyueCodePaletteOf(context),
        reader: moyueMarkdownPaletteOf(context),
      ),
      selectionColor: Theme.of(context).colorScheme.primary
          .withValues(alpha: 0.28),
    );

/// Builds the standalone syntax-highlighted [MoyueCodeBlock] card with the
/// exact same theme palette, header, line numbers, copy button, and elevation
/// used by the Markdown reader. Shared by RSS and native readers.
Widget buildMoyueCodeBlockWidget(
  BuildContext context, {
  required String source,
  String? language,
}) {
  final reader = moyueMarkdownPaletteOf(context);
  final palette = normalizeMoyueCodeBlockPalette(
    source: moyueCodePaletteOf(context),
    reader: reader,
  );
  final selectionColor = Theme.of(context).colorScheme.primary
      .withValues(alpha: 0.28);
  final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
  final readerIsDark =
      ThemeData.estimateBrightnessForColor(reader.surface) == Brightness.dark;
  final normalizedLanguage = MoyueCodeBlockBuilder.normalizeLanguage(language);
  final cleanedSource = source.replaceFirst(RegExp(r'\n$'), '');
  final block = MoyueCodeBlock(
    source: cleanedSource,
    language: normalizedLanguage,
    palette: palette,
    selectionColor: selectionColor,
  );
  if (inkMode) return block;
  return DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: readerIsDark ? 0.2 : 0.065),
          blurRadius: 17,
          offset: const Offset(0, 6),
        ),
      ],
    ),
    child: block,
  );
}

class MoyueCodeBlockBuilder extends MarkdownElementBuilder {
  MoyueCodeBlockBuilder({required this.palette, required this.selectionColor});

  final MoyueCodeBlockPalette palette;
  final Color selectionColor;
  String _source = '';
  String _language = 'plaintext';

  @override
  bool isBlockElement() => true;

  @override
  void visitElementBefore(md.Element element) {
    final code = element.children
        ?.whereType<md.Element>()
        .where((child) => child.tag == 'code')
        .firstOrNull;
    final className = code?.attributes['class'] ?? '';
    final match = RegExp(r'(?:language|lang)-([^\s]+)').firstMatch(className);
    _language = normalizeLanguage(match?.group(1));
    _source = element.textContent.replaceFirst(RegExp(r'\n$'), '');
  }

  @override
  Widget? visitText(md.Text text, TextStyle? preferredStyle) => null;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final source = _source;
    final language = _language;
    _source = '';
    _language = 'plaintext';
    return MoyueCodeBlock(
      source: source,
      language: language,
      palette: palette,
      selectionColor: selectionColor,
    );
  }

  static List<TextSpan> convertSyntaxNodes(
    List<syntax.Node> nodes,
    MoyueCodeBlockPalette palette,
  ) => [for (final node in nodes) _convertSyntaxNode(node, palette)];

  static TextSpan _convertSyntaxNode(
    syntax.Node node,
    MoyueCodeBlockPalette palette,
  ) => TextSpan(
    text: node.value,
    style: node.className == null ? null : palette.syntaxStyles[node.className],
    children: node.children.isEmpty
        ? null
        : convertSyntaxNodes(node.children, palette),
  );

  static String normalizeLanguage(String? language) =>
      switch (language?.toLowerCase()) {
        null || '' => 'plaintext',
        'js' => 'javascript',
        'ts' => 'typescript',
        'sh' || 'shell' || 'zsh' => 'bash',
        'yml' => 'yaml',
        'html' => 'xml',
        'kt' => 'kotlin',
        'py' || 'python3' => 'python',
        'rb' => 'ruby',
        'rs' => 'rust',
        'golang' => 'go',
        'c++' || 'cc' || 'cxx' => 'cpp',
        'cs' || 'csharp' => 'csharp',
        'md' => 'markdown',
        final value => value,
      };
}

class MoyueCodeBlock extends StatefulWidget {
  const MoyueCodeBlock({
    required this.source,
    required this.language,
    required this.palette,
    required this.selectionColor,
    this.spans,
    super.key,
  });

  final String source;
  final String language;
  final MoyueCodeBlockPalette palette;
  final Color selectionColor;
  final List<TextSpan>? spans;

  @override
  State<MoyueCodeBlock> createState() => _MoyueCodeBlockState();
}

class _MoyueCodeBlockState extends State<MoyueCodeBlock> {
  final ScrollController _horizontalController = ScrollController();
  Timer? _copiedTimer;
  bool _copied = false;
  late List<TextSpan> _spans = _resolveSpans();

  int get _lineCount => math.max(1, '\n'.allMatches(widget.source).length + 1);

  List<TextSpan> _resolveSpans() {
    final provided = widget.spans;
    if (provided != null) return provided;
    final nodes = moyueCodeParseCache.resolve(widget.language, widget.source);
    return MoyueCodeBlockBuilder.convertSyntaxNodes(nodes, widget.palette);
  }

  @override
  void didUpdateWidget(covariant MoyueCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.language != widget.language ||
        oldWidget.palette != widget.palette ||
        oldWidget.spans != widget.spans) {
      _spans = _resolveSpans();
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _horizontalController.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.source));
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    final isDark =
        ThemeData.estimateBrightnessForColor(palette.background) ==
        Brightness.dark;
    return Container(
      key: const ValueKey('moyue-code-block'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: inkMode ? palette.background : null,
        gradient: inkMode
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  palette.background,
                  Color.alphaBlend(
                    palette.accent.withValues(alpha: isDark ? 0.025 : 0.018),
                    palette.background,
                  ),
                ],
              ),
        borderRadius: BorderRadius.circular(inkMode ? 4 : 16),
        border: Border.all(
          color: inkMode ? palette.foreground : palette.outline,
          width: inkMode ? 1.0 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, inkMode: inkMode),
          Container(
            height: inkMode ? 1.0 : 0.8,
            color: inkMode ? palette.foreground : palette.outline,
          ),
          _buildCode(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, {required bool inkMode}) {
    final palette = widget.palette;
    return SelectionContainer.disabled(
      child: ColoredBox(
        color: palette.headerBackground,
        child: SizedBox(
          height: inkMode ? 38 : 44,
          child: Padding(
            padding: const EdgeInsets.only(left: 14, right: 4),
            child: Row(
              children: [
                if (!inkMode) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _displayLanguage(context, widget.language),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: palette.foreground,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.22,
                              ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        context.l10n.codeLineCount(_lineCount),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.mutedForeground,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: Tooltip(
                    message: _copied
                        ? context.l10n.codeCopied
                        : context.l10n.copyCode,
                    child: Semantics(
                      button: true,
                      label: _copied
                          ? context.l10n.codeCopied
                          : context.l10n.copyCode,
                      child: InkResponse(
                        onTap: _copy,
                        radius: 23,
                        containedInkWell: true,
                        highlightShape: BoxShape.circle,
                        child: SizedBox.square(
                          dimension: 44,
                          child: Center(
                            child: AnimatedSwitcher(
                              duration: moyueMotionDuration(
                                context,
                                const Duration(milliseconds: 150),
                              ),
                              child: Icon(
                                _copied
                                    ? Icons.check_rounded
                                    : Icons.content_copy_rounded,
                                key: ValueKey(_copied),
                                size: 17,
                                color: _copied
                                    ? palette.accent
                                    : palette.mutedForeground,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCode(BuildContext context) {
    final palette = widget.palette;
    final showLineNumbers = _lineCount > 1;
    final lineNumberText = [
      for (var line = 1; line <= _lineCount; line++) '$line',
    ].join('\n');
    final textStyle = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const [
        'Noto Sans Mono',
        'JetBrains Mono',
        'Courier New',
      ],
      fontSize: 13.2,
      height: 1.62,
      letterSpacing: 0.05,
      color: palette.foreground,
    );
    return LayoutBuilder(
      builder: (context, constraints) => Scrollbar(
        controller: _horizontalController,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        child: SingleChildScrollView(
          controller: _horizontalController,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 14, 16, 15),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: math.max(0, constraints.maxWidth - 30),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showLineNumbers) ...[
                  SelectionContainer.disabled(
                    child: ExcludeSemantics(
                      child: Text(
                        lineNumberText,
                        textAlign: TextAlign.right,
                        style: textStyle.copyWith(
                          color: palette.mutedForeground,
                          backgroundColor: Colors.transparent,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 0.8,
                    height: _lineCount * 13.2 * 1.62,
                    color: palette.outline,
                  ),
                  const SizedBox(width: 13),
                ],
                RichText(
                  selectionRegistrar: SelectionContainer.maybeOf(context),
                  selectionColor: widget.selectionColor,
                  softWrap: false,
                  text: TextSpan(
                    style: textStyle,
                    children: _spans.isEmpty
                        ? [TextSpan(text: widget.source)]
                        : _spans,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _displayLanguage(BuildContext context, String language) =>
      switch (language) {
        'plaintext' => context.l10n.plainTextCode,
        'javascript' => 'JavaScript',
        'typescript' => 'TypeScript',
        'xml' => 'HTML / XML',
        'css' => 'CSS',
        'json' => 'JSON',
        'bash' => 'Shell',
        'dart' => 'Dart',
        'kotlin' => 'Kotlin',
        'swift' => 'Swift',
        'python' => 'Python',
        'ruby' => 'Ruby',
        'csharp' => 'C#',
        'cpp' => 'C++',
        final value => value.toUpperCase(),
      };
}
