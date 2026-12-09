import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';
import 'package:moyue_application/widgets/document_content_loader.dart';

import 'editor_keyboard_controller.dart';

Route<ReadingDocument?> markdownEditorRoute(
  BuildContext context,
  Object? arguments,
) {
  final value = arguments as Map<Object?, Object?>?;
  final hasDocument = value != null && value['id'] is String;
  final document = !hasDocument
      ? null
      : ReadingDocument(
          id: value['id']! as String,
          title: value['title']! as String,
          content: value['content']! as String,
          contentLoaded: value['contentLoaded'] as bool? ?? true,
          kind: DocumentKind.markdown,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            value['updatedAt']! as int,
          ),
          filePath: value['filePath'] as String?,
          folderId: value['folderId'] as String?,
          relativePath: value['relativePath'] as String?,
          logicalPath: value['logicalPath'] as String?,
        );
  final targetFolderId = value?['targetFolderId'] as String?;
  final targetFolder = targetFolderId == null
      ? null
      : LibraryFolder(
          id: targetFolderId,
          name: (value?['targetFolderName'] as String?) ?? '',
          documents: const [],
          updatedAt: DateTime.now(),
        );
  final targetLogicalDirectory =
      (value?['targetLogicalDirectory'] as String?) ?? '';
  return moyuePageRoute<ReadingDocument?>(
    context: context,
    builder: (_) => document == null || document.contentLoaded
        ? MarkdownEditorPage(
            document: document,
            targetFolder: targetFolder,
            targetLogicalDirectory: targetLogicalDirectory,
          )
        : DocumentContentLoader(
            document: document,
            builder: (loaded) => MarkdownEditorPage(document: loaded),
          ),
  );
}

Map<String, Object?>? markdownEditorArguments(
  ReadingDocument? document, {
  LibraryFolder? targetFolder,
  String targetLogicalDirectory = '',
}) {
  if (document == null) {
    if (targetFolder == null) return null;
    return {
      'targetFolderId': targetFolder.id,
      'targetFolderName': targetFolder.name,
      'targetLogicalDirectory': targetLogicalDirectory,
    };
  }
  return {
    'id': document.id,
    'title': document.title,
    'content': document.content,
    'contentLoaded': document.contentLoaded,
    'updatedAt': document.updatedAt.millisecondsSinceEpoch,
    'filePath': document.filePath,
    'folderId': document.folderId,
    'relativePath': document.relativePath,
    'logicalPath': document.logicalPath,
  };
}

class MarkdownEditorPage extends StatefulWidget {
  const MarkdownEditorPage({
    this.document,
    this.targetFolder,
    this.targetLogicalDirectory = '',
    this.storage,
    super.key,
  });
  final ReadingDocument? document;
  final LibraryFolder? targetFolder;
  final String targetLogicalDirectory;
  final MoyueStorageService? storage;

  @override
  State<MarkdownEditorPage> createState() => _MarkdownEditorPageState();
}

