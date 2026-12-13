part of 'editor_page.dart';

typedef _Action = (MdStyle?, IconData, String);

List<_Action> _toolbarItems(BuildContext context, Set<MdStyle> active) {
  final l = context.l10n;
  final list = active.any(
    const {MdStyle.list, MdStyle.task, MdStyle.ordered}.contains,
  );
  return [
    (MdStyle.heading, Icons.title_rounded, l.heading),
    (MdStyle.bold, Icons.format_bold_rounded, l.bold),
    (MdStyle.italic, Icons.format_italic_rounded, l.italic),
    if (list) ...[
      (MdStyle.outdent, Icons.format_indent_decrease, l.editorOutdent),
      (MdStyle.indent, Icons.format_indent_increase, l.editorIndent),
    ],
    (MdStyle.quote, Icons.format_quote_rounded, l.quote),
    (MdStyle.list, Icons.format_list_bulleted_rounded, l.list),
    (MdStyle.link, Icons.link_rounded, l.link),
    (MdStyle.code, Icons.code_rounded, l.code),
    (MdStyle.image, Icons.image_outlined, l.image),
    (null, Icons.add_circle_outline, l.editorInsert),
    (MdStyle.task, Icons.check_box_outlined, l.editorTask),
    (MdStyle.ordered, Icons.format_list_numbered, l.editorOrdered),
    (MdStyle.strike, Icons.strikethrough_s, l.editorStrike),
  ];
}

extension _EditorTools on _MarkdownEditorPageState {
  List<_Action> get _inserts {
    final l = context.l10n;
    return [
      for (final level in [1, 2, 3])
        (MdStyle.heading, Icons.title_rounded, 'H$level  ${l.heading}'),
      (MdStyle.task, Icons.check_box_outlined, l.editorTask),
      (MdStyle.table, Icons.table_chart_outlined, l.editorTable),
      (MdStyle.fence, Icons.data_object, l.editorFence),
      (MdStyle.math, Icons.functions, l.editorMath),
      (MdStyle.image, Icons.image_outlined, l.image),
      (MdStyle.link, Icons.link_rounded, l.link),
      (MdStyle.rule, Icons.horizontal_rule, l.editorRule),
      (MdStyle.quote, Icons.format_quote_rounded, l.quote),
      (MdStyle.list, Icons.format_list_bulleted_rounded, l.list),
      (MdStyle.ordered, Icons.format_list_numbered, l.editorOrdered),
    ];
  }

