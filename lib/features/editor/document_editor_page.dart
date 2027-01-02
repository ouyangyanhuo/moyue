import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        PipelineOwner,
        RenderBox,
        RenderParagraph,
        RenderProxyBox,
        TransformLayer;
import 'package:markdown/markdown.dart' as md;

import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/markdown/markdown_math.dart';
import 'package:moyue_application/widgets/reader/document_media_bindings.dart';
import 'editor_intelligence.dart';
import 'live_markdown.dart';
import 'markdown_preview.dart';
import 'package:moyue_application/core/markdown/markdown_chunker.dart';

import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, compute, kIsWeb, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/navigation/moyue_route_registry.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_glass_surface.dart';
import 'package:moyue_application/widgets/moyue_prism_popup_menu.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_guide_overlay.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/rename_document_dialog.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';
import 'package:moyue_application/widgets/document_content_loader.dart';

import 'editor_keyboard_controller.dart';

part 'editor_tools.dart';

Route<ReadingDocument?> documentEditorRoute(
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
          kind: DocumentKind.fromStorage(value['kind']),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            value['updatedAt']! as int,
          ),
          filePath: value['filePath'] as String?,
          folderId: value['folderId'] as String?,
          relativePath: value['relativePath'] as String?,
          logicalPath: value['logicalPath'] as String?,
          bookEncoding: value['bookEncoding'] as String?,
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
        ? DocumentEditorPage(
            document: document,
            targetFolder: targetFolder,
            targetLogicalDirectory: targetLogicalDirectory,
          )
        : DocumentContentLoader(
            document: document,
            builder: (loaded) => DocumentEditorPage(document: loaded),
          ),
  );
}

Map<String, Object?>? markdownEditorArguments(
  ReadingDocument? document, {
  LibraryFolder? targetFolder,
  String targetLogicalDirectory = '',
}) => moyueMarkdownEditorArguments(
  document,
  targetFolder: targetFolder,
  targetLogicalDirectory: targetLogicalDirectory,
);

