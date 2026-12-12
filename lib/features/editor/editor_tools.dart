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
      return Positioned(
        left: 16,
        right: 16,
        bottom:
            math.max(
              MediaQuery.viewPaddingOf(ctx).bottom,
              _rawKeyboardInset.value,
            ) +
            70,
        child: Material(
          elevation: 3,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: 54,
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final item in actions)
                        TextButton.icon(
                          icon: Icon(item.$2, size: 18),
                          label: Text(item.$3),
                          onPressed: () {
                            _slash.value = '';
                            final b = _normalizedBodySelection().end;
                            if (b < v.length ||
                                _body.value.text.substring(b - v.length, b) !=
                                    v) {
                              return;
                            }
                            _body.value.value = editRange(
                              _body.value.text,
                              b - v.length,
                              b,
                              '',
                            );
                            _runInsert(item);
                          },
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _slash.value = '',
                ),
              ],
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
    bool multiline = false,
  }) => showDialog<List<String>>(
    context: context,
    builder: (ctx) => _FieldsDialog(
      title: title,
      fields: fields,
      code: code,
      multiline: multiline,
    ),
  );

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
        final fields = await _fields(l.editorTable, [
          ('Markdown', value),
        ], multiline: true);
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
      (Icons.content_paste_go, l.editorPaste),
      (Icons.select_all, l.editorSelectAll),
      (Icons.copy_all, l.editorCopyAll),
      (Icons.ios_share, l.shareAsFile),
      (Icons.file_download_outlined, l.editorExport),
      (Icons.swap_horiz, _editor.live ? l.sourceWriting : l.liveWriting),
    ]);
    if (!mounted || choice == null) return;
    final raw = _body.value.text;
    if (_mode.value != 0 && const {0, 3, 4, 8}.contains(choice)) _showWriting();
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
        await _paste();
      case 4:
        _editor.selectDocument();
        _bodyFocus.requestFocus();
      case 5:
        await Clipboard.setData(ClipboardData(text: raw));
      case 6:
      case 7:
        final name =
            '${_effectiveTitle.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').replaceFirst(RegExp(r'\.md$', caseSensitive: false), '')}.md';
        final bytes = utf8.encode(raw);
        try {
          if (choice == 6) {
            await SystemShareService.shareBytes(
              context,
              bytes: bytes,
              fileName: name,
              mimeType: 'text/markdown',
            );
          } else {
            await FilePicker.saveFile(
              fileName: name,
              bytes: bytes,
              mimeType: 'text/markdown',
            );
          }
        } on Object catch (e, stack) {
          logMoyueFailure('Export Markdown', e, stack);
          if (mounted) {
            _message(choice == 6 ? l.shareFailed : l.storageOperationFailed);
          }
        }
      case 8:
        _slash.value = '';
        _editor.changeMode(!_editor.live);
        _bodyFocus.requestFocus();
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
    this.multiline = false,
    this.code = false,
    this.find = false,
  });
  final String title;
  final List<(String, String)> fields;
  final bool multiline, code, find;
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
                  minLines: widget.multiline && i == inputs.length - 1 ? 4 : 1,
                  maxLines: widget.multiline && i == inputs.length - 1 ? 12 : 1,
                  style: widget.multiline
                      ? const TextStyle(fontFamily: 'monospace')
                      : null,
                  autocorrect: false,
                  enableSuggestions: false,
                ),
              ),
            if (widget.code)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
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
                    ])
                      TextButton(
                        onPressed: () {
                          final c = inputs.last;
                          final s = c.selection.isValid
                              ? c.selection
                              : TextSelection.collapsed(offset: c.text.length);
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
                        child: Text(token == '  ' ? '⇥' : token),
                      ),
                    IconButton(
                      icon: const Icon(Icons.copy),
                      tooltip: l.copyCode,
                      onPressed: () => Clipboard.setData(
                        ClipboardData(text: inputs.last.text),
                      ),
                    ),
                  ],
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