  Future<int?> _choose(String title, List<(IconData, String)> options) =>
      showModalBottomSheet<int>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * .68,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
                  child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                ),
                for (int i = 0; i < options.length; i++)
                  ListTile(
                    leading: Icon(options[i].$1),
                    title: Text(
                      options[i].$2,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(ctx, i),
                  ),
              ],
            ),
          ),
        ),
      );

  Future<void> _chooseTitle() async {
    final options = suggestTitles(_body.value.text);
    if (options.isEmpty) options.add(_effectiveTitle);
    final selected = await _choose(context.l10n.suggestTitle, [
      for (final t in options) (Icons.short_text, t),
    ]);
    if (!mounted || selected == null) return;
    final title = options[selected];
    _title.value.value = editRange('', 0, 0, title);
  }

  Future<void> _insertMenu() async {
    final items = _inserts;
    final selected = await _choose(context.l10n.editorInsert, [
      for (final item in items) (item.$2, item.$3),
    ]);
    if (!mounted || selected == null) return;
    _runInsert(items[selected]);
  }

  void _runInsert(_Action action) {
    if (action.$1 == MdStyle.heading) {
      _bodyFocus.requestFocus();
      _editor.toggle(MdStyle.heading, headingLevel: int.parse(action.$3[1]));
    } else {
      _applyFormat(action.$1!);
    }
  }

  Widget _slashMenu() => ListenableBuilder(
    listenable: Listenable.merge([_slash, _bodyFocus, _rawKeyboardInset]),
    builder: (ctx, child) {
      final v = _slash.value;
      if (!_bodyFocus.hasFocus || v.isEmpty) return const SizedBox.shrink();
      final q = v.substring(1).toLowerCase();
      final actions = _inserts
          .where(
            (e) =>
                e.$3.toLowerCase().contains(q) ||
                e.$1!.name.startsWith(q) ||
                e.$1 == MdStyle.fence && 'code'.startsWith(q),
          )
          .toList();
      if (actions.isEmpty) return const SizedBox.shrink();

      void selectSlashItem(_Action item) {
        _slash.value = '';
        final b = _normalizedBodySelection().end;
        if (b < v.length ||
            _body.value.text.substring(b - v.length, b) != v) {
          return;
        }
        _body.value.value = editRange(_body.value.text, b - v.length, b, '');
        _runInsert(item);
      }

      final inkMode = MoyueMotion.isInkModeOf(ctx);
      final theme = Theme.of(ctx);
      final colors = theme.colorScheme;
      final safeBottom = MediaQuery.viewPaddingOf(ctx).bottom;
      final dockBottom = math.max(safeBottom + 12, _rawKeyboardInset.value + 10);
      final bottom = dockBottom + 56;

      if (inkMode) {
        return Positioned(
          left: 12,
          right: 12,
          bottom: bottom,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Material(
                key: const ValueKey('ink-editor-slash-menu'),
                color: colors.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                  side: BorderSide(color: colors.onSurface, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: 46,
                  child: Row(
                    children: [
                      Expanded(
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          children: [
                            for (final item in actions)
                              TextButton.icon(
                                icon: Icon(item.$2, size: 17),
                                label: Text(item.$3),
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.onSurface,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: () => selectSlashItem(item),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        width: 0.8,
                        height: 22,
                        color: colors.onSurface.withValues(alpha: 0.25),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        color: colors.onSurface,
                        onPressed: () => _slash.value = '',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }

      final isDark = theme.brightness == Brightness.dark;
      final glassSettings = moyueGlassSettings(
        ctx,
      ).copyWith(shadowElevation: 0, shadow: const []);
      const slashBarShape = LiquidRoundedSuperellipse(borderRadius: 23);

      return Positioned(
        left: 12,
        right: 12,
        bottom: bottom,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: GlassContainer(
              key: const ValueKey('editor-glass-slash-menu'),
              height: 46,
              useOwnLayer: true,
              quality: GlassQuality.premium,
              platformViewBackdrop: false,
              settings: glassSettings,
              shape: slashBarShape,
              padding: EdgeInsets.zero,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(23),
                child: GlassGlow(
                  clipper: const ShapeBorderClipper(shape: slashBarShape),
                  glowColor: isDark
                      ? const Color(0x2AFFFFFF)
                      : const Color(0x36FFFFFF),
                  glowRadius: 1.4,
                  glowBlurRadius: 14.0,
                  glowOpacity: 0.85,
                  glowOnTapOnly: true,
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          key: const ValueKey('editor-slash-menu-scroll'),
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final item in actions)
                                _SlashGlassAction(
                                  icon: item.$2,
                                  label: item.$3,
                                  color: colors.onSurface,
                                  onTap: () => selectSlashItem(item),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        width: 0.7,
                        height: 22,
                        color: colors.onSurface.withValues(alpha: 0.14),
                      ),
                      _FormatBarGlassAction(
                        icon: const Icon(Icons.close_rounded, size: 19),
                        label: ctx.l10n.cancel,
                        color: colors.onSurface,
                        onTap: () => _slash.value = '',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Future<List<String>?> _fields(
    String title,
    List<(String, String)> fields, {
    bool code = false,
    bool table = false,
    bool multiline = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    return showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      backgroundColor: inkMode ? colors.surface : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(inkMode ? 6 : 22),
        ),
        side: inkMode
            ? BorderSide(color: colors.onSurface, width: 1.2)
            : BorderSide.none,
      ),
      builder: (_) => _EditorFieldsSheet(
        title: title,
        fields: fields,
        code: code,
        table: table,
        multiline: multiline,
      ),
    );
  }

  void _replace(TextSelection range, String text, {bool block = false}) {
    final raw = _body.value.text;
    final s = _clampSelection(range, raw.length);
    final before = block && s.start > 0 && raw[s.start - 1] != '\n' ? '\n' : '';
    final after = block && (s.end == raw.length || raw[s.end] != '\n')
        ? '\n'
        : '';
    _body.value.value = editRange(raw, s.start, s.end, '$before$text$after');
    _bodyFocus.requestFocus();
  }

  Future<void> _insert(MdStyle kind, {TextSelection? range}) async {
    final l = context.l10n;
    final sel = range ?? _normalizedBodySelection();
    final raw = _body.value.text;
    final selected = sel.textInside(raw);
    final edit = range != null;
    var block = kind != MdStyle.link;
    String? snippet;
    switch (kind) {
      case MdStyle.image:
        await _insertImage();
        return;
      case MdStyle.rule:
        snippet = '---';
      case MdStyle.link:
        final parts = edit
            ? RegExp(r'^\[(.*)\]\((.*)\)$').firstMatch(selected)
            : null;
        final fields = await _fields(l.link, [
          (l.editorLinkText, parts?[1] ?? selected),
          ('URL', parts?[2] ?? ''),
        ]);
        if (fields == null || fields.last.trim().isEmpty) return;
        final url = fields.last.trim().replaceAll(' ', '%20');
        snippet = '[${fields.first.isEmpty ? url : fields.first}]($url)';
      case MdStyle.fence:
        final lines = selected.split('\n');
        final language = edit ? lines.first.trim().substring(3).trim() : '';
        final value = edit
            ? lines.skip(1).take(lines.length - 2).join('\n')
            : selected;
        final fields = await _fields(
          l.editorFence,
          [(l.editorLanguage, language), (l.code, value)],
          code: true,
          multiline: true,
        );
        if (fields == null) return;
        final fence = fields.last.contains('```') ? '~~~' : '```';
        snippet = '$fence${fields.first.trim()}\n${fields.last}\n$fence';
      case MdStyle.math:
        final display = edit
            ? selected.startsWith(r'$$')
            : sel.start == 0 || raw[sel.start - 1] == '\n';
        final mark = display ? r'$$' : r'$';
        final fields = await _fields(l.editorMath, [
          (
            'LaTeX',
            edit
                ? selected
                      .substring(mark.length, selected.length - mark.length)
                      .trim()
                : selected,
          ),
        ], multiline: true);
        if (fields == null || fields.last.isEmpty) return;
        block = display;
        snippet = display
            ? '$mark\n${fields.last}\n$mark'
            : '$mark${fields.last}$mark';
      case MdStyle.table:
        final c = l.editorTableHeader;
        final value = edit
            ? selected
            : structuredPaste(selected) ??
                  '| $c 1 | $c 2 |\n| --- | --- |\n|   |   |';
        final fields = await _fields(
          l.editorTable,
          [('Markdown', value)],
          multiline: true,
          table: true,
        );
        if (fields == null) return;
        snippet = fields.last;
      default:
        return;
    }
    if (mounted && _body.value.text == raw) {
      _replace(sel, snippet, block: block && !edit);
    }
  }

  Widget _embed(BuildContext ctx, MdRun run, String raw) {
    final width = math.max(12.0, MediaQuery.sizeOf(ctx).width - 42);
    final style = Theme.of(ctx).textTheme.bodyLarge;
    switch (run.kind) {
      case MdStyle.task:
        final checked = raw.toLowerCase().contains('[x]');
        return Padding(
          padding: EdgeInsets.only(
            left: raw.length - raw.trimLeft().length > 0 ? 14 : 0,
            right: 5,
          ),
          child: Icon(
            checked ? Icons.check_box_outlined : Icons.check_box_outline_blank,
            size: 20,
            semanticLabel: ctx.l10n.editorTask,
          ),
        );
      case MdStyle.rule:
        return SizedBox(width: width, child: const Divider());
      case MdStyle.image:
        final doc = _currentDocument;
        final url = raw.substring(raw.indexOf('](') + 2, raw.length - 1);
        final alt = raw.substring(2, raw.indexOf(']('));
        if (doc == null) return Text(ctx.l10n.imageResourceMissing);
        return SizedBox(
          width: width,
          child: StableReaderImage(
            cacheKey: 'editor:${doc.id}:$url',
            sessionCache: _previewImageCache,
            loader: () => _storage.readLinkedResource(doc, url),
            semanticLabel: alt,
          ),
        );
      case MdStyle.math:
        final display = raw.startsWith(r'$$');
        final n = display ? 2 : 1;
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: MoyueLatexBuilder(display: display)
              .visitElementAfterWithContext(
                ctx,
                md.Element.text('math', raw.substring(n, raw.length - n)),
                style,
                style,
              ),
        );
      case MdStyle.fence:
        final lines = raw.split('\n');
        return SizedBox(
          width: width,
          child: buildMoyueCodeBlockWidget(
            ctx,
            source: lines.skip(1).take(lines.length - 2).join('\n'),
            language: lines.first.trim().substring(3).trim(),
          ),
        );
      case MdStyle.table:
        return SizedBox(
          width: width,
          child: MarkdownBody(
            data: raw,
            fitContent: false,
            inlineSyntaxes: buildMoyueMarkdownInlineSyntaxes(),
            builders: buildMoyueMarkdownMathBuilders(),
            styleSheet: buildMoyueMarkdownStyleSheet(ctx),
          ),
        );
      default:
        return Text(raw);
    }
  }

  void _tapBody(Offset point) {
    _slash.value = '';
    if (!_editor.live || !_editor.value.composing.isCollapsed) return;
    final render = _bodyFocus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    if (render == null || !render.attached) return;
    final p = _editor.projection;
    final offset = render.getPositionForPoint(point).offset;
    for (final prev in [false, true]) {
      final run = p.at(offset, previous: prev);
      if (run == null || (!run.atom && run.kind != MdStyle.link)) continue;
      final i = p.visible(run.innerStart);
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + run.text.length),
      );
      if (!boxes.any(
        (box) => box.toRect().contains(render.globalToLocal(point)),
      )) {
        continue;
      }
      final sel = TextSelection(
        baseOffset: _editor.start + run.start,
        extentOffset: _editor.start + run.end,
      );
      final raw = sel.textInside(_body.value.text);
      final kind = run.kind!;
      if (kind == MdStyle.task) {
        _replace(
          sel,
          raw.contains('[ ]')
              ? raw.replaceFirst('[ ]', '[x]')
              : raw.replaceFirst(RegExp(r'\[[xX]\]'), '[ ]'),
        );
      } else if (kind == MdStyle.image) {
        unawaited(_imageMenu(sel, raw));
      } else if (kind != MdStyle.rule) {
        unawaited(_insert(kind, range: sel));
      }
      return;
    }
  }

  Future<void> _imageMenu(TextSelection sel, String raw) async {
    final l = context.l10n;
    final alt = raw.substring(2, raw.indexOf(']('));
    final link = raw.substring(raw.indexOf('](') + 2, raw.length - 1);
    final action = await _choose(l.image, [
      (Icons.zoom_in, l.editorView),
      (Icons.edit_outlined, l.editorCaption),
      (Icons.swap_horiz, l.editorReplaceImage),
      (Icons.copy, l.editorCopySource),
      (Icons.delete_outline, l.delete),
    ]);
    if (!mounted || action == null) return;
    switch (action) {
      case 0:
        final doc = _currentDocument;
        if (doc == null) return;
        try {
          final data = await _storage.readLinkedResource(doc, link);
          if (!mounted) return;
          if (data == null) {
            _message(l.imageResourceMissing);
            return;
          }
          await ImageLightbox.show(context, data);
        } on Object {
          if (mounted) _message(l.imageResourceMissing);
        }
      case 1:
        final fields = await _fields(l.editorCaption, [(l.editorCaption, alt)]);
        if (mounted && fields != null) {
          _replace(sel, '![${_escapeImageAlt(fields.first)}]($link)');
        }
      case 2:
        _body.value.selection = sel;
        await _insertImage(caption: alt);
      case 3:
        await Clipboard.setData(ClipboardData(text: raw));
      case 4:
        _replace(sel, '');
    }
  }

  Future<void> _offerConversion(String converted, int a, int b) async {
    final original = _body.value.text;
    if (a < 0 || b > original.length) return;
    final l = context.l10n;
    final table = converted.startsWith('|');
    final decision = await _choose(l.editorPaste, [
      (
        table ? Icons.table_chart_outlined : Icons.code,
        table ? l.editorAsTable : l.editorAsCode,
      ),
      (Icons.notes, l.editorKeep),
    ]);
    if (decision == 0 && mounted && original == _body.value.text) {
      _replace(
        TextSelection(baseOffset: a, extentOffset: b),
        converted,
        block: true,
      );
    }
  }

  Future<void> _paste() async {
    final sel = _normalizedBodySelection();
    final before = _body.value.text;
    final l = context.l10n;
    try {
      Map<String, dynamic>? data;
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        try {
          data = await const MethodChannel('com.moyue.application/system')
              .invokeMapMethod<String, dynamic>('editorClipboard');
        } on MissingPluginException {
          /* Plain text fallback. */
        }
      }
      if (!mounted || before != _body.value.text) return;
      if (data?['bytes'] case final Uint8List bytes) {
        await _insertImage(pasted: bytes, name: data?['name']);
        return;
      }
      final html = data?['html'] as String?;
      String? text;
      if (html != null && html.isNotEmpty) text = htmlToMarkdown(html);
      if (text == null || text.isEmpty) {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      }
      if (!mounted || before != _body.value.text) return;
      if (text == null || text.isEmpty) {
        _message(l.editorPasteError);
        return;
      }
      final value = RegExp(r'^https?://\S+$').hasMatch(text)
          ? smartEdit(before, sel.start, sel.end, text)
          : editRange(before, sel.start, sel.end, text);
      _body.value.value = value;
      _bodyFocus.requestFocus();
      final candidate = structuredPaste(text);
      if (candidate != null) {
        await _offerConversion(candidate, sel.start, sel.start + text.length);
      }
    } on Object catch (e, stack) {
      logMoyueFailure('Paste', e, stack);
      if (mounted) _message(l.editorPasteError);
    }
  }

  Widget _selectionMenu(BuildContext ctx, EditableTextState state) {
    void run(VoidCallback action) {
      state.hideToolbar();
      action();
    }

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        for (final button in state.contextMenuButtonItems)
          if (button.type == ContextMenuButtonType.copy &&
              _editor.selection.textInside(_editor.text).contains('\uFFFC'))
            ContextMenuButtonItem(
              type: button.type,
              onPressed: () => run(
                () => Clipboard.setData(
                  ClipboardData(text: _editor.selectedMarkdown),
                ),
              ),
            )
          else if (button.type == ContextMenuButtonType.paste)
            ContextMenuButtonItem(
              type: button.type,
              onPressed: () => run(_paste),
            )
          else if (button.type == ContextMenuButtonType.selectAll)
            ContextMenuButtonItem(
              type: button.type,
              onPressed: () => run(_editor.selectDocument),
            )
          else
            button,
        if (_editor.live && !_editor.selection.isCollapsed)
          ContextMenuButtonItem(
            label: ctx.l10n.editorCopySource,
            onPressed: () => run(() {
              Clipboard.setData(ClipboardData(text: _editor.selectedMarkdown));
            }),
          ),
      ],
    );
  }

  Future<void> _more() async {
    _editor.commitComposition();
    final l = context.l10n;
    final choice = await _choose(l.editorMore, [
      (Icons.find_replace, l.editorFind),
      (Icons.bar_chart, l.editorStats),
      (Icons.auto_awesome_outlined, l.suggestTitle),
      (Icons.copy_all, l.editorCopyAll),
    ]);
    if (!mounted || choice == null) return;
    final raw = _body.value.text;
    if (_mode.value != 0 && choice == 0) _showWriting();
    switch (choice) {
      case 0:
        await _find();
      case 1:
        final words = RegExp(r'[\u3400-\u9fff]|[a-zA-Z0-9]+')
            .allMatches(raw)
            .length;
        await _choose(l.editorStats, [
          (Icons.short_text, l.characterCount(raw.characters.length)),
          (Icons.notes, '${l.editorLines}   ${raw.split("\n").length}'),
          (Icons.spellcheck, '${l.editorWords}   $words'),
          (
            Icons.timer_outlined,
            '${l.editorMinutes}   ${(words / 300).ceil()}',
          ),
        ]);
      case 2:
        await _chooseTitle();
      case 3:
        await Clipboard.setData(ClipboardData(text: raw));
    }
  }

  Future<void> _find() async {
    final l = context.l10n;
    final values = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => _FieldsDialog(
        title: l.editorFind,
        fields: [(l.search, ''), (l.editorReplace, '')],
        find: true,
      ),
    );
    if (!mounted || values == null || values.first.isEmpty) return;
    final raw = _body.value.text;
    final query = values.first;
    var i = raw.indexOf(query, _normalizedBodySelection().end);
    if (i < 0) i = raw.indexOf(query);
    if (i < 0) {
      _message(l.editorNoMatch);
      return;
    }
    if (values.last == 'all') {
      final text = raw.replaceAll(query, values[1]);
      _body.value.value = editRange(
        text,
        0,
        0,
        '',
        caret: i + values[1].length,
      );
    } else if (values.last == 'one') {
      _body.value.value = editRange(raw, i, i + query.length, values[1]);
    } else {
      _body.value.selection = TextSelection(
        baseOffset: i,
        extentOffset: i + query.length,
      );
    }
    _bodyFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_editor.selection.isValid) return;
      _bodyFocus.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.bringIntoView(_editor.selection.extent);
    });
  }
}