class DocumentEditorPage extends StatefulWidget {
  const DocumentEditorPage({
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
  State<DocumentEditorPage> createState() => _DocumentEditorPageState();
}

enum _EditorSaveFailure { encoding, conflict, other }

class _DocumentEditorPageState extends State<DocumentEditorPage>
    with RestorationMixin, WidgetsBindingObserver {
  late final RestorableTextEditingController _title;
  late final RestorableTextEditingController _body;
  late LiveMarkdownController _editor;
  final _caret = RestorableInt(-1);
  final _draftMeta = RestorableStringN(null);
  Timer? _titleTimer;
  List<String> _titles = const [];
  String? _sample;
  final RestorableInt _mode = RestorableInt(0);
  final RestorableBool _dirty = RestorableBool(false);
  final _savingState = ValueNotifier(false);
  bool get _saving => _savingState.value;
  final _characters = ValueNotifier(0);
  Timer? _countTimer;
  int _countGeneration = 0;
  bool _listenersAttached = false;
  Timer? _autosaveTimer;
  String _lastTitleText = '';
  String _lastBodyText = '';
  Completer<void>? _saveCompletion;
  bool _exitRequested = false;
  bool _pendingExitConflict = false;
  MoyueStorageService get _storage =>
      widget.storage ?? MoyueStorageService.instance;
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _bodyFocus = FocusNode();
  final UndoHistoryController _titleUndo = UndoHistoryController();
  final UndoHistoryController _bodyUndo = UndoHistoryController();
  bool _lastEditedTitle = false;
  final ScrollController _bodyScrollController = ScrollController();
  final ScrollController _previewScrollController = ScrollController();
  bool _syncingSplitScroll = false;
  final ValueNotifier<double> _bodyScrollClearance = ValueNotifier(0);
  final ValueNotifier<double> _rawKeyboardInset = ValueNotifier(0);
  ReadingDocument? _currentDocument;
  bool get _isTxt =>
      (_currentDocument?.kind ?? widget.document?.kind) == DocumentKind.txt;
  String _txtEncoding = TxtEncodingOption.utf8Name;
  bool _txtBodyEdited = false;
  bool _applyingEncodingReload = false;
  final GlobalKey _topActionsGuideKey = GlobalKey();
  final GlobalKey _formatBarGuideKey = GlobalKey();
  final GlobalKey<MoyuePrismPopupSourceState> _moreButtonKey =
      GlobalKey<MoyuePrismPopupSourceState>();
  bool _showEditorGuide = false;
  bool _showGuideFormatDock = false;
  bool _editorGuideChecked = false;
  bool _importingImage = false;
  String? _editorMessage;
  _EditorSaveFailure? _saveFailure;
  Timer? _editorMessageTimer;
  final ReaderImageSessionCache _previewImageCache = ReaderImageSessionCache();

  @override
  String? get restorationId =>
      'markdown_editor_${widget.document?.id.hashCode ?? 'new'}';

  String _saveStatus(BuildContext context) {
    final l10n = context.l10n;
    if (_saving) return l10n.saving;
    return switch (_saveFailure) {
      _EditorSaveFailure.encoding => l10n.editorEncodingLossStatus,
      _EditorSaveFailure.conflict => l10n.editorConflictStatus,
      _EditorSaveFailure.other => l10n.editorSaveFailed,
      null => _dirty.value ? l10n.draftQueued : l10n.autoSaved,
    };
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentDocument = widget.document;
    _txtEncoding =
        widget.document?.bookEncoding?.trim().isNotEmpty == true
        ? widget.document!.bookEncoding!.trim().toLowerCase()
        : TxtEncodingOption.utf8Name;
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
      : _editor.history;

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    if (_listenersAttached) {
      _title.value.removeListener(_changed);
      _body.value.removeListener(_changed);
      _editor.dispose();
    }
    registerForRestoration(_caret, 'bodyCaret');
    registerForRestoration(_draftMeta, 'draftMeta');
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
    if (_caret.value >= 0) {
      _body.value.selection = TextSelection.collapsed(
        offset: math.min(_caret.value, _body.value.text.length),
      );
    } else if (_body.value.text.length >= 16000) {
      _body.value.selection = const TextSelection.collapsed(offset: 0);
    }
    if (_draftMeta.value != null) {
      final m = jsonDecode(_draftMeta.value!) as Map<String, dynamic>;
      _currentDocument = ReadingDocument(
        id: m['id'],
        title: m['title'],
        content: _body.value.text,
        contentLoaded: !_dirty.value,
        kind: DocumentKind.fromStorage(m['kind']),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(m['updatedAt']),
        filePath: m['filePath'],
        folderId: m['folderId'],
        relativePath: m['relativePath'],
        logicalPath: m['logicalPath'],
        bookEncoding: m['bookEncoding'] as String?,
      );
      if (_currentDocument?.bookEncoding?.trim().isNotEmpty == true) {
        _txtEncoding = _currentDocument!.bookEncoding!.trim().toLowerCase();
      }
    }
    if (_isTxt) {
      _mode.value = 0;
      // A restored draft must never be re-decoded over unsaved input.
      _txtBodyEdited = _dirty.value;
    }
    _editor = LiveMarkdownController(
      _body.value,
      live:
          !_isTxt &&
          DisplayPreferencesScope.maybeOf(context)?.markdownEditorMode !=
              MarkdownEditorMode.source,
      embed: _embed,
    );
    if (!_isTxt) {
      _editor.onFence = (range) {
        final snapshot = _body.value.text;
        scheduleMicrotask(() {
          if (mounted && snapshot == _body.value.text) {
            unawaited(_insert(MdStyle.fence, range: range));
          }
        });
      };
      _editor.onStructuredPaste = _offerConversion;
    }
    _lastTitleText = _title.value.text;
    _lastBodyText = _body.value.text;
    _updateCount(_body.value.text, initial: true);
    _title.value.addListener(_changed);
    _body.value.addListener(_changed);
    _listenersAttached = true;
    if (_dirty.value) _scheduleSave();
    _scheduleTitle();
    if (!_isTxt && !_editorGuideChecked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_maybeShowEditorGuide());
      });
    }
  }

  Future<void> _maybeShowEditorGuide() async {
    if (_editorGuideChecked || _isTxt || !mounted) return;
    _editorGuideChecked = true;
    final shouldShow = await MoyueGuidePreferences.shouldShowEditorGuide();
    if (!shouldShow || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isTxt || _mode.value != 0) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _showEditorGuide = true;
        _showGuideFormatDock = true;
      });
    });
  }

  void _startDismissEditorGuide() {
    if (!_showGuideFormatDock) return;
    setState(() => _showGuideFormatDock = false);
  }

  void _dismissEditorGuide() {
    if (!_showEditorGuide) return;
    setState(() {
      _showEditorGuide = false;
      _showGuideFormatDock = false;
    });
    unawaited(MoyueGuidePreferences.markEditorGuideSeen());
  }

  RRect? _resolveEditorAnchorSpot(GlobalKey key) {
    final ancestor = context.findRenderObject();
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final rect =
        (box.localToGlobal(Offset.zero, ancestor: ancestor) & box.size).inflate(
          5,
        );
    final inkMode = context.isInkMode;
    return RRect.fromRectAndRadius(
      rect,
      Radius.circular(inkMode ? 6 : rect.height / 2),
    );
  }

  String get _effectiveTitle {
    final manual = _title.value.text.trim();
    if (manual.isNotEmpty) return manual;
    final raw = _body.value.text;
    final sample = titleSample(raw);
    if (widget.document != null) return widget.document!.title;
    if (_sample == sample && _titles.isNotEmpty) return _titles.first;
    final date = (_currentDocument?.updatedAt ?? DateTime.now())
        .toIso8601String()
        .split('T')
        .first;
    final fallback =
        '${sample.contains("![") || _importingImage ? context.l10n.imageNote : context.l10n.noteFallback} $date';
    return quickTitle(sample, fallback);
  }

  void _scheduleTitle() {
    _titleTimer?.cancel();
    if (_title.value.text.trim().isNotEmpty || _body.value.text.isEmpty) return;
    _titleTimer = Timer(const Duration(milliseconds: 1500), () async {
      final sample = titleSample(_body.value.text);
      if (sample == _sample) return;
      final titles = await compute(suggestTitles, sample);
      if (!mounted ||
          _exitRequested ||
          _title.value.text.trim().isNotEmpty ||
          titleSample(_body.value.text) != sample) {
        return;
      }
      setState(() {
        _sample = sample;
        _titles = titles;
        if (widget.document == null &&
            _currentDocument?.title != _effectiveTitle &&
            titles.isNotEmpty) {
          _dirty.value = true;
          _scheduleSave();
        }
      });
    });
  }

  static final _nonBlank = RegExp(r'[^\s\u200B-\u200D\uFEFF]');
  bool _isEffectivelyEmpty(String value) => !_nonBlank.hasMatch(value);

  static int _countCharacters(String value) => value.characters.length;

  void _updateCount(String text, {bool initial = false}) {
    _countTimer?.cancel();
    final generation = ++_countGeneration;
    if (text.length < 2048) {
      _characters.value = _countCharacters(text);
      return;
    }
    _countTimer = Timer(
      initial ? Duration.zero : const Duration(milliseconds: 220),
      () async {
        final count = await compute(
          _countCharacters,
          text,
          debugLabel: 'Editor character count',
        );
        if (mounted && generation == _countGeneration) {
          _characters.value = count;
        }
      },
    );
  }

  void _changed() {
    if (_body.value.selection.isValid) {
      _caret.value = _body.value.selection.extentOffset;
    }
    if (_applyingEncodingReload) return;
    final title = _title.value.text;
    final body = _body.value.text;
    if (title == _lastTitleText && body == _lastBodyText) return;
    if (body != _lastBodyText && _isTxt) {
      _txtBodyEdited = true;
    }
    if (_isEffectivelyEmpty(title) && body.isEmpty) {
      _sample = null;
      _titles = const [];
    }
    _lastTitleText = title;
    if (body != _lastBodyText) _updateCount(body);
    _lastBodyText = body;
    _scheduleTitle();
    final isBlankNewDraft =
        widget.document == null &&
        _isEffectivelyEmpty(title) &&
        _isEffectivelyEmpty(body);
    if (isBlankNewDraft) {
      _autosaveTimer?.cancel();
      if (_dirty.value && mounted) _dirty.value = false;
      return;
    }
    if (!_dirty.value && mounted) _dirty.value = true;
    _scheduleSave();
  }

  void _scheduleSave() {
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
      _editor.commitComposition();
      unawaited(_persist(popAfter: false));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autosaveTimer?.cancel();
    _editorMessageTimer?.cancel();
    _titleTimer?.cancel();
    _editor.dispose();
    _draftMeta.dispose();
    _caret.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    _titleUndo.dispose();
    _bodyUndo.dispose();
    _bodyScrollController.dispose();
    _previewScrollController.dispose();
    _bodyScrollClearance.dispose();
    _rawKeyboardInset.dispose();
    _previewImageCache.clear();
    _title.value.removeListener(_changed);
    _body.value.removeListener(_changed);
    _title.dispose();
    _body.dispose();
    _mode.dispose();
    _countTimer?.cancel();
    _savingState.dispose();
    _characters.dispose();
    _dirty.dispose();
    super.dispose();
  }

  bool _handleSplitScroll(
    ScrollNotification notification, {
    required bool fromEditor,
  }) {
    if (_syncingSplitScroll ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical ||
        notification is! ScrollUpdateNotification) {
      return false;
    }
    final target = fromEditor
        ? _previewScrollController
        : _bodyScrollController;
    if (!target.hasClients) return false;
    final src = notification.metrics;
    final dst = target.position;
    final srcExtent = src.maxScrollExtent - src.minScrollExtent;
    final dstExtent = dst.maxScrollExtent - dst.minScrollExtent;
    if (srcExtent <= 0 || dstExtent <= 0) return false;
    final fraction = ((src.pixels - src.minScrollExtent) / srcExtent).clamp(
      0.0,
      1.0,
    );
    final targetPixels = dst.minScrollExtent + fraction * dstExtent;
    if ((dst.pixels - targetPixels).abs() < 0.5) return false;
    _syncingSplitScroll = true;
    try {
      target.jumpTo(targetPixels);
    } finally {
      _syncingSplitScroll = false;
    }
    return false;
  }

  void _syncPreviewToEditorOnce() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_bodyScrollController.hasClients ||
          !_previewScrollController.hasClients) {
        return;
      }
      final src = _bodyScrollController.position;
      final dst = _previewScrollController.position;
      final srcExtent = src.maxScrollExtent - src.minScrollExtent;
      final dstExtent = dst.maxScrollExtent - dst.minScrollExtent;
      if (srcExtent <= 0 || dstExtent <= 0) return;
      final fraction = ((src.pixels - src.minScrollExtent) / srcExtent).clamp(
        0.0,
        1.0,
      );
      _syncingSplitScroll = true;
      try {
        _previewScrollController.jumpTo(
          dst.minScrollExtent + fraction * dstExtent,
        );
      } finally {
        _syncingSplitScroll = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // A modal may have covered the editor while an exit save was running.
    // Wait for this route to be current before asking about the draft.
    if (_pendingExitConflict && ModalRoute.isCurrentOf(context) == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _pendingExitConflict &&
            ModalRoute.isCurrentOf(context) == true) {
          _pendingExitConflict = false;
          unawaited(_showExitConflict());
        }
      });
    }
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final layout = MoyueLayoutMetrics.of(context);
    final prefLive =
        !_isTxt &&
        DisplayPreferencesScope.maybeOf(context)?.markdownEditorMode !=
            MarkdownEditorMode.source;
    final canSplitPreview = !_isTxt && layout.supportsDualPane;
    final isSplitPreview = canSplitPreview && _mode.value == 1;
    final editorWritable = _mode.value == 0 || isSplitPreview;
    final desiredLive = prefLive && !isSplitPreview;
    if (_listenersAttached && _editor.live != desiredLive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_listenersAttached) return;
        final currentPrefLive =
            !_isTxt &&
            DisplayPreferencesScope.maybeOf(context)?.markdownEditorMode !=
                MarkdownEditorMode.source;
        final currentSplit =
            !_isTxt && MoyueLayoutMetrics.of(context).supportsDualPane && _mode.value == 1;
        final nextLive = currentPrefLive && !currentSplit;
        if (_editor.live != nextLive) {
          _editor.setLive(nextLive);
        }
      });
    }
    final singleColumnHorizontalInset = isSplitPreview
        ? 0.0
        : math.max(
            0.0,
            MoyueLayoutMetrics.centeredHorizontalInset(
                  viewportWidth: layout.width,
                  maxWidth: layout.readingMaxWidth,
                  minInset: 20.0,
                ) -
                20.0,
          );
    final splitOuterHorizontalInset =
        isSplitPreview && !layout.hasVerticalHinge
            ? MoyueLayoutMetrics.centeredHorizontalInset(
                viewportWidth: layout.width,
                maxWidth: 1360.0,
                minInset: 0.0,
              )
            : 0.0;
    final chromeHorizontalInset = isSplitPreview
        ? splitOuterHorizontalInset
        : singleColumnHorizontalInset;
    return _KeyboardStableViewport(
      child: PopScope<ReadingDocument?>(
        // 拦截系统返回：与「保存」一致，先落盘、再清理、最后退出，
        // 保证磁盘正文始终包含已插入的图片链接，避免清理误删。
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_showEditorGuide) {
            _dismissEditorGuide();
            return;
          }
          unawaited(_exitWithSave());
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          extendBody: true,
          backgroundColor: Colors.transparent,
          body: Stack(
            key: const ValueKey('editor-chrome-backdrop-group'),
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: Stack(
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
                          padding: EdgeInsets.fromLTRB(
                            22 + chromeHorizontalInset,
                            8,
                            22 + chromeHorizontalInset,
                            10,
                          ),
                          child: ListenableBuilder(
                            listenable: Listenable.merge([
                              _dirty,
                              _savingState,
                            ]),
                            builder: (context, _) => Row(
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
                                          _saveStatus(context),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: _saveFailure != null && !_saving
                                                    ? theme.colorScheme.error
                                                    : theme
                                                          .colorScheme
                                                          .onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                      if (_saveFailure != null && !_saving) ...[
                                        const SizedBox(width: 4),
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            minimumSize: Size.zero,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          onPressed: () => unawaited(
                                            _persist(
                                              popAfter: false,
                                              force: true,
                                            ),
                                          ),
                                          child: Text(l10n.retryOperation),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (_isTxt) ...[
                                  Text(
                                    TxtEncodingOption.labelOf(
                                      _txtEncoding,
                                      chinese:
                                          Localizations.localeOf(
                                            context,
                                          ).languageCode ==
                                          'zh',
                                    ),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                ValueListenableBuilder<int>(
                                  valueListenable: _characters,
                                  builder: (_, count, child) => Text(
                                    l10n.characterCount(count),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: Builder(
                            builder: (context) {
                              final inkMode = context.isInkMode;
                              final reduced = moyueReduceMotionOf(context);
                              final toPreview = _mode.value == 1;
                              final editorCanvas = _EditorCanvas(
                                key: const ValueKey('edit'),
                                title: _title.value,
                                body: _editor,
                                plainText: _isTxt,
                                titleHint: _titles.firstOrNull,
                                onSuggest: _chooseTitle,
                                menu: _selectionMenu,
                                onTapBody: _isTxt ? (_) {} : _tapBody,
                                onPaste: _paste,
                                titleFocus: _titleFocus,
                                bodyFocus: _bodyFocus,
                                titleUndo: _titleUndo,
                                bodyUndo: _bodyUndo,
                                bodyScrollController: _bodyScrollController,
                                bottomScrollClearance: _bodyScrollClearance,
                              );
                              if (isSplitPreview) {
                                final colors = theme.colorScheme;
                                return Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: splitOuterHorizontalInset,
                                  ),
                                  child: Row(
                                    key: const ValueKey('editor-split-view'),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: NotificationListener<
                                          ScrollNotification
                                        >(
                                          onNotification: (n) =>
                                              _handleSplitScroll(
                                                n,
                                                fromEditor: true,
                                              ),
                                          child: editorCanvas,
                                        ),
                                      ),
                                      if (layout.hasVerticalHinge)
                                        SizedBox(width: layout.centerSeamGap)
                                      else
                                        VerticalDivider(
                                          width: 1,
                                          thickness: 0.8,
                                          color: colors.outlineVariant
                                              .withValues(alpha: 0.7),
                                        ),
                                      Expanded(
                                        child: NotificationListener<
                                          ScrollNotification
                                        >(
                                          onNotification: (n) =>
                                              _handleSplitScroll(
                                                n,
                                                fromEditor: false,
                                              ),
                                          child: EditorMarkdownPreview(
                                            source: _body.value,
                                            builder: (context, chunks) =>
                                                _PreviewCanvas(
                                                  key: const ValueKey(
                                                    'split-preview',
                                                  ),
                                                  body: chunks.source,
                                                  chunks: chunks,
                                                  document: _currentDocument,
                                                  imageCache:
                                                      _previewImageCache,
                                                  controller:
                                                      _previewScrollController,
                                                  bottomPadding: 88,
                                                ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }
                              return Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: singleColumnHorizontalInset,
                                ),
                                child: AnimatedSwitcher(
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
                                        ValueKey(
                                          toPreview ? 'preview' : 'edit',
                                        );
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
                                  child: _mode.value == 0 || _isTxt
                                      ? editorCanvas
                                      : _PreviewCanvas(
                                          key: const ValueKey('preview'),
                                          body: _body.value.text,
                                          document: _currentDocument,
                                          imageCache: _previewImageCache,
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
                ),
              ),
              Positioned.fill(
                child: Stack(
                  children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: RepaintBoundary(
                      child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12 + chromeHorizontalInset,
                          8,
                          12 + chromeHorizontalInset,
                          0,
                        ),
                        child: SizedBox(
                          height: 44,
                          child: Builder(
                            builder: (context) {
                              final leftHanded =
                                  DisplayPreferencesScope.isLeftHandedOf(
                                    context,
                                  );
                              return prism.LiquidGlassGroup(
                                child: MoyueGlassStrip(
                                  experimentOnly: true,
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
                                    ),
                                  ),
                                  Align(
                                    alignment: leftHanded
                                        ? Alignment.centerLeft
                                        : Alignment.centerRight,
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        left: leftHanded ? 52 : 0,
                                      ),
                                      child: KeyedSubtree(
                                        key: _topActionsGuideKey,
                                  child: ListenableBuilder(
                                  listenable: Listenable.merge([
                                    _titleFocus,
                                    _bodyFocus,
                                    _titleUndo,
                                    _editor.history,
                                    _savingState,
                                  ]),
                                  builder: (context, _) {
                                    final undo = _activeUndo;
                                    final enabled = editorWritable;
                                    return MoyueGlassActionGroup(
                                      key: const ValueKey(
                                        'editor-top-actions-pill',
                                      ),
                                      height: 44,
                                      itemWidth: 40,
                                      iconSize: 21,
                                      horizontalPadding: 4,
                                      useOwnLayer: true,
                                      actions: [
                                        MoyueGlassGroupAction(
                                          icon: const Icon(
                                            Icons.undo_rounded,
                                            size: 21,
                                          ),
                                          onPressed:
                                              enabled && undo.value.canUndo
                                              ? (undo == _titleUndo
                                                    ? undo.undo
                                                    : () => _editor.undo())
                                              : null,
                                          semanticLabel: l10n.undo,
                                        ),
                                        MoyueGlassGroupAction(
                                          icon: const Icon(
                                            Icons.redo_rounded,
                                            size: 21,
                                          ),
                                          onPressed:
                                              enabled && undo.value.canRedo
                                              ? (undo == _titleUndo
                                                    ? undo.redo
                                                    : () => _editor.undo(
                                                        redo: true,
                                                      ))
                                              : null,
                                          semanticLabel: l10n.redo,
                                        ),
                                        if (_isTxt)
                                          MoyueGlassGroupAction(
                                            icon: const Icon(
                                              Icons.abc_rounded,
                                              size: 22,
                                            ),
                                            onPressed: _exitRequested
                                                ? null
                                                : _showEncodingSheet,
                                            semanticLabel: l10n.editorEncoding,
                                          )
                                        else ...[
                                          MoyueGlassGroupAction(
                                            key: _moreButtonKey,
                                            icon: const Icon(
                                              Icons.more_horiz_rounded,
                                              size: 22,
                                            ),
                                            onPressed: _more,
                                            semanticLabel: l10n.editorMore,
                                          ),
                                          MoyueGlassGroupAction(
                                            icon: AnimatedSwitcher(
                                              duration:
                                                  MoyueMotion.isInkModeOf(
                                                    context,
                                                  )
                                                  ? Duration.zero
                                                  : moyueReduceMotionOf(context)
                                                  ? MoyueMotion.reducedFade
                                                  : MoyueMotion.duration(
                                                      context,
                                                      const Duration(
                                                        milliseconds: 280,
                                                      ),
                                                    ),
                                              switchInCurve:
                                                  MoyueMotion.continuityCurve,
                                              transitionBuilder:
                                                  (child, animation) =>
                                                      moyueReduceMotionOf(
                                                        context,
                                                      )
                                                      ? FadeTransition(
                                                          opacity: animation,
                                                          child: child,
                                                        )
                                                      : FadeTransition(
                                                          opacity: animation,
                                                          child:
                                                              ScaleTransition(
                                                                scale:
                                                                    Tween<
                                                                      double
                                                                    >(
                                                                      begin:
                                                                          0.72,
                                                                      end: 1.0,
                                                                    ).animate(
                                                                      animation,
                                                                    ),
                                                                child: child,
                                                              ),
                                                        ),
                                              child: Icon(
                                                _mode.value == 0
                                                    ? Icons.visibility_outlined
                                                    : isSplitPreview
                                                    ? Icons.visibility_rounded
                                                    : Icons.edit_outlined,
                                                key: ValueKey(
                                                  '${_mode.value}-$isSplitPreview',
                                                ),
                                                size: 20,
                                                color: isSplitPreview
                                                    ? theme.colorScheme.primary
                                                    : null,
                                              ),
                                            ),
                                            onPressed: () {
                                              final nextMode = _mode.value == 0
                                                  ? 1
                                                  : 0;
                                              final willSplit =
                                                  canSplitPreview &&
                                                  nextMode == 1;
                                              if (nextMode == 1 && !willSplit) {
                                                _editor.commitComposition();
                                                FocusManager
                                                    .instance
                                                    .primaryFocus
                                                    ?.unfocus();
                                              }
                                              final nextLive =
                                                  prefLive && !willSplit;
                                              if (_editor.live != nextLive) {
                                                _editor.setLive(nextLive);
                                              }
                                              setState(() {
                                                _mode.value = nextMode;
                                              });
                                              if (willSplit) {
                                                _syncPreviewToEditorOnce();
                                              }
                                            },
                                            semanticLabel: _mode.value == 0
                                                ? l10n.preview
                                                : l10n.continueEditing,
                                          ),
                                        ],
                                        MoyueGlassGroupAction(
                                          icon: _saving
                                              ? const SizedBox.square(
                                                  dimension: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                )
                                              : const Icon(
                                                  Icons.check_rounded,
                                                  size: 21,
                                                ),
                                          onPressed: _saving ? null : _save,
                                          semanticLabel: l10n.save,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                ),
                                ),
                              ),
                            ],
                          ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    ),
                  ),
                  _EditorKeyboardDock(
                    editor: _editor,
                    enabled: editorWritable,
                    showToolbar: !_isTxt,
                    forceShowForGuide: _showGuideFormatDock,
                    formatBarKey: _formatBarGuideKey,
                    splitLeftPane: isSplitPreview,
                    splitOuterHorizontalInset: splitOuterHorizontalInset,
                    centerSeamGap: layout.hasVerticalHinge
                        ? layout.centerSeamGap
                        : 0.0,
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
                  if (_editorMessage != null)
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _rawKeyboardInset,
                          builder: (context, keyboardInset, _) {
                            final dockAboveKeyboard =
                                !_isTxt &&
                                keyboardInset > 0 &&
                                _mode.value == 0 &&
                                _bodyFocus.hasFocus;
                            final safeBottom = MediaQuery.paddingOf(
                              context,
                            ).bottom;
                            final bottomInset = keyboardInset > 0
                                ? keyboardInset + (dockAboveKeyboard ? 76 : 20)
                                : safeBottom +
                                      (_mode.value == 0 &&
                                              _bodyScrollClearance.value > 0
                                          ? 76
                                          : 20);
                            return MoyueTransientMessageOverlay(
                              message: _editorMessage,
                              bottomInset: bottomInset,
                              onDismiss: _dismissMessage,
                            );
                          },
                        ),
                      ),
                    ),
                  if (_showEditorGuide)
                    Positioned.fill(
                      child: MoyueEditorGuideOverlay(
                        resolveTopActionsRect: () =>
                            _resolveEditorAnchorSpot(_topActionsGuideKey),
                        resolveFormatBarRect: () =>
                            _resolveEditorAnchorSpot(_formatBarGuideKey),
                        onDismissStart: _startDismissEditorGuide,
                        onDismiss: _dismissEditorGuide,
                      ),
                    ),
                ],
              ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showWriting() => setState(() => _mode.value = 0);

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
    final selection = _editor.selection;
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
    final duration = context.isInkMode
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
    if (_exitRequested || _pendingExitConflict || route?.isCurrent != true) {
      return;
    }
    _exitRequested = true;
    _editor.commitComposition();
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await _persist(popAfter: true);
    } finally {
      // A covered editor is still active and must allow a retry on return.
      // Keep the latch only for a route already popping.
      if (mounted && route!.isActive) _exitRequested = false;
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

  Future<void> _insertImage({
    Uint8List? pasted,
    String? name,
    String? caption,
  }) async {
    if (_importingImage) return;
    final insertionSelection = _normalizedBodySelection();
    setState(() => _importingImage = true);
    try {
      final file = pasted == null
          ? await FilePicker.pickFile(type: FileType.image)
          : null;
      if (!mounted) return;
      if (file == null && pasted == null) return;
      final fileName = name ?? file?.name ?? 'clipboard.png';
      final bytes = pasted ?? await file!.readAsBytes();
      if (!mounted) return;
      final maxRawBytes = ImageCompressionService.instance.preset.enabled
          ? 25 * 1024 * 1024
          : 8 * 1024 * 1024;
      if (bytes.length > maxRawBytes) {
        _message(context.l10n.editorImageTooLarge);
        return;
      }
      var document = _currentDocument;
      if (document == null ||
          document.relativePath == null ||
          document.folderId == null) {
        // 旧版根目录文档（无 folderId）也要进入新索引存储。
        // 即使正文没有改动，插图操作也会强制完成这次迁移。
        await _persist(popAfter: false, force: true, allowEmpty: true);
        if (!mounted) return;
        document = _currentDocument;
      }
      if (document == null ||
          document.relativePath == null ||
          document.folderId == null) {
        _message(context.l10n.imageImportFailed);
        return;
      }
      final link = await _storage.saveDocumentImage(
        document: document,
        fileName: fileName,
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
        caption ?? (selectedText.isEmpty ? fileName : selectedText),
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

  Future<void> _persist({
    required bool popAfter,
    bool force = false,
    bool allowEmpty = false,
  }) async {
    _autosaveTimer?.cancel();
    if (_saving) {
      await _saveCompletion?.future;
      if (mounted) {
        await _persist(
          popAfter: popAfter,
          force: force,
          allowEmpty: allowEmpty,
        );
      }
      return;
    }
    final manual = _title.value.text.trim();
    final contentSnapshot = _body.value.text;
    // 新建文稿若最终标题与正文均为空（即使中途触发过 900ms 自动保存，
    // 或是输入后删空/仅剩空白字符），退出时直接清理临时草稿并返回，
    // 不再拦住用户要求填写标题，也不在书库留下空文件。
    if (!allowEmpty &&
        widget.document == null &&
        _isEffectivelyEmpty(manual) &&
        _isEffectivelyEmpty(contentSnapshot)) {
      if (_dirty.value && mounted) {
        _dirty.value = false;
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
    if (popAfter &&
        manual.isEmpty &&
        widget.document == null &&
        _sample != titleSample(contentSnapshot)) {
      _sample = titleSample(contentSnapshot);
      _titles = suggestTitles(_sample!);
      if (_titles.isNotEmpty && _currentDocument?.title != _titles.first) {
        _dirty.value = true;
      }
    }
    final title = _effectiveTitle;
    if (!_dirty.value && !force) {
      if (popAfter && mounted && ModalRoute.of(context)?.isCurrent == true) {
        if (!_isTxt) {
          unawaited(_cleanupImages(pendingContent: contentSnapshot));
        }
        Navigator.pop(context, _currentDocument);
      }
      return;
    }
    final titleSnapshot = _title.value.text;
    final completion = Completer<void>();
    _saveCompletion = completion;
    if (mounted) _savingState.value = true;
    var saved = false;
    try {
      final document =
          !_isTxt && _currentDocument == null && widget.targetFolder != null
          ? await _storage.createMarkdownInFolder(
              folder: widget.targetFolder!,
              title: title,
              content: contentSnapshot,
              logicalDirectory: widget.targetLogicalDirectory,
            )
          : await _storage.saveDocument(
              title: title,
              content: contentSnapshot,
              kind: _isTxt ? DocumentKind.txt : DocumentKind.markdown,
              existingDocument: _currentDocument,
              encoding: _isTxt ? _txtEncoding : null,
            );
      _currentDocument = document;
      if (_isTxt && document.bookEncoding?.trim().isNotEmpty == true) {
        _txtEncoding = document.bookEncoding!.trim().toLowerCase();
      }
      if (_isTxt && contentSnapshot == _body.value.text) {
        _txtBodyEdited = false;
      }
      saved = true;
      unawaited(
        RssArticleCacheService.instance.unlinkByDocumentId(document.id),
      );
      if (mounted) {
        _draftMeta.value = jsonEncode(
          markdownEditorArguments(document.metadata),
        );
        _saveFailure = null;
        _pendingExitConflict = false;
        if (_editorMessage == context.l10n.editorSaveFailed ||
            _editorMessage == context.l10n.editorEncodingLoss ||
            _editorMessage == context.l10n.editorConflict) {
          _dismissMessage();
        }
        // A save may finish after the user has typed more text. Never mark
        // those newer edits as saved or clear their scheduled autosave.
        _dirty.value =
            title != _effectiveTitle ||
            titleSnapshot != _title.value.text ||
            contentSnapshot != _body.value.text;
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Save document', error, stack);
      if (error is TxtEncodingException) {
        _saveFailure = _EditorSaveFailure.encoding;
        if (mounted) _message(context.l10n.editorEncodingLoss);
      } else if (error is DocumentSaveConflict) {
        _saveFailure = _EditorSaveFailure.conflict;
        if (mounted && popAfter) {
          setState(() => _pendingExitConflict = true);
        } else if (mounted) {
          _message(context.l10n.editorConflict);
        }
      } else {
        _saveFailure = _EditorSaveFailure.other;
        if (popAfter && mounted) _message(context.l10n.editorSaveFailed);
      }
    } finally {
      if (mounted) _savingState.value = false;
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

  Future<void> _showExitConflict() async {
    final l10n = context.l10n;
    final discard = await showMoyueDialog<bool>(
      context: context,
      builder: (dialogContext) => moyueAlertDialog(
        title: Text(l10n.editorConflict),
        content: Text(l10n.editorConflictBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.continueEditing),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.editorDiscardChanges),
          ),
        ],
      ),
    );
    if (discard == true && mounted && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  void _refreshUi([VoidCallback? fn]) {
    if (mounted) setState(fn ?? () {});
  }

  void _applyFormat(MdStyle format) {
    _bodyFocus.requestFocus();
    if (format == MdStyle.heading) {
      _editor.cycleHeading();
    } else if (const {
      MdStyle.image,
      MdStyle.link,
      MdStyle.math,
      MdStyle.table,
      MdStyle.fence,
      MdStyle.rule,
    }.contains(format)) {
      unawaited(_insert(format));
    } else {
      _editor.toggle(format);
    }
  }
}

class _EditorCanvas extends StatelessWidget {
  const _EditorCanvas({
    required this.title,
    required this.titleHint,
    required this.onSuggest,
    required this.menu,
    required this.onTapBody,
    required this.onPaste,
    required this.body,
    required this.titleFocus,
    required this.bodyFocus,
    required this.titleUndo,
    required this.bodyUndo,
    required this.bodyScrollController,
    required this.bottomScrollClearance,
    this.plainText = false,
    super.key,
  });
  final TextEditingController title;
  final LiveMarkdownController body;
  final bool plainText;
  final String? titleHint;
  final VoidCallback onSuggest, onPaste;
  final EditableTextContextMenuBuilder menu;
  final ValueChanged<Offset> onTapBody;
  final FocusNode titleFocus;
  final FocusNode bodyFocus;
  final UndoHistoryController titleUndo;
  final UndoHistoryController bodyUndo;
  final ScrollController bodyScrollController;
  final ValueNotifier<double> bottomScrollClearance;

  KeyEventResult _onBodyKey(FocusNode _, KeyEvent event) {
    if (plainText) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter) ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    // Leave Enter to the IME while its candidate window is open.
    return body.insertStructuredNewline()
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final inkMode = context.isInkMode;
    final bodyStyle = theme.textTheme.bodyLarge?.copyWith(
      height: 1.7,
      leadingDistribution: TextLeadingDistribution.even,
    );
    const bodyContentPadding = EdgeInsets.fromLTRB(20, 16, 20, 24);
    final scaledBodyFontSize = MediaQuery.textScalerOf(context)
        .scale(bodyStyle?.fontSize ?? 16.0);
    final bodyLineHeight = math.max(
      1.0,
      scaledBodyFontSize * (bodyStyle?.height ?? 1.7),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        key: const ValueKey('editor-writing-surface'),
        decoration: BoxDecoration(
          color: inkMode ? theme.colorScheme.surface : Colors.transparent,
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
                hintText: titleHint ?? l10n.optionalTitle,
                hintMaxLines: 1,
                suffixIcon: plainText
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.auto_awesome_outlined, size: 19),
                        tooltip: l10n.suggestTitle,
                        onPressed: onSuggest,
                      ),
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
              child: ValueListenableBuilder<int>(
                valueListenable: body.window,
                builder: (context, _, child) {
                  final index = body.index;
                  Widget section(int first, int count) => SliverList.builder(
                    itemCount: count,
                    itemBuilder: (ctx, i) {
                      final part = first + i;
                      final textKey = GlobalKey();
                      final chunkText = body.chunk(part);
                      final p = plainText
                          ? null
                          : EditProjection(chunkText, body.cache);
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Builder(
                          builder: (ctx) => GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (tap) {
                              final box = textKey.currentContext
                                  ?.findRenderObject();
                              final offset = box is RenderParagraph
                                  ? box
                                        .getPositionForOffset(
                                          box.globalToLocal(tap.globalPosition),
                                        )
                                        .offset
                                  : 0;
                              body.activate(part, offset);
                              bodyFocus.requestFocus();
                            },
                            child: plainText
                                ? Text(chunkText, key: textKey, style: bodyStyle)
                                : Text.rich(
                                    p!.span(
                                      ctx,
                                      bodyStyle,
                                      (r, s) => body.embed(ctx, r, s),
                                    ),
                                    key: textKey,
                                    style: bodyStyle,
                                  ),
                          ),
                        ),
                      );
                    },
                  );
                  return CustomScrollView(
                    key: const ValueKey('editor-body-scroll'),
                    restorationId: 'body_scroll',
                    controller: bodyScrollController,
                    physics: inkMode
                        ? const ClampingScrollPhysics()
                        : const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                    slivers: [
                      section(0, index),
                      Builder(
                        builder: (context) {
                          final viewportHeight = MediaQuery.sizeOf(
                            context,
                          ).height;
                          final topPadding = MediaQuery.paddingOf(context).top;
                          final minBodyHeight = math.max(
                            240.0,
                            viewportHeight - topPadding - 180.0,
                          );
                          final availableTextHeight = math.max(
                            bodyLineHeight,
                            minBodyHeight - bodyContentPadding.vertical,
                          );
                          final minLines = math.max(
                            1,
                            (availableTextHeight / bodyLineHeight).ceil(),
                          );
                          Offset? down;
                          return SliverToBoxAdapter(
                            child: CallbackShortcuts(
                              bindings: {
                                for (final ctrl in [true, false]) ...{
                                  SingleActivator(
                                    LogicalKeyboardKey.keyZ,
                                    control: ctrl,
                                    meta: !ctrl,
                                  ): () =>
                                      body.undo(),
                                  SingleActivator(
                                    LogicalKeyboardKey.keyZ,
                                    control: ctrl,
                                    meta: !ctrl,
                                    shift: true,
                                  ): () =>
                                      body.undo(redo: true),
                                  SingleActivator(
                                    LogicalKeyboardKey.keyA,
                                    control: ctrl,
                                    meta: !ctrl,
                                  ): body.selectDocument,
                                  SingleActivator(
                                    LogicalKeyboardKey.keyV,
                                    control: ctrl,
                                    meta: !ctrl,
                                  ): onPaste,
                                  SingleActivator(
                                    LogicalKeyboardKey.keyB,
                                    control: ctrl,
                                    meta: !ctrl,
                                  ): () =>
                                      body.toggle(MdStyle.bold),
                                  SingleActivator(
                                    LogicalKeyboardKey.keyI,
                                    control: ctrl,
                                    meta: !ctrl,
                                  ): () =>
                                      body.toggle(MdStyle.italic),
                                },
                              },
                              child: Listener(
                                onPointerDown: (e) => down = e.position,
                                onPointerUp: (e) {
                                  if (down != null &&
                                      (e.position - down!).distance < 8) {
                                    onTapBody(e.position);
                                  }
                                },
                                child: Focus(
                                  canRequestFocus: false,
                                  onKeyEvent: _onBodyKey,
                                  child: TextField(
                                    contextMenuBuilder: menu,
                                    key: const ValueKey(
                                      'editor-body-min-height',
                                    ),
                                    controller: body,
                                    focusNode: bodyFocus,
                                    undoController: bodyUndo,
                                    maxLines: null,
                                    minLines: body.count == 1 ? minLines : 1,
                                    scrollPhysics:
                                        const NeverScrollableScrollPhysics(),
                                    textAlignVertical: TextAlignVertical.top,
                                    keyboardType: TextInputType.multiline,
                                    textInputAction: TextInputAction.newline,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    scrollPadding: const EdgeInsets.fromLTRB(
                                      20,
                                      24,
                                      20,
                                      96,
                                    ),
                                    style: bodyStyle,
                                    // The base line height is a minimum. Inline blocks
                                    // and large headings must expand their own line.
                                    selectionHeightStyle: body.live
                                        ? BoxHeightStyle.tight
                                        : null,
                                    strutStyle: body.live
                                        ? const StrutStyle(
                                            forceStrutHeight: false,
                                          )
                                        : null,
                                    decoration: InputDecoration(
                                      hintText: l10n.startWriting,
                                      filled: false,
                                      floatingLabelBehavior:
                                          FloatingLabelBehavior.never,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      // 保持固定的内边距，不再在 InputDecorator 外部叠加
                                      // 键盘高度裁剪视口，彻底消除键盘升降时的空白遮罩层。
                                      contentPadding: body.count == 1
                                          ? bodyContentPadding
                                          : const EdgeInsets.symmetric(
                                              horizontal: 20,
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      section(index + 1, body.count - index - 1),
                      SliverToBoxAdapter(
                        child: ValueListenableBuilder<double>(
                          valueListenable: bottomScrollClearance,
                          builder: (_, clearance, _) =>
                              SizedBox(height: clearance),
                        ),
                      ),
                    ],
                  );
                },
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
    this.chunks,
    required this.document,
    required this.imageCache,
    this.controller,
    this.bottomPadding = 36,
    super.key,
  });
  final String body;
  final MarkdownChunkDocument? chunks;
  final ReadingDocument? document;
  final ReaderImageSessionCache imageCache;
  final ScrollController? controller;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final media = DocumentMediaBindings.forDocument(document);
    final padding = EdgeInsets.fromLTRB(24, 12, 24, bottomPadding);
    final sheet = buildMoyueMarkdownStyleSheet(context);
    final inline = <md.InlineSyntax>[
      MediaInlineSyntax(),
      ...buildMoyueMarkdownInlineSyntaxes(),
    ];
    final blocks = <md.BlockSyntax>[
      MediaBlockSyntax(),
      ...buildMoyueMarkdownBlockSyntaxes(),
    ];
    void link(String text, String? href, String title) =>
        media.openLink(context, Uri.tryParse(href ?? ''), title: text);
    Map<String, MarkdownElementBuilder> builders() => {
      ...media.builders,
      'pre': buildMoyueCodeBlockBuilder(context),
      ...buildMoyueMarkdownMathBuilders(),
    };
    Widget image(Uri uri, String? title, String? alt) {
      final player = media.fromUri(uri, alt ?? title);
      if (player != null) return player;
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
    }

    final parts = chunks?.chunks;
    final preview = parts == null || parts.length < 2
        ? Markdown(
            controller: controller,
            data: body,
            selectable: true,
            padding: padding,
            inlineSyntaxes: inline,
            blockSyntaxes: blocks,
            onTapLink: link,
            builders: builders(),
            imageBuilder: image,
            styleSheet: sheet,
          )
        : ListView.builder(
            controller: controller,
            padding: padding,
            itemCount: parts.length,
            itemBuilder: (context, i) => Padding(
              padding: EdgeInsets.only(
                bottom: i == parts.length - 1 ? 0 : sheet.blockSpacing ?? 16,
              ),
              child: MarkdownBody(
                data: parts[i].renderText,
                // Match the full-width layout of the single Markdown view.
                fitContent: false,
                selectable: true,
                inlineSyntaxes: inline,
                blockSyntaxes: blocks,
                onTapLink: link,
                builders: builders(),
                imageBuilder: image,
                styleSheet: sheet,
              ),
            ),
          );
    // The editor already paints the shared backdrop behind both canvases.
    if (usesAdaptiveReaderPaper(context)) return preview;
    return MoyuePaperSurface(
      color: moyueMarkdownPaletteOf(context).surface,
      child: preview,
    );
  }
}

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
    required this.editor,
    required this.onFormat,
    required this.onInsertImage,
    required this.onHideKeyboard,
    required this.importingImage,
    this.showToolbar = true,
    this.forceShowForGuide = false,
    this.formatBarKey,
    this.splitLeftPane = false,
    this.splitOuterHorizontalInset = 0.0,
    this.centerSeamGap = 0.0,
  });

  final bool enabled;
  final bool showToolbar;
  final bool forceShowForGuide;
  final Key? formatBarKey;
  final bool splitLeftPane;
  final double splitOuterHorizontalInset;
  final double centerSeamGap;
  final FocusNode titleFocus;
  final FocusNode bodyFocus;
  final ValueNotifier<double> bodyScrollClearance;
  final ValueNotifier<double> rawKeyboardInset;
  final ValueChanged<double> onKeyboardSettledOpen;
  final LiveMarkdownController editor;
  final ValueChanged<MdStyle> onFormat;
  final VoidCallback onInsertImage;
  final VoidCallback onHideKeyboard;
  final bool importingImage;

  @override
  State<_EditorKeyboardDock> createState() => _EditorKeyboardDockState();
}

class _EditorKeyboardDockState extends State<_EditorKeyboardDock>
    with SingleTickerProviderStateMixin {
  static const double _toolbarScrollReserve = 72;

  EditorKeyboardController? _keyboard;
  double _lastSettledInset = 0;
  double _formatBarScrollOffset = 0;
  bool _hasInset = false;
  bool _keyboardAnimating = false;
  bool _dismissingWithKeyboard = false;
  bool _retiringFromGuide = false;
  late final AnimationController _guideExit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  )..addStatusListener(_onGuideExitStatus);

  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  bool get _dockActive =>
      widget.enabled &&
      (_isDesktop || widget.bodyFocus.hasFocus || widget.forceShowForGuide);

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
    if (oldWidget.forceShowForGuide &&
        !widget.forceShowForGuide &&
        !_dockActive) {
      if (context.isInkMode) {
        _retiringFromGuide = false;
      } else {
        _retiringFromGuide = true;
        _guideExit.duration = moyueReduceMotionOf(context)
            ? MoyueMotion.reducedFade
            : const Duration(milliseconds: 280);
        _guideExit.forward(from: 0);
      }
    } else if (_dockActive && _retiringFromGuide) {
      _retiringFromGuide = false;
      _guideExit.stop();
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
    final hasInset = keyboard.liveInset > 0;
    final animating = keyboard.animating;
    if (_hasInset != hasInset || _keyboardAnimating != animating) {
      _hasInset = hasInset;
      _keyboardAnimating = animating;
      setState(() {});
    }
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
        : !widget.showToolbar
        ? (settled > 0 ? settled + 16.0 : 0.0)
        : settled > 0
        ? settled + _toolbarScrollReserve
        : _dockActive
        ? _toolbarScrollReserve
        : 0.0;
    if (widget.bodyScrollClearance.value != nextClearance) {
      widget.bodyScrollClearance.value = nextClearance;
    }
  }

  void _onGuideExitStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && _retiringFromGuide) {
      setState(() => _retiringFromGuide = false);
    }
  }

  @override
  void dispose() {
    _guideExit.removeStatusListener(_onGuideExitStatus);
    _guideExit.dispose();
    _keyboard?.dispose();
    widget.titleFocus.removeListener(_focusChanged);
    widget.bodyFocus.removeListener(_focusChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = _keyboard;
    if (keyboard == null || !widget.enabled || !widget.showToolbar) {
      return const SizedBox.shrink();
    }
    final liveInset = keyboard.liveInset;
    final active = _dockActive;
    final dismissing =
        !active &&
        _dismissingWithKeyboard &&
        !widget.titleFocus.hasFocus &&
        liveInset > 0;
    if (!active && !dismissing && !_retiringFromGuide) {
      return const SizedBox.shrink();
    }

    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final dockContent = ListenableBuilder(
      listenable: Listenable.merge([
        widget.editor.active,
        widget.editor.activeHeadingLevel,
        widget.editor.canOutdentList,
      ]),
      builder: (context, _) {
        final styles = widget.editor.active.value;
        final inList =
            active &&
            styles.any(
              const {MdStyle.list, MdStyle.ordered, MdStyle.task}.contains,
            );
        return Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _ListIndentFloatingPill(
                    visible: inList,
                    canOutdent: widget.editor.canOutdentList.value,
                    onOutdent: () => widget.onFormat(MdStyle.outdent),
                    onIndent: () => widget.onFormat(MdStyle.indent),
                  ),
                ),
                KeyedSubtree(
                  key: widget.formatBarKey,
                  child: _FormatBar(
                    editor: widget.editor,
                    onFormat: widget.onFormat,
                    onInsertImage: widget.onInsertImage,
                    onHideKeyboard: liveInset > 0
                        ? widget.onHideKeyboard
                        : null,
                    importingImage: widget.importingImage,
                    initialScrollOffset: _formatBarScrollOffset,
                    onScrollOffsetChanged: (offset) =>
                        _formatBarScrollOffset = offset,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    final baseBottom = safeBottom + 12;
    final holdCorridor = _keyboardAnimating || dismissing;
    final verticalHoldMargin = holdCorridor
        ? EdgeInsets.symmetric(
            vertical: math.max(420.0, MediaQuery.sizeOf(context).height * 0.55),
          )
        : EdgeInsets.zero;

    final heldDock = MoyueGlassMotionHold(
      margin: verticalHoldMargin,
      child: KeyedSubtree(
        key: const ValueKey('keyboard-format-dock'),
        child: dockContent,
      ),
    );
    final Widget dockVisual;
    if (_retiringFromGuide) {
      dockVisual = IgnorePointer(
        child: FadeTransition(
          opacity: Tween<double>(begin: 1.0, end: 0.0).animate(
            CurvedAnimation(
              parent: _guideExit,
              curve: Curves.easeOutCubic,
            ),
          ),
          child: heldDock,
        ),
      );
    } else if (dismissing) {
      dockVisual = IgnorePointer(
        child: context.isInkMode
            ? heldDock
            : prism.LiquidGlassFade(
                opacity: _InsetFadeAnimation(widget.rawKeyboardInset),
                child: heldDock,
              ),
      );
    } else {
      dockVisual = heldDock;
    }

    final double dockLeftPadding;
    final double dockRightPadding;
    if (widget.splitLeftPane) {
      final viewportWidth = MediaQuery.sizeOf(context).width;
      final seam = widget.centerSeamGap > 0 ? widget.centerSeamGap : 1.0;
      final usableWidth = math.max(
        1.0,
        viewportWidth - widget.splitOuterHorizontalInset * 2 - seam,
      );
      final leftPaneWidth = usableWidth / 2;
      dockLeftPadding = widget.splitOuterHorizontalInset + 12.0;
      dockRightPadding = math.max(
        12.0,
        viewportWidth -
            widget.splitOuterHorizontalInset -
            leftPaneWidth +
            12.0,
      );
    } else {
      dockLeftPadding = 12.0;
      dockRightPadding = 12.0;
    }

    // 直接在 RenderObject 绘制层监听 rawKeyboardInset 推送 TransformLayer，
    // 不触发 setState，彻底避免 Scaffold 的 LayoutBuilder 在键盘动画期间逐帧重排并重绘背景；
    // 外层使用 Positioned.fill 确保工具栏上移后仍完整落在命中测试区域内。
    return Positioned.fill(
      child: RepaintBoundary(
        child: _KeyboardLiftTransform(
          inset: widget.rawKeyboardInset,
          baseBottom: baseBottom,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                dockLeftPadding,
                0,
                dockRightPadding,
                baseBottom,
              ),
              child: dockVisual,
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyboardLiftTransform extends SingleChildRenderObjectWidget {
  const _KeyboardLiftTransform({
    required this.inset,
    required this.baseBottom,
    required super.child,
  });

  final ValueListenable<double> inset;
  final double baseBottom;

  @override
  _RenderKeyboardLiftTransform createRenderObject(BuildContext context) {
    return _RenderKeyboardLiftTransform(inset, baseBottom);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderKeyboardLiftTransform renderObject,
  ) {
    renderObject
      ..inset = inset
      ..baseBottom = baseBottom;
  }
}

class _RenderKeyboardLiftTransform extends RenderProxyBox {
  _RenderKeyboardLiftTransform(this._inset, this._baseBottom);

  ValueListenable<double> _inset;
  double _baseBottom;

  set inset(ValueListenable<double> value) {
    if (identical(_inset, value)) return;
    if (attached) _inset.removeListener(_onInsetChanged);
    _inset = value;
    if (attached) _inset.addListener(_onInsetChanged);
    markNeedsPaint();
  }

  set baseBottom(double value) {
    if (_baseBottom == value) return;
    _baseBottom = value;
    markNeedsPaint();
  }

  double get _lift {
    final targetBottom = math.max(_baseBottom, _inset.value + 10.0);
    return targetBottom - _baseBottom;
  }

  void _onInsetChanged() {
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _inset.addListener(_onInsetChanged);
  }

  @override
  void detach() {
    _inset.removeListener(_onInsetChanged);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) {
      layer = null;
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      Matrix4.translationValues(0.0, -_lift, 0.0),
      super.paint,
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0.0, -_lift, 0.0, 1.0);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintOffset(
      offset: Offset(0.0, -_lift),
      position: position,
      hitTest: (BoxHitTestResult result, Offset transformed) =>
          super.hitTestChildren(result, position: transformed),
    );
  }
}

class _InsetFadeAnimation extends Animation<double>
    with
        AnimationLazyListenerMixin,
        AnimationLocalListenersMixin,
        AnimationLocalStatusListenersMixin {
  _InsetFadeAnimation(this._inset);

  final ValueListenable<double> _inset;

  @override
  void didStartListening() {
    _inset.addListener(notifyListeners);
  }

  @override
  void didStopListening() {
    _inset.removeListener(notifyListeners);
  }

  @override
  AnimationStatus get status =>
      value <= 0 ? AnimationStatus.dismissed : AnimationStatus.forward;

  @override
  double get value => (_inset.value / 72.0).clamp(0.0, 1.0);
}

class _ListIndentFloatingPill extends StatelessWidget {
  const _ListIndentFloatingPill({
    required this.visible,
    required this.canOutdent,
    required this.onOutdent,
    required this.onIndent,
  });

  final bool visible;
  final bool canOutdent;
  final VoidCallback onOutdent;
  final VoidCallback onIndent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    final isZh = context.isChinese;
    final outdentLabel = isZh ? '左移' : l10n.editorOutdent;
    final indentLabel = isZh ? '右移' : l10n.editorIndent;

    if (!visible && (inkMode || reduced)) {
      return const SizedBox.shrink();
    }

    final pillRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ListIndentPillButton(
          icon: Icons.format_indent_decrease_rounded,
          label: outdentLabel,
          semanticLabel: l10n.editorOutdent,
          color: colors.onSurface,
          enabled: canOutdent,
          inkMode: inkMode,
          onTap: onOutdent,
        ),
        Container(
          width: inkMode ? 0.8 : 0.7,
          height: 16,
          margin: inkMode
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 2),
          color: colors.onSurface.withValues(alpha: inkMode ? 0.28 : 0.14),
        ),
        _ListIndentPillButton(
          icon: Icons.format_indent_increase_rounded,
          label: indentLabel,
          semanticLabel: l10n.editorIndent,
          color: colors.onSurface,
          enabled: true,
          inkMode: inkMode,
          onTap: onIndent,
        ),
      ],
    );

    final pill = MoyueGlassSurface(
      key: ValueKey(
        inkMode
            ? 'ink-editor-list-indent-pill'
            : 'editor-glass-list-indent-pill',
      ),
      height: 40,
      inkMode: inkMode,
      inkBorderRadius: 4,
      inkBorderWidth: 1,
      fallbackWidth: 156,
      child: inkMode
          ? pillRow
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: pillRow,
            ),
    );

    final content = visible
        ? Padding(
            key: const ValueKey('list-indent-pill-visible'),
            padding: const EdgeInsets.only(bottom: 10),
            child: pill,
          )
        : const SizedBox.shrink(key: ValueKey('list-indent-pill-hidden'));
    if (inkMode || reduced) return content;

    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomLeft,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.14),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: content,
        ),
      ),
    );
  }
}

class _ListIndentPillButton extends StatefulWidget {
  const _ListIndentPillButton({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.color,
    required this.enabled,
    required this.inkMode,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final Color color;
  final bool enabled;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  State<_ListIndentPillButton> createState() => _ListIndentPillButtonState();
}

class _ListIndentPillButtonState extends State<_ListIndentPillButton> {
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
    final fg = widget.enabled
        ? widget.color
        : widget.color.withValues(alpha: 0.34);

    if (widget.inkMode) {
      return Semantics(
        button: true,
        enabled: widget.enabled,
        label: widget.semanticLabel,
        child: InkWell(
          onTap: widget.enabled ? widget.onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 17, color: fg),
                const SizedBox(width: 5),
                Text(
                  widget.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: Tooltip(
        message: widget.semanticLabel,
        excludeFromSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          onTapDown: widget.enabled ? (_) => _setPressed(true) : null,
          onTapUp: widget.enabled ? (_) => _setPressed(false) : null,
          onTapCancel: widget.enabled ? () => _setPressed(false) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: AnimatedContainer(
              duration: Duration(milliseconds: reduced ? 60 : 140),
              curve: Curves.easeOutCubic,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: _pressed
                    ? (isDark
                          ? Colors.white.withValues(alpha: 0.22)
                          : Colors.white.withValues(alpha: 0.56))
                    : Colors.transparent,
                border: _pressed
                    ? Border.all(
                        color: Colors.white.withValues(
                          alpha: isDark ? 0.34 : 0.74,
                        ),
                        width: 0.85,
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
                    Icon(widget.icon, size: 17, color: fg),
                    const SizedBox(width: 5),
                    Text(
                      widget.label,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: 12.5,
                        color: fg,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FormatBar extends StatefulWidget {
  const _FormatBar({
    required this.editor,
    required this.onFormat,
    required this.onInsertImage,
    required this.onHideKeyboard,
    required this.importingImage,
    required this.initialScrollOffset,
    required this.onScrollOffsetChanged,
  });
  final LiveMarkdownController editor;
  final ValueChanged<MdStyle> onFormat;
  final VoidCallback onInsertImage;
  final VoidCallback? onHideKeyboard;
  final bool importingImage;
  final double initialScrollOffset;
  final ValueChanged<double> onScrollOffsetChanged;

  @override
  State<_FormatBar> createState() => _FormatBarState();
}

class _FormatBarState extends State<_FormatBar> {
  static bool _playedPeekHint = false;

  late final ScrollController _scrollController = ScrollController(
    initialScrollOffset: widget.initialScrollOffset,
  )..addListener(_handleScroll);
  bool _showLeftFade = false;
  bool _showRightFade = false;
  bool _userScrolled = false;
  bool _runningPeekHint = false;
  Timer? _peekStartTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncFadeEdges();
      _maybeSchedulePeekHint();
    });
  }

  @override
  void dispose() {
    _peekStartTimer?.cancel();
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!mounted || !_scrollController.hasClients) return;
    if (!_runningPeekHint) {
      widget.onScrollOffsetChanged(_scrollController.offset);
    }
    _syncFadeEdges();
  }

  void _syncFadeEdges() {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final nextLeft = pos.pixels > 3.0;
    final nextRight = (pos.maxScrollExtent - pos.pixels) > 3.0;
    if (nextLeft != _showLeftFade || nextRight != _showRightFade) {
      setState(() {
        _showLeftFade = nextLeft;
        _showRightFade = nextRight;
      });
    }
  }

  void _maybeSchedulePeekHint() {
    if (_playedPeekHint || widget.initialScrollOffset > 0 || !mounted) return;
    if (moyueReduceMotionOf(context)) {
      return;
    }
    if (!_scrollController.hasClients ||
        _scrollController.position.maxScrollExtent < 24) {
      return;
    }
    _playedPeekHint = true;
    _peekStartTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || _userScrolled || !_scrollController.hasClients) return;
      final target = math.min(24.0, _scrollController.position.maxScrollExtent);
      _runningPeekHint = true;
      unawaited(
        _scrollController
            .animateTo(
              target,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            )
            .then<void>((_) async {
              if (!mounted || _userScrolled || !_scrollController.hasClients) {
                return;
              }
              await _scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
              );
            })
            .whenComplete(() {
              _runningPeekHint = false;
            }),
      );
    });
  }

  Widget _buildHeadingVisual(
    BuildContext context, {
    required int level,
    required Color color,
  }) {
    final label = level > 0 ? 'H$level' : 'H';
    return Text(
      label,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: level > 0 ? 13 : 15,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        height: 1.0,
        color: color,
      ),
    );
  }

  Widget _wrapEdgeFade(Widget child) {
    if (!_showLeftFade && !_showRightFade) return child;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final w = math.max(1.0, bounds.width);
        final edge = (24.0 / w).clamp(0.04, 0.22);
        return LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            _showLeftFade ? Colors.transparent : Colors.black,
            Colors.black,
            Colors.black,
            _showRightFade ? Colors.transparent : Colors.black,
          ],
          stops: [0.0, _showLeftFade ? edge : 0.0, _showRightFade ? 1.0 - edge : 1.0, 1.0],
        ).createShader(bounds);
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inkMode = context.isInkMode;
    final colors = Theme.of(context).colorScheme;
    final groups = _toolbarGroups(context);
    final activeStyles = widget.editor.active.value;
    final headingLevel = widget.editor.activeHeadingLevel.value;

    if (inkMode) {
      final actions = <Widget>[
        for (var g = 0; g < groups.length; g++) ...[
          if (g > 0)
            Container(
              width: 0.8,
              height: 18,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              color: colors.onSurface.withValues(alpha: 0.25),
            ),
          for (final (style, icon, label) in groups[g])
            _inkButton(
              context,
              style: style,
              icon: icon,
              label: label,
              active: activeStyles.contains(style),
              headingLevel: headingLevel,
              onPressed: style == MdStyle.image
                  ? widget.onInsertImage
                  : () => widget.onFormat(style),
            ),
        ],
      ];
      return Material(
        key: const ValueKey('ink-editor-format-bar'),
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
                child: SingleChildScrollView(
                  key: const ValueKey('editor-format-bar-scroll'),
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ),
              if (widget.onHideKeyboard != null) ...[
                Container(
                  width: 0.8,
                  height: 22,
                  color: colors.onSurface.withValues(alpha: 0.28),
                ),
                IconButton(
                  icon: const Icon(Icons.keyboard_hide_rounded, size: 20),
                  tooltip: l10n.hideKeyboard,
                  onPressed: widget.onHideKeyboard,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ],
          ),
        ),
      );
    }

    final glassItems = <Widget>[
      for (var g = 0; g < groups.length; g++) ...[
        if (g > 0)
          Container(
            width: 0.7,
            height: 18,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            color: colors.onSurface.withValues(alpha: 0.14),
          ),
        for (final (style, icon, label) in groups[g])
          _FormatBarGlassAction(
            icon: style == MdStyle.image && widget.importingImage
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : style == MdStyle.heading
                ? _buildHeadingVisual(
                    context,
                    level: headingLevel,
                    color: colors.onSurface,
                  )
                : Icon(icon),
            label: label,
            color: colors.onSurface,
            width: 42,
            active: activeStyles.contains(style),
            enabled: style != MdStyle.image || !widget.importingImage,
            onTap: style == MdStyle.image
                ? widget.onInsertImage
                : () => widget.onFormat(style),
          ),
      ],
    ];

    // 将液态玻璃容器放在 SingleChildScrollView 外部固定渲染，
    // 仅让内部图标行横向滚动，避免滚动视口裁剪破坏背景折射与模糊。
    return MoyueGlassSurface(
      key: const ValueKey('editor-glass-format-bar'),
      height: 46,
      inkMode: false,
      fallbackWidth: 560,
      repaintBoundary: true,
      child: Row(
        children: [
          Expanded(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _syncFadeEdges();
                return false;
              },
              child: NotificationListener<UserScrollNotification>(
                onNotification: (_) {
                  _userScrolled = true;
                  return false;
                },
                child: _wrapEdgeFade(
                  SingleChildScrollView(
                              key: const ValueKey('editor-format-bar-scroll'),
                              controller: _scrollController,
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: glassItems,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.onHideKeyboard != null) ...[
                      Container(
                        width: 0.7,
                        height: 22,
                        color: colors.onSurface.withValues(alpha: 0.14),
                      ),
                      _FormatBarGlassAction(
                        icon: const Icon(Icons.keyboard_hide_rounded),
                        label: l10n.hideKeyboard,
                        color: colors.onSurface,
                        width: 44,
                        onTap: widget.onHideKeyboard!,
                      ),
                    ],
                  ],
                ),
              );
  }

  Widget _inkButton(
    BuildContext context, {
    required MdStyle style,
    required IconData icon,
    required String label,
    required bool active,
    required int headingLevel,
    required VoidCallback onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      icon: style == MdStyle.heading
          ? _buildHeadingVisual(
              context,
              level: headingLevel,
              color: colors.onSurface,
            )
          : Icon(icon, size: 20),
      tooltip: label,
      onPressed: onPressed,
      style: active
          ? IconButton.styleFrom(
              backgroundColor: colors.onSurface.withValues(alpha: 0.12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
                side: BorderSide(color: colors.onSurface, width: 0.9),
              ),
            )
          : null,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _FormatBarGlassAction extends StatefulWidget {
  const _FormatBarGlassAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.width = 42,
    this.active = false,
    this.enabled = true,
  });

  final Widget icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final double width;
  final bool active;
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduced = moyueReduceMotionOf(context);
    final effectiveColor = !widget.enabled
        ? widget.color.withValues(alpha: 0.38)
        : widget.color;
    final highlighted = widget.active || _pressed;
    const lensSize = 36.0;
    const lensRadius = lensSize / 2;
    final BoxDecoration decoration;
    if (!highlighted) {
      decoration = BoxDecoration(borderRadius: BorderRadius.circular(lensRadius));
    } else if (isDark) {
      final topAlpha = _pressed ? 0.32 : 0.24;
      final bottomAlpha = _pressed ? 0.18 : 0.12;
      final borderAlpha = _pressed ? 0.44 : 0.34;
      decoration = BoxDecoration(
        borderRadius: BorderRadius.circular(lensRadius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: topAlpha),
            Colors.white.withValues(alpha: bottomAlpha),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: borderAlpha),
          width: 0.85,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 6,
            spreadRadius: -2,
          ),
        ],
      );
    } else {
      final topAlpha = _pressed ? 0.72 : 0.62;
      final bottomAlpha = _pressed ? 0.12 : 0.08;
      final borderAlpha = _pressed ? 0.88 : 0.78;
      decoration = BoxDecoration(
        borderRadius: BorderRadius.circular(lensRadius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: topAlpha),
            widget.color.withValues(alpha: bottomAlpha),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: borderAlpha),
          width: 0.85,
        ),
        boxShadow: [
          BoxShadow(
            color: widget.color.withValues(alpha: 0.10),
            blurRadius: 8,
            spreadRadius: -2,
          ),
        ],
      );
    }

    return Semantics(
      button: true,
      selected: widget.active,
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
            width: widget.width,
            height: 46,
            child: Center(
              child: AnimatedContainer(
                duration: Duration(milliseconds: reduced ? 60 : 140),
                curve: Curves.easeOutCubic,
                width: lensSize,
                height: lensSize,
                decoration: decoration,
                child: AnimatedScale(
                  scale: _pressed && !reduced ? 1.12 : 1.0,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutBack,
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(size: 20, color: effectiveColor),
                      child: widget.icon,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