class _MarkdownEditorPageState extends State<MarkdownEditorPage>
    with RestorationMixin, WidgetsBindingObserver {
  late final RestorableTextEditingController _title;
  late final RestorableTextEditingController _body;
  final RestorableInt _mode = RestorableInt(0);
  final RestorableBool _dirty = RestorableBool(false);
  bool _saving = false;
  bool _listenersAttached = false;
  Timer? _autosaveTimer;
  String _lastTitleText = '';
  String _lastBodyText = '';
  Completer<void>? _saveCompletion;
  bool _exitRequested = false;
  MoyueStorageService get _storage =>
      widget.storage ?? MoyueStorageService.instance;
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _bodyFocus = FocusNode();
  final UndoHistoryController _titleUndo = UndoHistoryController();
  final UndoHistoryController _bodyUndo = UndoHistoryController();
  bool _lastEditedTitle = false;
  final ScrollController _bodyScrollController = ScrollController();
  final ValueNotifier<double> _bodyScrollClearance = ValueNotifier(0);
  final ValueNotifier<double> _rawKeyboardInset = ValueNotifier(0);
  ReadingDocument? _currentDocument;
  bool _importingImage = false;
  String? _editorMessage;
  bool _saveFailed = false;
  Timer? _editorMessageTimer;
  final ReaderImageSessionCache _previewImageCache = ReaderImageSessionCache();

  @override
  String? get restorationId =>
      'markdown_editor_${widget.document?.id.hashCode ?? 'new'}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentDocument = widget.document;
    _title = RestorableTextEditingController(
      text: widget.document?.title ?? '',
    );
    _body = RestorableTextEditingController(
      text: widget.document?.content ?? '',
    );
    _titleFocus.addListener(_rememberEditingTarget);
    _bodyFocus.addListener(_rememberEditingTarget);
  }

  void _rememberEditingTarget() {
    if (_titleFocus.hasFocus) {
      _lastEditedTitle = true;
    } else if (_bodyFocus.hasFocus) {
      _lastEditedTitle = false;
    }
  }

  UndoHistoryController get _activeUndo =>
      _titleFocus.hasFocus || (!_bodyFocus.hasFocus && _lastEditedTitle)
      ? _titleUndo
      : _bodyUndo;

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_title, 'title');
    registerForRestoration(_body, 'body');
    registerForRestoration(_mode, 'mode');
    registerForRestoration(_dirty, 'dirty');
    // The built-in UndoHistory ignores values with an invalid selection.
    // Initialize the cursor before its first frame so a new draft's empty
    // title/body become valid undo starting points.
    for (final controller in [_title.value, _body.value]) {
      if (!controller.selection.isValid) {
        controller.selection = TextSelection.collapsed(
          offset: controller.text.length,
        );
      }
    }
    if (!_listenersAttached) {
      _lastTitleText = _title.value.text;
      _lastBodyText = _body.value.text;
      _title.value.addListener(_changed);
      _body.value.addListener(_changed);
      _listenersAttached = true;
    }
  }

  bool _isEffectivelyEmpty(String value) =>
      value.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '').trim().isEmpty;

  void _changed() {
    final title = _title.value.text;
    final body = _body.value.text;
    if (title == _lastTitleText && body == _lastBodyText) return;
    _lastTitleText = title;
    _lastBodyText = body;
    final isBlankNewDraft =
        widget.document == null &&
        _isEffectivelyEmpty(title) &&
        _isEffectivelyEmpty(body);
    if (isBlankNewDraft) {
      _autosaveTimer?.cancel();
      if (_dirty.value && mounted) setState(() => _dirty.value = false);
      return;
    }
    if (!_dirty.value && mounted) setState(() => _dirty.value = true);
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(
      const Duration(milliseconds: 900),
      () => unawaited(_persist(popAfter: false)),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_persist(popAfter: false));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autosaveTimer?.cancel();
    _editorMessageTimer?.cancel();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    _titleUndo.dispose();
    _bodyUndo.dispose();
    _bodyScrollController.dispose();
    _bodyScrollClearance.dispose();
    _rawKeyboardInset.dispose();
    _previewImageCache.clear();
    _title.value.removeListener(_changed);
    _body.value.removeListener(_changed);
    _title.dispose();
    _body.dispose();
    _mode.dispose();
    _dirty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return _KeyboardStableViewport(
      child: PopScope<ReadingDocument?>(
        // 拦截系统返回：与「保存」一致，先落盘、再清理、最后退出，
        // 保证磁盘正文始终包含已插入的图片链接，避免清理误删。
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          unawaited(_exitWithSave());
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          extendBody: true,
          backgroundColor: Colors.transparent,
          body: Stack(
            fit: StackFit.expand,
            children: [
              const Positioned.fill(child: MoyueBackdrop()),
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(top: 66),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 8, 22, 10),
                        child: Row(
                          children: [
                            Icon(
                              _dirty.value
                                  ? Icons.cloud_upload_outlined
                                  : Icons.cloud_done_outlined,
                              size: 15,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      _saving
                                          ? l10n.saving
                                          : _saveFailed
                                          ? l10n.editorSaveFailed
                                          : _dirty.value
                                          ? l10n.draftQueued
                                          : l10n.autoSaved,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: _saveFailed
                                                ? theme.colorScheme.error
                                                : theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                  if (_saveFailed && !_saving) ...[
                                    const SizedBox(width: 4),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        minimumSize: Size.zero,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () => unawaited(
                                        _persist(popAfter: false, force: true),
                                      ),
                                      child: Text(l10n.retryOperation),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              l10n.characterCount(
                                _body.value.text.characters.length,
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final inkMode = MoyueMotion.isInkModeOf(context);
                            final reduced = moyueReduceMotionOf(context);
                            final toPreview = _mode.value == 1;
                            return AnimatedSwitcher(
                              duration: inkMode
                                  ? Duration.zero
                                  : reduced
                                  ? MoyueMotion.reducedFade
                                  : MoyueMotion.duration(
                                      context,
                                      const Duration(milliseconds: 360),
                                    ),
                              switchInCurve: MoyueMotion.continuityCurve,
                              switchOutCurve: Curves.easeOut,
                              transitionBuilder: (child, animation) {
                                if (inkMode || reduced) {
                                  return FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  );
                                }
                                final isIncoming =
                                    child.key ==
                                    ValueKey(toPreview ? 'preview' : 'edit');
                                final direction = toPreview ? 1.0 : -1.0;
                                final beginOffset = isIncoming
                                    ? Offset(0.05 * direction, 0)
                                    : Offset(-0.04 * direction, 0);
                                return FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: beginOffset,
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                );
                              },
                              child: _mode.value == 0
                                  ? _EditorCanvas(
                                      key: const ValueKey('edit'),
                                      title: _title.value,
                                      body: _body.value,
                                      titleFocus: _titleFocus,
                                      bodyFocus: _bodyFocus,
                                      titleUndo: _titleUndo,
                                      bodyUndo: _bodyUndo,
                                      bodyScrollController:
                                          _bodyScrollController,
                                      bottomScrollClearance:
                                          _bodyScrollClearance,
                                    )
                                  : _PreviewCanvas(
                                      key: const ValueKey('preview'),
                                      body: _body.value.text,
                                      document: _currentDocument,
                                      imageCache: _previewImageCache,
                                    ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: SizedBox(
                      height: 44,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: MoyueGlassIconButton(
                              icon: const Icon(
                                Icons.chevron_left_rounded,
                                size: 22,
                              ),
                              onPressed: _exitWithSave,
                              semanticLabel: l10n.back,
                              size: 44,
                              useOwnLayer: true,
                              settings: moyueGlassSettings(context),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListenableBuilder(
                                  listenable: Listenable.merge([
                                    _titleFocus,
                                    _bodyFocus,
                                    _titleUndo,
                                    _bodyUndo,
                                  ]),
                                  builder: (context, _) {
                                    final undo = _activeUndo;
                                    final enabled = _mode.value == 0;
                                    return Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        MoyueGlassIconButton(
                                          icon: const Icon(
                                            Icons.undo_rounded,
                                            size: 21,
                                          ),
                                          onPressed:
                                              enabled && undo.value.canUndo
                                              ? undo.undo
                                              : null,
                                          semanticLabel: l10n.undo,
                                          size: 44,
                                          useOwnLayer: true,
                                          settings: moyueGlassSettings(context),
                                        ),
                                        const SizedBox(width: 4),
                                        MoyueGlassIconButton(
                                          icon: const Icon(
                                            Icons.redo_rounded,
                                            size: 21,
                                          ),
                                          onPressed:
                                              enabled && undo.value.canRedo
                                              ? undo.redo
                                              : null,
                                          semanticLabel: l10n.redo,
                                          size: 44,
                                          useOwnLayer: true,
                                          settings: moyueGlassSettings(context),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(width: 4),
                                MoyueGlassIconButton(
                                  icon: AnimatedSwitcher(
                                    duration: MoyueMotion.isInkModeOf(context)
                                        ? Duration.zero
                                        : moyueReduceMotionOf(context)
                                        ? MoyueMotion.reducedFade
                                        : MoyueMotion.duration(
                                            context,
                                            const Duration(milliseconds: 280),
                                          ),
                                    switchInCurve: MoyueMotion.continuityCurve,
                                    transitionBuilder: (child, animation) =>
                                        moyueReduceMotionOf(context)
                                        ? FadeTransition(
                                            opacity: animation,
                                            child: child,
                                          )
                                        : FadeTransition(
                                            opacity: animation,
                                            child: ScaleTransition(
                                              scale: Tween<double>(
                                                begin: 0.72,
                                                end: 1.0,
                                              ).animate(animation),
                                              child: child,
                                            ),
                                          ),
                                    child: Icon(
                                      _mode.value == 0
                                          ? Icons.visibility_outlined
                                          : Icons.edit_outlined,
                                      key: ValueKey(_mode.value),
                                      size: 20,
                                    ),
                                  ),
                                  onPressed: () {
                                    final nextMode = _mode.value == 0 ? 1 : 0;
                                    if (nextMode == 1) {
                                      FocusManager.instance.primaryFocus
                                          ?.unfocus();
                                    }
                                    setState(() {
                                      _mode.value = nextMode;
                                    });
                                  },
                                  semanticLabel: _mode.value == 0
                                      ? l10n.preview
                                      : l10n.continueEditing,
                                  size: 44,
                                  useOwnLayer: true,
                                  settings: moyueGlassSettings(context),
                                ),
                                const SizedBox(width: 4),
                                MoyueGlassIconButton(
                                  icon: _saving
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.check_rounded,
                                          size: 21,
                                        ),
                                  onPressed: _saving ? null : _save,
                                  semanticLabel: l10n.save,
                                  size: 44,
                                  useOwnLayer: true,
                                  settings: moyueGlassSettings(context),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _EditorKeyboardDock(
                enabled: _mode.value == 0,
                titleFocus: _titleFocus,
                bodyFocus: _bodyFocus,
                bodyScrollClearance: _bodyScrollClearance,
                rawKeyboardInset: _rawKeyboardInset,
                onKeyboardSettledOpen: _ensureCaretAboveKeyboard,
                onFormat: _applyFormat,
                onInsertImage: _insertImage,
                onHideKeyboard: _hideKeyboard,
                importingImage: _importingImage,
              ),
              ValueListenableBuilder<double>(
                valueListenable: _rawKeyboardInset,
                builder: (context, keyboardInset, _) {
                  final dockAboveKeyboard =
                      keyboardInset > 0 &&
                      _mode.value == 0 &&
                      _bodyFocus.hasFocus;
                  final safeBottom = MediaQuery.paddingOf(context).bottom;
                  final bottomInset = keyboardInset > 0
                      ? keyboardInset + (dockAboveKeyboard ? 76 : 20)
                      : safeBottom +
                            (_mode.value == 0 && _bodyScrollClearance.value > 0
                                ? 76
                                : 20);
                  return Positioned.fill(
                    child: MoyueTransientMessageOverlay(
                      message: _editorMessage,
                      bottomInset: bottomInset,
                      onDismiss: _dismissMessage,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _hideKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// 键盘首次弹出落位后，若正文光标被键盘与悬浮工具栏遮挡，自动平滑顶入可视区。
  void _ensureCaretAboveKeyboard(double keyboardInset) {
    if (!mounted ||
        _mode.value != 0 ||
        !_bodyFocus.hasFocus ||
        keyboardInset <= 0 ||
        !_bodyScrollController.hasClients) {
      return;
    }
    final focusContext = _bodyFocus.context;
    if (focusContext == null) return;
    final editable = focusContext.findAncestorStateOfType<EditableTextState>();
    final renderEditable = editable?.renderEditable;
    if (renderEditable == null || !renderEditable.attached) return;
    final selection = _body.value.selection;
    if (!selection.isValid) return;

    final localCaret = renderEditable.getLocalRectForCaret(selection.extent);
    final globalBottom = renderEditable.localToGlobal(localCaret.bottomLeft).dy;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final safeVisibleBottom = screenHeight - keyboardInset - 88;
    final overlap = globalBottom - safeVisibleBottom;
    if (overlap <= 0) return;

    final target = (_bodyScrollController.offset + overlap).clamp(
      0.0,
      _bodyScrollController.position.maxScrollExtent,
    );
    if ((target - _bodyScrollController.offset).abs() < 1.0) return;
    final duration = MoyueMotion.isInkModeOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    if (duration == Duration.zero) {
      _bodyScrollController.jumpTo(target);
    } else {
      unawaited(
        _bodyScrollController.animateTo(
          target,
          duration: duration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  /// 统一退出流程（头部返回按钮与系统返回手势共用）：
  /// 先落盘保存，再安排基于最新正文的图片清理，不让清理阻塞退出。
  Future<void> _exitWithSave() async {
    final route = ModalRoute.of(context);
    if (_exitRequested || route?.isCurrent != true) return;
    _exitRequested = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await _persist(popAfter: true);
    } finally {
      // Remain latched throughout the reverse animation. Release only when a
      // failed/invalid save leaves the editor on screen and allows a retry.
      if (mounted && route!.isCurrent) _exitRequested = false;
    }
  }

  Future<void> _save() => _exitWithSave();

  /// 结束编辑（保存或退出）后清理 images/ 目录下未被引用的图片，
  /// 例如插入后又被删掉链接的图片。失败静默，不影响主流程。
  ///
  /// [pendingContent] 必须传入当前正文快照：若退出时未保存，磁盘正文
  /// 还不含刚插入的链接，缺少它会导致清理误删新图片。
  Future<void> _cleanupImages({String? pendingContent}) async {
    final document = _currentDocument;
    if (document == null || document.relativePath == null) return;
    try {
      await _storage.cleanupUnreferencedImages(
        document,
        pendingContent: pendingContent,
      );
    } on Object {
      // 忽略清理失败。
    }
  }

  Future<void> _insertImage() async {
    if (_importingImage) return;
    final insertionSelection = _normalizedBodySelection();
    setState(() => _importingImage = true);
    try {
      var document = _currentDocument;
      if (document == null ||
          document.relativePath == null ||
          document.folderId == null) {
        // 旧版根目录文档（无 folderId）也要进入新索引存储。
        // 即使正文没有改动，插图操作也会强制完成这次迁移。
        await _persist(popAfter: false, force: true);
        if (!mounted) return;
        document = _currentDocument;
      }
      if (document == null ||
          document.relativePath == null ||
          document.folderId == null) {
        _message(
          _title.value.text.trim().isEmpty
              ? context.l10n.insertImageNeedsTitle
              : context.l10n.imageImportFailed,
        );
        return;
      }
      final file = await FilePicker.pickFile(type: FileType.image);
      if (!mounted) return;
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final maxRawBytes = ImageCompressionService.instance.preset.enabled
          ? 25 * 1024 * 1024
          : 8 * 1024 * 1024;
      if (bytes.length > maxRawBytes) {
        _message(context.l10n.editorImageTooLarge);
        return;
      }
      final link = await _storage.saveDocumentImage(
        document: document,
        fileName: file.name,
        bytes: bytes,
      );
      if (!mounted) return;
      if (link == null) {
        _message(context.l10n.imageImportFailed);
        return;
      }
      final controller = _body.value;
      final text = controller.text;
      final selection = _clampSelection(insertionSelection, text.length);
      final selectedText = selection.isCollapsed
          ? ''
          : text.substring(selection.start, selection.end).trim();
      final alt = _escapeImageAlt(
        selectedText.isEmpty ? file.name : selectedText,
      );
      final leadingNewline =
          selection.start > 0 && text[selection.start - 1] != '\n' ? '\n' : '';
      final trailingNewline =
          selection.end < text.length && text[selection.end] != '\n'
          ? '\n'
          : '';
      final snippet = '$leadingNewline![$alt]($link)$trailingNewline';
      controller.value = TextEditingValue(
        text: text.replaceRange(selection.start, selection.end, snippet),
        selection: TextSelection.collapsed(
          offset: selection.start + snippet.length,
        ),
      );
      _bodyFocus.requestFocus();
      _message(context.l10n.imageImportSucceeded);
    } on Object catch (error, stack) {
      logMoyueFailure('Insert editor image', error, stack);
      if (mounted) _message(context.l10n.imageImportFailed);
    } finally {
      if (mounted) {
        _bodyFocus.requestFocus();
        setState(() => _importingImage = false);
      }
    }
  }

  TextSelection _normalizedBodySelection() =>
      _clampSelection(_body.value.selection, _body.value.text.length);

  TextSelection _clampSelection(TextSelection selection, int textLength) {
    if (!selection.isValid) {
      return TextSelection.collapsed(offset: textLength);
    }
    return TextSelection(
      baseOffset: selection.baseOffset.clamp(0, textLength),
      extentOffset: selection.extentOffset.clamp(0, textLength),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  String _escapeImageAlt(String value) =>
      value.replaceAll('\\', r'\\').replaceAll(']', r'\]');

  void _message(String message) {
    _editorMessageTimer?.cancel();
    setState(() => _editorMessage = message);
    _editorMessageTimer = Timer(const Duration(seconds: 3), _dismissMessage);
  }

  void _dismissMessage() {
    _editorMessageTimer?.cancel();
    _editorMessageTimer = null;
    if (!mounted || _editorMessage == null) return;
    setState(() => _editorMessage = null);
  }

  Future<void> _persist({required bool popAfter, bool force = false}) async {
    _autosaveTimer?.cancel();
    if (_saving) {
      await _saveCompletion?.future;
      if (mounted) await _persist(popAfter: popAfter, force: force);
      return;
    }
    final title = _title.value.text.trim();
    final contentSnapshot = _body.value.text;
    // 新建文稿若最终标题与正文均为空（即使中途触发过 900ms 自动保存，
    // 或是输入后删空/仅剩空白字符），退出时直接清理临时草稿并返回，
    // 不再拦住用户要求填写标题，也不在书库留下空文件。
    if (widget.document == null &&
        _isEffectivelyEmpty(title) &&
        _isEffectivelyEmpty(contentSnapshot)) {
      if (_dirty.value && mounted) {
        setState(() => _dirty.value = false);
      }
      if (popAfter) {
        final autoSaved = _currentDocument;
        if (autoSaved != null) {
          _currentDocument = null;
          try {
            await _storage.deleteDocument(autoSaved);
          } on Object catch (error, stack) {
            logMoyueFailure('Delete empty auto-saved draft', error, stack);
          }
        }
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context, null);
        }
      }
      return;
    }
    if (!_dirty.value && !force) {
      if (popAfter && mounted && ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_cleanupImages(pendingContent: contentSnapshot));
        Navigator.pop(context, _currentDocument);
      }
      return;
    }
    if (title.isEmpty) {
      if (popAfter && mounted) {
        _message(context.l10n.enterDraftTitle);
      }
      return;
    }
    final titleSnapshot = _title.value.text;
    final completion = Completer<void>();
    _saveCompletion = completion;
    if (mounted) setState(() => _saving = true);
    var saved = false;
    try {
      final document = _currentDocument == null && widget.targetFolder != null
          ? await _storage.createMarkdownInFolder(
              folder: widget.targetFolder!,
              title: title,
              content: contentSnapshot,
              logicalDirectory: widget.targetLogicalDirectory,
            )
          : await _storage.saveDocument(
              title: title,
              content: contentSnapshot,
              kind: DocumentKind.markdown,
              existingDocument: _currentDocument,
            );
      _currentDocument = document;
      saved = true;
      unawaited(
        RssArticleCacheService.instance.unlinkByDocumentId(document.id),
      );
      if (mounted) {
        _saveFailed = false;
        if (_editorMessage == context.l10n.editorSaveFailed) {
          _dismissMessage();
        }
        // A save may finish after the user has typed more text. Never mark
        // those newer edits as saved or clear their scheduled autosave.
        _dirty.value =
            titleSnapshot != _title.value.text ||
            contentSnapshot != _body.value.text;
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Save Markdown', error, stack);
      _saveFailed = true;
      if (popAfter && mounted) _message(context.l10n.editorSaveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
      completion.complete();
      if (identical(_saveCompletion, completion)) _saveCompletion = null;
    }
    if (saved && mounted) {
      if (popAfter) {
        // Also persists any edits made while the previous write was running.
        await _persist(popAfter: true);
      } else if (_dirty.value) {
        _autosaveTimer?.cancel();
        _autosaveTimer = Timer(
          const Duration(milliseconds: 900),
          () => unawaited(_persist(popAfter: false)),
        );
      }
    }
  }

  void _applyFormat(_MarkdownFormat format) {
    _bodyFocus.requestFocus();
    switch (format) {
      case _MarkdownFormat.heading:
        _toggleLineMarker('## ');
      case _MarkdownFormat.bold:
        _toggleWrappedSelection('**', '**', context.l10n.boldPlaceholder);
      case _MarkdownFormat.italic:
        _toggleWrappedSelection('_', '_', context.l10n.italicPlaceholder);
      case _MarkdownFormat.quote:
        _toggleLineMarker('> ');
      case _MarkdownFormat.list:
        _toggleLineMarker('- ');
      case _MarkdownFormat.link:
        _toggleWrappedSelection(
          '[',
          '](https://)',
          context.l10n.linkPlaceholder,
        );
      case _MarkdownFormat.code:
        _toggleWrappedSelection('`', '`', context.l10n.codePlaceholder);
    }
  }

  void _toggleWrappedSelection(
    String before,
    String after,
    String placeholder,
  ) {
    final controller = _body.value;
    final text = controller.text;
    final selection = _clampSelection(controller.selection, text.length);
    final start = selection.start;
    final end = selection.end;

    final wrappedStart = start - before.length;
    final wrappedEnd = end + after.length;
    if (wrappedStart >= 0 &&
        wrappedEnd <= text.length &&
        text.substring(wrappedStart, start) == before &&
        text.substring(end, wrappedEnd) == after) {
      final selected = text.substring(start, end);
      controller.value = TextEditingValue(
        text: text.replaceRange(wrappedStart, wrappedEnd, selected),
        selection: TextSelection(
          baseOffset: wrappedStart,
          extentOffset: wrappedStart + selected.length,
        ),
      );
      return;
    }

    final selected = start == end ? placeholder : text.substring(start, end);
    controller.value = TextEditingValue(
      text: text.replaceRange(start, end, '$before$selected$after'),
      selection: TextSelection(
        baseOffset: start + before.length,
        extentOffset: start + before.length + selected.length,
      ),
    );
  }

  void _toggleLineMarker(String marker) {
    final controller = _body.value;
    final text = controller.text;
    final selection = _clampSelection(controller.selection, text.length);
    final caret = selection.start;
    final lineStart = caret == 0 ? -1 : text.lastIndexOf('\n', caret - 1);
    final offset = lineStart < 0 ? 0 : lineStart + 1;
    if (text.startsWith(marker, offset)) {
      int adjustedOffset(int value) {
        if (value <= offset) return value;
        return math.max(offset, value - marker.length);
      }

      controller.value = TextEditingValue(
        text: text.replaceRange(offset, offset + marker.length, ''),
        selection: TextSelection(
          baseOffset: adjustedOffset(selection.baseOffset),
          extentOffset: adjustedOffset(selection.extentOffset),
          affinity: selection.affinity,
          isDirectional: selection.isDirectional,
        ),
      );
      return;
    }
    controller.value = TextEditingValue(
      text: text.replaceRange(offset, offset, marker),
      selection: TextSelection(
        baseOffset: selection.baseOffset + marker.length,
        extentOffset: selection.extentOffset + marker.length,
        affinity: selection.affinity,
        isDirectional: selection.isDirectional,
      ),
    );
  }
}

class _EditorCanvas extends StatelessWidget {
  const _EditorCanvas({
    required this.title,
    required this.body,
    required this.titleFocus,
    required this.bodyFocus,
    required this.titleUndo,
    required this.bodyUndo,
    required this.bodyScrollController,
    required this.bottomScrollClearance,
    super.key,
  });
  final TextEditingController title;
  final TextEditingController body;
  final FocusNode titleFocus;
  final FocusNode bodyFocus;
  final UndoHistoryController titleUndo;
  final UndoHistoryController bodyUndo;
  final ScrollController bodyScrollController;
  final ValueNotifier<double> bottomScrollClearance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final bodyStyle = theme.textTheme.bodyLarge?.copyWith(height: 1.7);
    const bodyContentPadding = EdgeInsets.fromLTRB(20, 16, 20, 24);
    final scaledBodyFontSize = MediaQuery.textScalerOf(
      context,
    ).scale(bodyStyle?.fontSize ?? 16.0);
    final bodyLineHeight = math.max(
      1.0,
      scaledBodyFontSize * (bodyStyle?.height ?? 1.7),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        key: const ValueKey('editor-writing-surface'),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.92),
          image: inkMode ? null : moyuePaperGrain(theme.colorScheme.surface),
        ),
        child: Column(
          children: [
            TextField(
              controller: title,
              focusNode: titleFocus,
              undoController: titleUndo,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => bodyFocus.requestFocus(),
              textCapitalization: TextCapitalization.sentences,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              decoration: InputDecoration(
                hintText: l10n.draftTitle,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 13),
              ),
            ),
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
            ),
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('editor-body-scroll'),
                controller: bodyScrollController,
                physics: inkMode
                    ? const ClampingScrollPhysics()
                    : const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                slivers: [
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final minBodyHeight = math.max(
                        240.0,
                        constraints.viewportMainAxisExtent,
                      );
                      final availableTextHeight = math.max(
                        bodyLineHeight,
                        minBodyHeight - bodyContentPadding.vertical,
                      );
                      final minLines = math.max(
                        1,
                        (availableTextHeight / bodyLineHeight).ceil(),
                      );
                      return SliverToBoxAdapter(
                        child: TextField(
                          key: const ValueKey('editor-body-min-height'),
                          controller: body,
                          focusNode: bodyFocus,
                          undoController: bodyUndo,
                          maxLines: null,
                          minLines: minLines,
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          textAlignVertical: TextAlignVertical.top,
                          keyboardType: TextInputType.multiline,
                          textCapitalization: TextCapitalization.sentences,
                          scrollPadding: const EdgeInsets.fromLTRB(
                            20,
                            24,
                            20,
                            96,
                          ),
                          style: bodyStyle,
                          decoration: InputDecoration(
                            hintText: l10n.startWriting,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            // 保持固定的内边距，不再在 InputDecorator 外部叠加
                            // 键盘高度裁剪视口，彻底消除键盘升降时的空白遮罩层。
                            contentPadding: bodyContentPadding,
                          ),
                        ),
                      );
                    },
                  ),
                  SliverToBoxAdapter(
                    child: ValueListenableBuilder<double>(
                      valueListenable: bottomScrollClearance,
                      builder: (_, clearance, _) => SizedBox(height: clearance),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewCanvas extends StatelessWidget {
  const _PreviewCanvas({
    required this.body,
    required this.document,
    required this.imageCache,
    super.key,
  });
  final String body;
  final ReadingDocument? document;
  final ReaderImageSessionCache imageCache;

  @override
  Widget build(BuildContext context) {
    final palette = moyueMarkdownPaletteOf(context);
    return MoyuePaperSurface(
      color: palette.surface,
      child: Markdown(
        data: body,
        selectable: true,
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 36),
        builders: {'pre': buildMoyueCodeBlockBuilder(context)},
        imageBuilder: (uri, title, alt) {
          final current = document;
          if (current == null) return const SizedBox.shrink();
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: StableReaderImage(
              cacheKey: 'editor:${current.id}:${uri.toString()}',
              sessionCache: imageCache,
              loader: () => MoyueStorageService.instance.readLinkedResource(
                current,
                uri.toString(),
              ),
              semanticLabel: alt,
              onTapImage: (payload) => unawaited(
                ImageLightbox.show(
                  context,
                  payload.bytes,
                  sourceRect: payload.sourceRect,
                  intrinsicSize: payload.intrinsicSize,
                  sourceBorderRadius: BorderRadius.circular(12),
                  previewCacheWidth: payload.previewCacheWidth,
                ),
              ),
            ),
          );
        },
        styleSheet: buildMoyueMarkdownStyleSheet(context),
      ),
    );
  }
}

enum _MarkdownFormat { heading, bold, italic, quote, list, link, code }

/// Only this small boundary sees animated insets. Its child and inherited data
/// stay identical throughout an IME transition; rotation/accessibility still flow.
class _KeyboardStableViewport extends StatelessWidget {
  const _KeyboardStableViewport({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        viewInsets: EdgeInsets.zero,
        padding: media.viewPadding,
      ),
      child: child,
    );
  }
}

class _EditorKeyboardDock extends StatefulWidget {
  const _EditorKeyboardDock({
    required this.enabled,
    required this.titleFocus,
    required this.bodyFocus,
    required this.bodyScrollClearance,
    required this.rawKeyboardInset,
    required this.onKeyboardSettledOpen,
    required this.onFormat,
    required this.onInsertImage,
    required this.onHideKeyboard,
    required this.importingImage,
  });

  final bool enabled;
  final FocusNode titleFocus;
  final FocusNode bodyFocus;
  final ValueNotifier<double> bodyScrollClearance;
  final ValueNotifier<double> rawKeyboardInset;
  final ValueChanged<double> onKeyboardSettledOpen;
  final ValueChanged<_MarkdownFormat> onFormat;
  final VoidCallback onInsertImage;
  final VoidCallback onHideKeyboard;
  final bool importingImage;

  @override
  State<_EditorKeyboardDock> createState() => _EditorKeyboardDockState();
}

class _EditorKeyboardDockState extends State<_EditorKeyboardDock> {
  static const double _toolbarScrollReserve = 72;

  EditorKeyboardController? _keyboard;
  double _lastSettledInset = 0;
  bool _dismissingWithKeyboard = false;

  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  bool get _dockActive =>
      widget.enabled && (_isDesktop || widget.bodyFocus.hasFocus);

  @override
  void initState() {
    super.initState();
    widget.titleFocus.addListener(_focusChanged);
    widget.bodyFocus.addListener(_focusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.of(context);
    if (_keyboard?.view == view) return;
    _keyboard?.dispose();
    _keyboard = EditorKeyboardController(view)..addListener(_keyboardChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncExternalNotifiers();
    });
  }

  @override
  void didUpdateWidget(covariant _EditorKeyboardDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.titleFocus != widget.titleFocus) {
      oldWidget.titleFocus.removeListener(_focusChanged);
      widget.titleFocus.addListener(_focusChanged);
    }
    if (oldWidget.bodyFocus != widget.bodyFocus) {
      oldWidget.bodyFocus.removeListener(_focusChanged);
      widget.bodyFocus.addListener(_focusChanged);
    }
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.bodyFocus != widget.bodyFocus ||
        oldWidget.titleFocus != widget.titleFocus) {
      if (!widget.enabled) {
        _dismissingWithKeyboard = false;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncExternalNotifiers();
      });
    }
  }

  void _focusChanged() {
    if (!mounted) return;
    final liveInset = _keyboard?.liveInset ?? 0;
    if (widget.bodyFocus.hasFocus) {
      _dismissingWithKeyboard = false;
    } else if (widget.titleFocus.hasFocus || !widget.enabled) {
      _dismissingWithKeyboard = false;
    } else if (liveInset > 0) {
      // 用户点击“收起键盘”失去焦点时，让工具栏贴合键盘一起下滑淡出。
      _dismissingWithKeyboard = true;
    }
    _syncExternalNotifiers();
    setState(() {});
  }

  void _keyboardChanged() {
    if (!mounted) return;
    final keyboard = _keyboard!;
    if (keyboard.liveInset <= 0 && !keyboard.animating) {
      _dismissingWithKeyboard = false;
    }
    final previousSettled = _lastSettledInset;
    final settled = keyboard.settledInset;
    final settledJustGrew =
        !keyboard.animating && settled > 0 && settled > previousSettled;
    if (!keyboard.animating) {
      _lastSettledInset = settled;
    }
    _syncExternalNotifiers();
    if (settledJustGrew && widget.enabled && widget.bodyFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onKeyboardSettledOpen(settled);
      });
    }
    setState(() {});
  }

  void _syncExternalNotifiers() {
    final keyboard = _keyboard;
    if (keyboard == null) return;
    final live = keyboard.liveInset;
    final settled = keyboard.settledInset;
    if (widget.rawKeyboardInset.value != live) {
      widget.rawKeyboardInset.value = live;
    }
    final nextClearance = !widget.enabled
        ? 0.0
        : settled > 0
        ? settled + _toolbarScrollReserve
        : _dockActive
        ? _toolbarScrollReserve
        : 0.0;
    if (widget.bodyScrollClearance.value != nextClearance) {
      widget.bodyScrollClearance.value = nextClearance;
    }
  }

  @override
  void dispose() {
    _keyboard?.dispose();
    widget.titleFocus.removeListener(_focusChanged);
    widget.bodyFocus.removeListener(_focusChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = _keyboard;
    if (keyboard == null || !widget.enabled) {
      return const SizedBox.shrink();
    }
    final liveInset = keyboard.liveInset;
    final active = _dockActive;
    final dismissing =
        !active &&
        _dismissingWithKeyboard &&
        !widget.titleFocus.hasFocus &&
        liveInset > 0;
    if (!active && !dismissing) {
      return const SizedBox.shrink();
    }

    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottom = math.max(safeBottom + 12, liveInset + 10);
    final bar = _FormatBar(
      onFormat: widget.onFormat,
      onInsertImage: widget.onInsertImage,
      onHideKeyboard: liveInset > 0 ? widget.onHideKeyboard : null,
      importingImage: widget.importingImage,
    );

    Widget content = KeyedSubtree(
      key: const ValueKey('keyboard-format-dock'),
      child: bar,
    );
    if (dismissing) {
      final fade = (liveInset / 72.0).clamp(0.0, 1.0);
      content = IgnorePointer(
        child: MoyueMotion.isInkModeOf(context)
            ? content
            : Opacity(opacity: fade, child: content),
      );
    }

    return Positioned(
      left: 12,
      right: 12,
      bottom: bottom,
      child: content,
    );
  }
}

class _FormatBar extends StatelessWidget {
  const _FormatBar({
    required this.onFormat,
    required this.onInsertImage,
    required this.onHideKeyboard,
    required this.importingImage,
  });
  final ValueChanged<_MarkdownFormat> onFormat;
  final VoidCallback onInsertImage;
  final VoidCallback? onHideKeyboard;
  final bool importingImage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inkMode = MoyueMotion.isInkModeOf(context);
    if (inkMode) {
      final colors = Theme.of(context).colorScheme;
      final actions = <Widget>[
        _inkButton(Icons.title_rounded, l10n.heading, () {
          onFormat(_MarkdownFormat.heading);
        }),
        _inkButton(Icons.format_bold_rounded, l10n.bold, () {
          onFormat(_MarkdownFormat.bold);
        }),
        _inkButton(Icons.format_italic_rounded, l10n.italic, () {
          onFormat(_MarkdownFormat.italic);
        }),
        _inkButton(Icons.format_quote_rounded, l10n.quote, () {
          onFormat(_MarkdownFormat.quote);
        }),
        _inkButton(Icons.format_list_bulleted_rounded, l10n.list, () {
          onFormat(_MarkdownFormat.list);
        }),
        _inkButton(Icons.link_rounded, l10n.link, () {
          onFormat(_MarkdownFormat.link);
        }),
        _inkButton(Icons.code_rounded, l10n.code, () {
          onFormat(_MarkdownFormat.code);
        }),
        IconButton(
          icon: importingImage
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.image_outlined, size: 20),
          tooltip: l10n.image,
          onPressed: importingImage ? null : onInsertImage,
          visualDensity: VisualDensity.compact,
        ),
        if (onHideKeyboard != null)
          _inkButton(
            Icons.keyboard_hide_rounded,
            l10n.hideKeyboard,
            onHideKeyboard!,
          ),
      ];
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            key: const ValueKey('ink-editor-format-bar'),
            color: colors.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
              side: BorderSide(color: colors.onSurface, width: 1),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
          ),
        ),
      );
    }

    final colors = Theme.of(context).colorScheme;
    final glassSettings = moyueGlassSettings(
      context,
    ).copyWith(shadowElevation: 0, shadow: const []);
    final glassItems = <Widget>[
      _glassItem(
        Icons.title_rounded,
        l10n.heading,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.heading),
      ),
      _glassItem(
        Icons.format_bold_rounded,
        l10n.bold,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.bold),
      ),
      _glassItem(
        Icons.format_italic_rounded,
        l10n.italic,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.italic),
      ),
      _glassItem(
        Icons.format_quote_rounded,
        l10n.quote,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.quote),
      ),
      _glassItem(
        Icons.format_list_bulleted_rounded,
        l10n.list,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.list),
      ),
      _glassItem(
        Icons.link_rounded,
        l10n.link,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.link),
      ),
      _glassItem(
        Icons.code_rounded,
        l10n.code,
        colors.onSurface,
        () => onFormat(_MarkdownFormat.code),
      ),
      _FormatBarGlassAction(
        icon: importingImage
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.image_outlined),
        label: l10n.image,
        color: colors.onSurface,
        enabled: !importingImage,
        onTap: onInsertImage,
      ),
      if (onHideKeyboard != null)
        _glassItem(
          Icons.keyboard_hide_rounded,
          l10n.hideKeyboard,
          colors.onSurface,
          onHideKeyboard!,
        ),
    ];

    // 将 premium 玻璃容器放在 SingleChildScrollView 外部固定渲染，
    // 仅让内部图标行横向滚动，避免滚动视口裁剪破坏背景折射与模糊。
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: GlassContainer(
          key: const ValueKey('editor-glass-format-bar'),
          height: 46,
          useOwnLayer: true,
          quality: GlassQuality.premium,
          platformViewBackdrop: false,
          settings: glassSettings,
          shape: const LiquidRoundedSuperellipse(borderRadius: 23),
          padding: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            child: SingleChildScrollView(
              key: const ValueKey('editor-format-bar-scroll'),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: glassItems),
            ),
          ),
        ),
      ),
    );
  }

  Widget _inkButton(IconData icon, String tooltip, VoidCallback onPressed) =>
      IconButton(
        icon: Icon(icon, size: 20),
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
      );

  Widget _glassItem(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap,
  ) => _FormatBarGlassAction(
    icon: Icon(icon),
    label: label,
    color: color,
    onTap: onTap,
  );
}

class _FormatBarGlassAction extends StatefulWidget {
  const _FormatBarGlassAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.enabled = true,
  });

  final Widget icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool enabled;

  @override
  State<_FormatBarGlassAction> createState() => _FormatBarGlassActionState();
}

class _FormatBarGlassActionState extends State<_FormatBarGlassAction> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor = !widget.enabled
        ? widget.color.withValues(alpha: 0.38)
        : _pressed
        ? widget.color.withValues(alpha: 0.52)
        : widget.color;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          onTapDown: widget.enabled ? (_) => _setPressed(true) : null,
          onTapUp: widget.enabled ? (_) => _setPressed(false) : null,
          onTapCancel: widget.enabled ? () => _setPressed(false) : null,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Center(
              child: IconTheme(
                data: IconThemeData(size: 22, color: effectiveColor),
                child: widget.icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