class _FieldsDialog extends StatefulWidget {
  const _FieldsDialog({
    required this.title,
    required this.fields,
    this.find = false,
  });
  final String title;
  final List<(String, String)> fields;
  final bool find;
  @override
  State<_FieldsDialog> createState() => _FieldsDialogState();
}

class _FieldsDialogState extends State<_FieldsDialog> {
  late final inputs = widget.fields
      .map((e) => TextEditingController(text: e.$2))
      .toList();
  @override
  void dispose() {
    for (final c in inputs) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    void submit([String? action]) =>
        Navigator.pop(context, [for (final c in inputs) c.text, ?action]);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < inputs.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: TextField(
                  controller: inputs[i],
                  autofocus: widget.find ? i == 0 : i == inputs.length - 1,
                  decoration: InputDecoration(labelText: widget.fields[i].$1),
                  autocorrect: false,
                  enableSuggestions: false,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        if (widget.find) ...[
          TextButton(onPressed: () => submit('next'), child: Text(l.search)),
          TextButton(
            onPressed: () => submit('one'),
            child: Text(l.editorReplace),
          ),
          TextButton(
            onPressed: () => submit('all'),
            child: Text(l.editorReplaceAll),
          ),
        ] else
          FilledButton(onPressed: () => submit(), child: Text(l.save)),
      ],
    );
  }
}

class _EditorFieldsSheet extends StatefulWidget {
  const _EditorFieldsSheet({
    required this.title,
    required this.fields,
    this.multiline = false,
    this.code = false,
    this.table = false,
  });

  final String title;
  final List<(String, String)> fields;
  final bool multiline;
  final bool code;
  final bool table;

  @override
  State<_EditorFieldsSheet> createState() => _EditorFieldsSheetState();
}

class _EditorFieldsSheetState extends State<_EditorFieldsSheet> {
  late final List<TextEditingController> _inputs;
  late final List<FocusNode> _focusNodes;

  @override
  void initState() {
    super.initState();
    _inputs = [
      for (final field in widget.fields)
        TextEditingController(text: field.$2)..addListener(_onFieldChanged),
    ];
    _focusNodes = [
      for (var i = 0; i < widget.fields.length; i++)
        FocusNode()..addListener(_onFieldChanged),
    ];
  }

  @override
  void dispose() {
    for (final c in _inputs) {
      c.removeListener(_onFieldChanged);
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.removeListener(_onFieldChanged);
      f.dispose();
    }
    super.dispose();
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  void _submit() {
    Navigator.pop(context, [for (final c in _inputs) c.text]);
  }

  Widget _buildInputBox(BuildContext context, int index) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final controller = _inputs[index];
    final focusNode = _focusNodes[index];
    final isLast = index == _inputs.length - 1;
    final isMultilineField = widget.multiline && isLast;
    final label = widget.fields[index].$1;

    final underlineColor = inkMode
        ? colors.onSurface
        : focusNode.hasFocus
        ? colors.primary
        : colors.outlineVariant;
    final underlineWidth = inkMode
        ? 1.8
        : focusNode.hasFocus
        ? 1.6
        : 1.0;

    final strippedFieldTheme = theme.copyWith(
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
        isDense: true,
      ),
    );

    const flatDecoration = InputDecoration(
      filled: false,
      isCollapsed: true,
      contentPadding: EdgeInsets.zero,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
    );

    final textField = Theme(
      data: strippedFieldTheme,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: isLast,
        minLines: isMultilineField ? 4 : 1,
        maxLines: isMultilineField ? 9 : 1,
        scrollPhysics: const BouncingScrollPhysics(),
        textInputAction: isMultilineField
            ? TextInputAction.newline
            : isLast
            ? TextInputAction.done
            : TextInputAction.next,
        onSubmitted: isMultilineField
            ? null
            : (_) {
                if (isLast) {
                  _submit();
                } else {
                  _focusNodes[index + 1].requestFocus();
                }
              },
        autocorrect: false,
        enableSuggestions: false,
        style: isMultilineField
            ? theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
                fontSize: 14,
                height: 1.5,
                color: colors.onSurface,
              )
            : theme.textTheme.bodyLarge?.copyWith(
                fontSize: 15.5,
                height: 1.35,
                color: colors.onSurface,
              ),
        decoration: flatDecoration.copyWith(
          hintText: label,
          hintStyle: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 14.5,
            color: colors.onSurfaceVariant.withValues(alpha: 0.56),
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Container(
          key: ValueKey('editor-sheet-input-$index'),
          height: isMultilineField ? null : 46,
          decoration: BoxDecoration(
            color: inkMode
                ? colors.onSurface.withValues(alpha: 0.035)
                : colors.onSurface.withValues(alpha: isDark ? 0.065 : 0.048),
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(inkMode ? 4 : 8),
            ),
            border: Border(
              bottom: BorderSide(color: underlineColor, width: underlineWidth),
            ),
          ),
          padding: isMultilineField
              ? const EdgeInsets.fromLTRB(12, 10, 12, 10)
              : const EdgeInsets.fromLTRB(12, 0, 8, 0),
          child: isMultilineField
              ? textField
              : Row(
                  children: [
                    Expanded(child: textField),
                    if (controller.text.isNotEmpty)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          controller.clear();
                          focusNode.requestFocus();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: colors.onSurfaceVariant.withValues(
                              alpha: 0.72,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildHelperChip(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
    IconData? icon,
    String? tooltip,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final isDark = theme.brightness == Brightness.dark;
    final chip = Material(
      color: inkMode
          ? colors.surface
          : colors.onSurface.withValues(alpha: isDark ? 0.08 : 0.06),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(inkMode ? 4 : 8),
        side: inkMode
            ? BorderSide(color: colors.onSurface.withValues(alpha: 0.55))
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: icon != null ? 10 : 12,
            vertical: 7,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: colors.onSurface),
                if (label.isNotEmpty) const SizedBox(width: 5),
              ],
              if (label.isNotEmpty)
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (tooltip == null) return chip;
    return Tooltip(message: tooltip, child: chip);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l = context.l10n;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final bottomPadding = keyboardBottom > 0
        ? keyboardBottom + 14
        : safeBottom + 18;
    final maxBodyHeight = math.max(
      180.0,
      MediaQuery.sizeOf(context).height * 0.72 - keyboardBottom,
    );

    return Padding(
      key: const ValueKey('editor-fields-action-sheet'),
      padding: EdgeInsets.only(top: 10, bottom: bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              key: const ValueKey('editor-fields-sheet-handle'),
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                color: colors.onSurface.withValues(
                  alpha: inkMode ? 0.55 : 0.18,
                ),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: SizedBox(
              height: 36,
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onSurfaceVariant,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(48, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      l.cancel,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 15,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _submit,
                    style: TextButton.styleFrom(
                      foregroundColor: inkMode
                          ? colors.onSurface
                          : colors.primary,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(48, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      l.save,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: inkMode ? colors.onSurface : colors.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(
            height: 1,
            thickness: inkMode ? 0.9 : 0.7,
            color: inkMode
                ? colors.onSurface.withValues(alpha: 0.32)
                : colors.outlineVariant.withValues(alpha: 0.55),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxBodyHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _inputs.length; i++) ...[
                    if (i > 0) const SizedBox(height: 14),
                    _buildInputBox(context, i),
                  ],
                  if (widget.table) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _buildHelperChip(
                          context,
                          icon: Icons.keyboard_return_rounded,
                          label: l.editorCellBreak,
                          onTap: () {
                            final c = _inputs.last;
                            c.value = insertTableCellBreak(c.value);
                          },
                        ),
                        _buildHelperChip(
                          context,
                          icon: Icons.playlist_add_rounded,
                          label: l.editorAddRow,
                          onTap: () {
                            final c = _inputs.last;
                            c.value = insertTableRow(c.value);
                          },
                        ),
                      ],
                    ),
                  ],
                  if (widget.code) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: Row(
                        children: [
                          for (final token in [
                            '  ',
                            '()',
                            '[]',
                            '{}',
                            ';',
                            '=',
                            '=>',
                            '``',
                          ]) ...[
                            _buildHelperChip(
                              context,
                              label: token == '  ' ? '⇥' : token,
                              onTap: () {
                                final c = _inputs.last;
                                final s = c.selection.isValid
                                    ? c.selection
                                    : TextSelection.collapsed(
                                        offset: c.text.length,
                                      );
                                final pair = const [
                                  '()',
                                  '[]',
                                  '{}',
                                  '``',
                                ].contains(token);
                                c.value = editRange(
                                  c.text,
                                  s.start,
                                  s.end,
                                  pair
                                      ? '${token[0]}${s.textInside(c.text)}${token[1]}'
                                      : token,
                                  caret: pair ? s.end + 1 : null,
                                );
                              },
                            ),
                            const SizedBox(width: 6),
                          ],
                          _buildHelperChip(
                            context,
                            icon: Icons.copy_rounded,
                            label: '',
                            tooltip: l.copyCode,
                            onTap: () => Clipboard.setData(
                              ClipboardData(text: _inputs.last.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SlashGlassAction extends StatefulWidget {
  const _SlashGlassAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_SlashGlassAction> createState() => _SlashGlassActionState();
}

class _SlashGlassActionState extends State<_SlashGlassAction> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduced = moyueReduceMotionOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: AnimatedContainer(
          duration: Duration(milliseconds: reduced ? 60 : 140),
          curve: Curves.easeOutCubic,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: _pressed
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.48))
                : Colors.transparent,
            border: _pressed
                ? Border.all(
                    color: Colors.white.withValues(alpha: isDark ? 0.30 : 0.68),
                    width: 0.8,
                  )
                : null,
          ),
          child: AnimatedScale(
            scale: _pressed && !reduced ? 1.06 : 1.0,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutBack,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 17, color: widget.color),
                const SizedBox(width: 6),
                Text(
                  widget.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: widget.color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
