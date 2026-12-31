import 'dart:async';
import 'dart:math' as math;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/app/moyue_routes.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/debug/debug_fps_overlay.dart';
import 'package:moyue_application/features/library/library_page.dart';
import 'package:moyue_application/features/rss/rss_page.dart';
import 'package:moyue_application/features/settings/app_update_prompt.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/debug_service.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/incoming_file_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_lens.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_guide_overlay.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

class MoyueLibrarySnapshot {
  const MoyueLibrarySnapshot({
    this.documents = const [],
    this.folders = const [],
    this.loadFailed = false,
  });

  final List<ReadingDocument> documents;
  final List<LibraryFolder> folders;
  final bool loadFailed;

  static Future<MoyueLibrarySnapshot> load(MoyueStorageService storage) async {
    try {
      final (documents, folders) = await (
        storage.loadDocuments(),
        storage.loadFolders(),
      ).wait;
      return MoyueLibrarySnapshot(documents: documents, folders: folders);
    } on Object catch (error, stack) {
      logMoyueFailure('Load library', error, stack);
      return const MoyueLibrarySnapshot(loadFailed: true);
    }
  }
}

class MoyueApp extends StatefulWidget {
  const MoyueApp({
    this.display,
    this.initialLibrary,
    this.updatePrompt,
    super.key,
  });

  final MoyueDisplayPreferences? display;
  final MoyueLibrarySnapshot? initialLibrary;
  final AppUpdatePrompt? updatePrompt;

  @override
  State<MoyueApp> createState() => _MoyueAppState();
}

class _MoyueAppState extends State<MoyueApp> with WidgetsBindingObserver {
  late final MoyueDisplayPreferences _display =
      widget.display ?? MoyueDisplayPreferences();
  late final bool _ownsDisplay = widget.display == null;
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _incomingFiles = IncomingFileService.instance;
  final _dynamicColorKey = GlobalKey<DynamicColorBuilderState>();
  VoidCallback? _hideIncomingProgress;
  int _seenIncomingRevision = 0;
  Timer? _appearanceRefreshTimer;

  @override
  void initState() {
    super.initState();
    registerMoyueRoutes();
    ImageCompressionService.instance.updatePreset(
      _display.imageCompressionPreset,
    );
    WidgetsBinding.instance.addObserver(this);
    _incomingFiles.addListener(_handleIncomingFile);
    if (widget.display == null) unawaited(_display.load());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(DebugService.instance.refresh());
      unawaited(_incomingFiles.initialize());
      if (widget.display != null) {
        unawaited(_display.refreshSystemAppearance());
      }
    });
  }

  @override
  void dispose() {
    _hideIncomingProgress?.call();
    WidgetsBinding.instance.removeObserver(this);
    _incomingFiles.removeListener(_handleIncomingFile);
    _appearanceRefreshTimer?.cancel();
    if (_ownsDisplay) _display.dispose();
    super.dispose();
  }

  void _handleIncomingFile() {
    _hideIncomingProgress?.call();
    _hideIncomingProgress = null;
    final overlay = _navigatorKey.currentState?.overlay;
    final messageContext = _messengerKey.currentContext;
    if (!mounted || overlay == null || messageContext == null) return;
    final task = _incomingFiles.importTask;
    if (task != null) {
      _hideIncomingProgress = showPackageImportProgress(overlay, task);
      return;
    }
    final event = _incomingFiles.latestEvent;
    if (event == null || event.revision <= _seenIncomingRevision) return;
    _seenIncomingRevision = event.revision;
    final l10n = AppLocalizations.of(messageContext);
    final cancelled = event.cancelled;
    if (cancelled != null) {
      showMoyueOverlayMessage(
        overlay,
        cancelled.timedOut ? l10n.importTimedOut : l10n.importCancelled,
      );
      return;
    }
    final text = event.succeeded
        ? l10n.fileImported(event.fileName)
        : l10n.fileImportFailed(
            event.fileName,
            documentFailureMessage(messageContext, event.error),
          );
    showMoyueOverlayMessage(overlay, text);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台时重查 debug.lock，便于随时放入/移除文件切换调试模式。
    if (state == AppLifecycleState.resumed) {
      unawaited(DebugService.instance.refresh());
      unawaited(_display.load());
      unawaited(_dynamicColorKey.currentState?.initPlatformState());
      // Wallpaper/theme overlays can be committed shortly after the activity
      // resumes. Re-read once after that window so a newly applied wallpaper
      // cannot leave the previous seed color cached in the running app.
      _appearanceRefreshTimer?.cancel();
      if (_display.useDynamicColor) {
        _appearanceRefreshTimer = Timer(const Duration(milliseconds: 900), () {
          if (!mounted || !_display.useDynamicColor) return;
          unawaited(_display.refreshSystemAppearance());
          unawaited(_dynamicColorKey.currentState?.initPlatformState());
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      key: _dynamicColorKey,
      builder: (lightDynamic, darkDynamic) => DisplayPreferencesScope(
        controller: _display,
        child: AnimatedBuilder(
          animation: _display,
          builder: (context, _) {
            final seedColor = Color(_display.effectiveSeedArgb);
            final useMonet = _display.useDynamicColor;
            final effectiveLocale =
                _display.locale ??
                WidgetsBinding.instance.platformDispatcher.locale;
            final isCjkLocale = effectiveLocale.languageCode == 'zh';
            final themeMode = switch (_display.themePreference) {
              MoyueThemePreference.system => ThemeMode.system,
              MoyueThemePreference.light => ThemeMode.light,
              MoyueThemePreference.dark => ThemeMode.dark,
            };
            return MaterialApp(
              debugShowCheckedModeBanner: false,
              navigatorKey: _navigatorKey,
              scaffoldMessengerKey: _messengerKey,
              scrollBehavior: _display.isInkMode
                  ? const _InkScrollBehavior()
                  : null,
              onGenerateTitle: (context) =>
                  AppLocalizations.of(context).appName,
              theme: buildMoyueTheme(
                inkMode: _display.isInkMode,
                brightness: Brightness.light,
                seedColor: seedColor,
                fontFamily: _display.effectiveAppFontFamily,
                dynamicColorScheme: useMonet ? lightDynamic : null,
                reduceMotion: _display.effectiveReduceMotion,
                isCjkLocale: isCjkLocale,
              ),
              darkTheme: buildMoyueTheme(
                inkMode: _display.isInkMode,
                brightness: Brightness.dark,
                seedColor: seedColor,
                fontFamily: _display.effectiveAppFontFamily,
                dynamicColorScheme: useMonet ? darkDynamic : null,
                reduceMotion: _display.effectiveReduceMotion,
                isCjkLocale: isCjkLocale,
              ),
              themeMode: themeMode,
              locale: _display.locale,
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                moyuePrismUiLocalizationsDelegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              restorationScopeId: 'moyue_app',
              builder: (context, child) =>
                  AnnotatedRegion<SystemUiOverlayStyle>(
                    value: SystemUiOverlayStyle(
                      statusBarColor: Colors.transparent,
                      statusBarIconBrightness:
                          Theme.of(context).brightness == Brightness.dark
                          ? Brightness.light
                          : Brightness.dark,
                      systemNavigationBarColor: Colors.transparent,
                      systemNavigationBarContrastEnforced: false,
                      systemNavigationBarIconBrightness:
                          Theme.of(context).brightness == Brightness.dark
                          ? Brightness.light
                          : Brightness.dark,
                      systemNavigationBarDividerColor: Colors.transparent,
                    ),
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(
                          _display.effectiveAppFontScale,
                        ),
                        disableAnimations:
                            MediaQuery.disableAnimationsOf(context) ||
                            _display.effectiveReduceMotion,
                        accessibleNavigation:
                            MediaQuery.accessibleNavigationOf(context) ||
                            _display.effectiveReduceMotion,
                      ),
                      // 兼容尚未迁移至 package:material_ui 的第三方组件（如 media_kit_video、
                      // flutter_markdown_plus），向其桥接旧版 Material Theme 与本地化。
                      // ignore: deprecated_member_use
                      child: MaterialUiCompatibilityBridge(
                        child: MoyuePrismHost(
                          inkMode: _display.isInkMode,
                          // 全局调试浮层挂在 Navigator 之上的最外层，
                          // 这样阅读页、文件夹页、编辑页等被推入的完整路由也能覆盖到。
                          child: Stack(
                            children: [
                              ?child,
                              ListenableBuilder(
                                listenable: DebugService.instance,
                                builder: (context, _) {
                                  final debug = DebugService.instance;
                                  if (!debug.enabled ||
                                      !debug.fpsBadgeVisible) {
                                    return const SizedBox.shrink();
                                  }
                                  // 右上角、页面操作按钮行之下，避免遮挡玻璃控件。
                                  return Positioned(
                                    top: MediaQuery.paddingOf(context).top + 58,
                                    right: 12,
                                    child: const IgnorePointer(
                                      child: DebugFpsOverlay(),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              home: MoyueShell(
                initialLibrary: widget.initialLibrary,
                updatePrompt: widget.updatePrompt,
              ),
            );
          },
        ),
      ),
    );
  }
}

class MoyueShell extends StatefulWidget {
  const MoyueShell({this.initialLibrary, this.updatePrompt, super.key});

  final MoyueLibrarySnapshot? initialLibrary;
  final AppUpdatePrompt? updatePrompt;

  @override
  State<MoyueShell> createState() => _MoyueShellState();
}

class _MoyueShellState extends State<MoyueShell> {
  int _selectedIndex = 0;
  final _libraryKey = GlobalKey<LibraryPageState>();
  final _rssKey = GlobalKey<RssPageState>();
  final _settingsKey = GlobalKey<SettingsPageState>();
  final _addButtonKey = GlobalKey();
  bool _showHomeGuide = false;
  bool _showingGuidePreview = false;
  bool _homeGuideChecked = false;
  RssPage? _rssPage;
  SettingsPage? _settingsPage;
  final Set<int> _mountedTabs = {0};
  Widget? _libraryPage;
  final _storage = MoyueStorageService.instance;
  List<ReadingDocument> _documents = const [];
  List<LibraryFolder> _folders = const [];
  bool _loading = true;
  bool _libraryLoadFailed = false;
  bool _libraryBottomOverlayActive = false;
  bool _exitArmed = false;
  Timer? _exitTimer;
  int _reloadGeneration = 0;
  bool _indexReloading = false;

  @override
  void initState() {
    super.initState();
    _storage.addListener(_reloadDocuments);
    final updatePrompt = widget.updatePrompt;
    if (updatePrompt != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(updatePrompt.checkAtStartup(context));
      });
    }
    final initial = widget.initialLibrary;
    if (initial == null) {
      unawaited(_reloadDocuments());
    } else {
      _documents = initial.documents;
      _folders = initial.folders;
      _libraryLoadFailed = initial.loadFailed;
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_maybeShowHomeGuide());
      });
    }
  }

  Future<void> _maybeShowHomeGuide() async {
    if (_homeGuideChecked || !mounted || _loading) return;
    _homeGuideChecked = true;
    final shouldShow = await MoyueGuidePreferences.shouldShowHomeGuide();
    if (!shouldShow || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedIndex != 0) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _showHomeGuide = true;
        _showingGuidePreview = _documents.isEmpty && _folders.isEmpty;
        _libraryPage = null;
      });
    });
  }

  void _startDismissHomeGuidePreview() {
    if (!_showingGuidePreview) return;
    setState(() {
      _showingGuidePreview = false;
      _libraryPage = null;
    });
  }

  void _dismissHomeGuide() {
    if (!_showHomeGuide) return;
    setState(() {
      _showHomeGuide = false;
      if (_showingGuidePreview) {
        _showingGuidePreview = false;
        _libraryPage = null;
      }
    });
    unawaited(MoyueGuidePreferences.markHomeGuideSeen());
  }

  (List<LibraryFolder>, List<ReadingDocument>) _guidePreviewLibrary(
    AppLocalizations l10n,
  ) {
    final now = DateTime.now();
    final folderDoc = ReadingDocument(
      id: '__guide_folder_doc__',
      title: l10n.guideHomeSelectSampleDoc,
      content: '',
      contentLoaded: false,
      kind: DocumentKind.markdown,
      updatedAt: now,
      createdAt: now,
      origin: DocumentOrigin.created,
      folderId: '__guide_folder__',
    );
    final folders = [
      LibraryFolder(
        id: '__guide_folder__',
        name: l10n.guideHomeDragSampleFolder,
        documents: [folderDoc],
        updatedAt: now,
      ),
    ];
    final documents = [
      ReadingDocument(
        id: '__guide_doc_1__',
        title: l10n.guideHomeSelectSampleDoc,
        content: '',
        contentLoaded: false,
        kind: DocumentKind.markdown,
        updatedAt: now.subtract(const Duration(minutes: 12)),
        createdAt: now.subtract(const Duration(minutes: 12)),
        origin: DocumentOrigin.created,
      ),
      ReadingDocument(
        id: '__guide_doc_2__',
        title: l10n.guideHomeDragSampleBook,
        content: '',
        contentLoaded: false,
        kind: DocumentKind.epub,
        updatedAt: now.subtract(const Duration(hours: 2)),
        createdAt: now.subtract(const Duration(hours: 2)),
        origin: DocumentOrigin.imported,
      ),
    ];
    return (folders, documents);
  }

  RRect? _resolveAddButtonSpot() {
    final ancestor = context.findRenderObject();
    final box = _addButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final rect =
        (box.localToGlobal(Offset.zero, ancestor: ancestor) & box.size).inflate(
          5,
        );
    final inkMode = DisplayPreferencesScope.of(context).isInkMode;
    return RRect.fromRectAndRadius(
      rect,
      Radius.circular(inkMode ? 8 : rect.width / 2),
    );
  }

  RRect? _resolveListItemSpot() {
    final rect = _libraryKey.currentState?.guideFirstItemRect(
      context.findRenderObject(),
    );
    if (rect == null) return null;
    final inkMode = DisplayPreferencesScope.of(context).isInkMode;
    return RRect.fromRectAndRadius(
      rect.inflate(4),
      Radius.circular(inkMode ? 6 : 14),
    );
  }

  RRect? _resolveListAreaSpot() {
    final rect = _libraryKey.currentState?.guideListAreaRect(
      context.findRenderObject(),
    );
    if (rect == null) return null;
    final inkMode = DisplayPreferencesScope.of(context).isInkMode;
    return RRect.fromRectAndRadius(
      rect.inflate(4),
      Radius.circular(inkMode ? 6 : 16),
    );
  }

  @override
  void dispose() {
    _storage.removeListener(_reloadDocuments);
    _exitTimer?.cancel();
    super.dispose();
  }

  final _documentRows = LibraryRowIndex<ReadingDocument>((doc) => doc.id);
  final _folderRows = LibraryRowIndex<LibraryFolder>((folder) => folder.id);
  final _pendingEdits = <String, ReadingDocument>{};
  bool _routeVisible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    if (_routeVisible && _selectedIndex == 0) _publishEdits();
  }

  void _publishEdits() {
    if (_pendingEdits.isEmpty) return;
    for (final changed in _pendingEdits.values) {
      final previous = _documents;
      _documents = _documentRows.update(
        _documents, changed.id,
        (item) => changed.copyWith(sortOrder: item.sortOrder),
        compareDocuments,
      );
      if (identical(previous, _documents)) {
        _folders = _folderRows.update(
          _folders, changed.folderId,
          (folder) => folder.updateDocument(changed),
          compareFolders,
        );
      }
    }
    _pendingEdits.clear();
    _libraryPage = null;
  }

  Future<void> _reloadDocuments() async {
    final generation = ++_reloadGeneration;
    final changed = _storage.changedDocument;
    if (changed != null &&
        !_loading &&
        !_indexReloading &&
        !_libraryLoadFailed) {
      _pendingEdits[changed.id] = changed.metadata;
      if (_routeVisible && _selectedIndex == 0) setState(_publishEdits);
      return;
    }
    _indexReloading = true;
    final snapshot = await MoyueLibrarySnapshot.load(_storage);
    if (!mounted || generation != _reloadGeneration) return;
    setState(() {
      if (!snapshot.loadFailed) {
        _pendingEdits.clear();
        _documentRows.reset();
        _folderRows.reset();
        _documents = snapshot.documents;
        _folders = snapshot.folders;
      }
      _libraryLoadFailed = snapshot.loadFailed;
      _indexReloading = false;
      _loading = false;
      _libraryPage = null;
    });
    if (!_homeGuideChecked) unawaited(_maybeShowHomeGuide());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final display = DisplayPreferencesScope.of(context);
    final inkMode = display.isInkMode;
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final useGuidePreview =
        _showingGuidePreview &&
        _documents.isEmpty &&
        _folders.isEmpty &&
        !_loading;
    final (displayFolders, displayDocuments) = useGuidePreview
        ? _guidePreviewLibrary(l10n)
        : (_folders, _documents);
    final pages = [
      _libraryPage ??= LibraryPage(
        key: _libraryKey,
        documents: displayDocuments,
        folders: displayFolders,
        loading: _loading,
        loadFailed: _libraryLoadFailed,
        previewMode: useGuidePreview,
        onRetry: () {
          if (!_indexReloading) unawaited(_reloadDocuments());
        },
        onBottomOverlayActiveChanged: (active) {
          if (_libraryBottomOverlayActive == active || !mounted) return;
          setState(() => _libraryBottomOverlayActive = active);
        },
      ),
      if (_mountedTabs.contains(1))
        _rssPage ??= RssPage(key: _rssKey)
      else
        const SizedBox.shrink(),
      if (_mountedTabs.contains(2))
        _settingsPage ??= SettingsPage(
          key: _settingsKey,
          updatePrompt: widget.updatePrompt,
        )
      else
        const SizedBox.shrink(),
    ];

    final layout = MoyueLayoutMetrics.of(context);
    final dockLayout = layout.dockLayout;
    final useVerticalDock =
        dockLayout == MoyueDockLayout.landscapeVerticalLeft;
    final isPortraitSplitDock =
        dockLayout == MoyueDockLayout.portraitSplitBottom;
    final safePadding = MediaQuery.paddingOf(context);
    final verticalDockOnRight = useVerticalDock && leftHanded;
    final verticalDockSafeEdge = verticalDockOnRight
        ? safePadding.right
        : safePadding.left;
    final verticalDockInset = useVerticalDock
        ? layout.verticalDockBodyInset(safeEdge: verticalDockSafeEdge)
        : 0.0;
    final bodyLeftInset = verticalDockOnRight ? 0.0 : verticalDockInset;
    final bodyRightInset = verticalDockOnRight ? verticalDockInset : 0.0;

    final pageBody = MoyueShellDockMetrics(
      dockLayout: dockLayout,
      leftInset: bodyLeftInset,
      rightInset: bodyRightInset,
      bottomScrollClearance: useVerticalDock
          ? 28.0 + safePadding.bottom
          : (inkMode ? 24.0 : 118.0),
      child: useVerticalDock && verticalDockInset > 0
          ? Padding(
              padding: EdgeInsets.only(
                left: bodyLeftInset,
                right: bodyRightInset,
              ),
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: bodyLeftInset > 0,
                removeRight: bodyRightInset > 0,
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: _DirectionalTabStack(
                    index: _selectedIndex,
                    children: pages,
                  ),
                ),
              ),
            )
          : SafeArea(
              top: false,
              bottom: false,
              child: _DirectionalTabStack(
                index: _selectedIndex,
                children: pages,
              ),
            ),
    );

    final hideBottomDock = _selectedIndex == 0 && _libraryBottomOverlayActive;
    final Widget shellBody;
    if (useVerticalDock) {
      final dockOffset = layout.verticalDockEdgeOffset(
        safeEdge: verticalDockSafeEdge,
      );
      final reduced = moyueReduceMotionOf(context);
      final verticalDock = Positioned(
        left: verticalDockOnRight ? null : dockOffset,
        right: verticalDockOnRight ? dockOffset : null,
        top: safePadding.top + 16,
        bottom: safePadding.bottom + 18,
        child: IgnorePointer(
          ignoring: hideBottomDock,
          child: AnimatedSlide(
            offset: (!inkMode && !reduced && hideBottomDock)
                ? Offset(verticalDockOnRight ? 0.18 : -0.18, 0)
                : Offset.zero,
            duration: inkMode
                ? Duration.zero
                : reduced
                ? MoyueMotion.reducedFade
                : MoyueMotion.duration(
                    context,
                    const Duration(milliseconds: 200),
                  ),
            curve: MoyueMotion.continuityCurve,
            child: AnimatedOpacity(
              opacity: hideBottomDock ? 0.34 : 1.0,
              duration: inkMode
                  ? Duration.zero
                  : reduced
                  ? MoyueMotion.reducedFade
                  : MoyueMotion.duration(
                      context,
                      const Duration(milliseconds: 180),
                    ),
              child: _MoyueVerticalDock(
                key: const ValueKey('moyue-vertical-dock'),
                selectedIndex: _selectedIndex,
                onTabSelected: _selectTab,
                onPrimaryAction: _invokePrimaryAction,
                onPrimaryLongPress:
                    _selectedIndex == 0 ? _invokePrimaryLongPress : null,
                primaryActionKey: _addButtonKey,
                inkMode: inkMode,
              ),
            ),
          ),
        ),
      );
      shellBody = Scaffold(
        backgroundColor: theme.colorScheme.surface,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const Positioned.fill(child: MoyueBackdrop()),
            Positioned.fill(child: pageBody),
            verticalDock,
          ],
        ),
      );
    } else if (inkMode) {
      shellBody = Scaffold(
        backgroundColor: theme.colorScheme.surface,
        body: Stack(
          children: [
            const Positioned.fill(child: MoyueBackdrop()),
            Positioned.fill(child: pageBody),
          ],
        ),
        bottomNavigationBar: hideBottomDock
            ? null
            : _InkBottomNavigationBar(
                key: const ValueKey('ink-bottom-bar'),
                selectedIndex: _selectedIndex,
                onTabSelected: _selectTab,
                onPrimaryAction: _invokePrimaryAction,
                onPrimaryLongPress:
                    _selectedIndex == 0 ? _invokePrimaryLongPress : null,
                primaryActionKey: _addButtonKey,
                leftHanded: leftHanded,
                splitWide: isPortraitSplitDock,
              ),
      );
    } else {
      shellBody = Scaffold(
        backgroundColor: theme.colorScheme.surface,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const Positioned.fill(child: MoyueBackdrop()),
            Positioned.fill(child: pageBody),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 132 + safePadding.bottom,
              child: AnimatedOpacity(
                opacity: hideBottomDock ? 0.0 : 1.0,
                duration: moyueReduceMotionOf(context)
                    ? MoyueMotion.reducedFade
                    : MoyueMotion.duration(
                        context,
                        const Duration(milliseconds: 180),
                      ),
                child: const RepaintBoundary(child: _MoyueDockEdgeFade()),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: hideBottomDock,
                child: AnimatedSlide(
                  offset: hideBottomDock ? const Offset(0, 1.3) : Offset.zero,
                  duration: moyueReduceMotionOf(context)
                      ? MoyueMotion.reducedFade
                      : MoyueMotion.duration(
                          context,
                          const Duration(milliseconds: 220),
                        ),
                  curve: MoyueMotion.continuityCurve,
                  child: AnimatedOpacity(
                    opacity: hideBottomDock ? 0.0 : 1.0,
                    duration: moyueReduceMotionOf(context)
                        ? MoyueMotion.reducedFade
                        : MoyueMotion.duration(
                            context,
                            const Duration(milliseconds: 180),
                          ),
                    child: RepaintBoundary(
                      child: MoyueGlassBottomDock(
                        key: const ValueKey('moyue-glass-bottom-dock'),
                        selectedIndex: _selectedIndex,
                        onTabSelected: _selectTab,
                        onPrimaryAction: _invokePrimaryAction,
                        onPrimaryLongPress: _selectedIndex == 0
                            ? _invokePrimaryLongPress
                            : null,
                        primaryActionKey: _addButtonKey,
                        leftHanded: leftHanded,
                        splitWide: isPortraitSplitDock,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return PopScope<void>(
      canPop: _exitArmed && !_showHomeGuide,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showHomeGuide) {
          _dismissHomeGuide();
          return;
        }
        if (_exitArmed) {
          SystemNavigator.pop();
          return;
        }
        setState(() => _exitArmed = true);
        _exitTimer?.cancel();
        _exitTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _exitArmed = false);
        });
      },
      child: Stack(
        children: [
          Positioned.fill(child: shellBody),
          if (_exitArmed)
            Positioned(
              left: 20,
              right: 20,
              bottom: inkMode ? 84 : 106,
              child: IgnorePointer(
                child: Center(
                  child: MoyueFloatingPill(message: l10n.pressBackAgain),
                ),
              ),
            ),
          if (_showHomeGuide)
            Positioned.fill(
              child: MoyueHomeGuideOverlay(
                resolveAddButtonRect: _resolveAddButtonSpot,
                resolveListItemRect: _resolveListItemSpot,
                resolveListAreaRect: _resolveListAreaSpot,
                onDismissStart: _startDismissHomeGuidePreview,
                onDismiss: _dismissHomeGuide,
              ),
            ),
        ],
      ),
    );
  }

  void _selectTab(int index) {
    if (index == _selectedIndex) return;
    setState(() {
      _selectedIndex = index;
      if (_routeVisible && index == 0) _publishEdits();
      _mountedTabs.add(index);
    });
  }

  void _invokePrimaryAction() {
    if (_selectedIndex == 0) {
      _libraryKey.currentState?.showAddMenu();
    } else if (_selectedIndex == 1) {
      _rssKey.currentState?.showAddSource();
    } else {
      _settingsKey.currentState?.showAbout();
    }
  }

  void _invokePrimaryLongPress() {
    if (_selectedIndex != 0) return;
    HapticFeedback.mediumImpact();
    _libraryKey.currentState?.createMarkdown();
  }
}

class _InkScrollBehavior extends MaterialScrollBehavior {
  const _InkScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

typedef _DockTabItem = ({IconData icon, IconData activeIcon, String label});

List<_DockTabItem> _dockItems(AppLocalizations l10n) => [
  (
    icon: Icons.menu_book_outlined,
    activeIcon: Icons.menu_book_rounded,
    label: l10n.readingTab,
  ),
  (
    icon: Icons.rss_feed_outlined,
    activeIcon: Icons.rss_feed_rounded,
    label: l10n.subscriptionsTab,
  ),
  (
    icon: Icons.tune_outlined,
    activeIcon: Icons.tune_rounded,
    label: l10n.settingsTab,
  ),
];

String _dockActionLabel(AppLocalizations l10n, int index) => switch (index) {
  0 => l10n.createOrImport,
  1 => l10n.addSubscription,
  _ => l10n.aboutMoyue,
};

IconData _dockActionIcon(int index) =>
    index == 2 ? Icons.info_outline_rounded : Icons.add_rounded;

/// Flat, opaque e-ink bottom bar with 1px ink border — zero glass, blur,
/// gradient, or drop shadow.
class _InkBottomNavigationBar extends StatelessWidget {
  const _InkBottomNavigationBar({
    required this.selectedIndex,
    required this.onTabSelected,
    required this.onPrimaryAction,
    this.onPrimaryLongPress,
    this.primaryActionKey,
    this.leftHanded = false,
    this.splitWide = false,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onPrimaryAction;
  final VoidCallback? onPrimaryLongPress;
  final Key? primaryActionKey;
  final bool leftHanded;
  final bool splitWide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final items = _dockItems(l10n);
    final actionLabel = _dockActionLabel(l10n, selectedIndex);

    final primaryAction = Padding(
      padding: leftHanded
          ? const EdgeInsets.only(left: 14, right: 10)
          : const EdgeInsets.only(right: 14, left: 6),
      child: Semantics(
        button: true,
        label: actionLabel,
        child: Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: colors.onSurface, width: 1),
          ),
          child: InkWell(
            onTap: onPrimaryAction,
            onLongPress: onPrimaryLongPress,
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              key: primaryActionKey,
              width: 42,
              height: 42,
              child: Icon(
                _dockActionIcon(selectedIndex),
                size: 22,
                color: colors.onSurface,
              ),
            ),
          ),
        ),
      ),
    );

    final tabItems = [
      for (var i = 0; i < items.length; i++)
        Expanded(
          child: InkWell(
            onTap: () => onTabSelected(i),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (selectedIndex == i)
                  Positioned(
                    top: 0,
                    left: 20,
                    right: 20,
                    child: Container(
                      height: 2,
                      color: colors.onSurface,
                    ),
                  ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      selectedIndex == i
                          ? items[i].activeIcon
                          : items[i].icon,
                      size: 22,
                      color: selectedIndex == i
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      items[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: selectedIndex == i
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selectedIndex == i
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ];

    return Material(
      color: colors.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.onSurface, width: 1)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 60,
            child: Row(
              children: splitWide
                  ? (leftHanded
                        ? [
                            primaryAction,
                            const Spacer(),
                            SizedBox(
                              width: MoyueLayoutMetrics.portraitDockPillWidth,
                              child: Row(children: tabItems),
                            ),
                            const SizedBox(width: 12),
                          ]
                        : [
                            const SizedBox(width: 12),
                            SizedBox(
                              width: MoyueLayoutMetrics.portraitDockPillWidth,
                              child: Row(children: tabItems),
                            ),
                            const Spacer(),
                            primaryAction,
                          ])
                  : [
                      if (leftHanded) ...[
                        primaryAction,
                        Container(
                          width: 1,
                          height: 26,
                          color: colors.onSurface.withValues(alpha: 0.22),
                        ),
                      ],
                      ...tabItems,
                      if (!leftHanded) primaryAction,
                    ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Slim 60dp left floating vertical navigation dock for landscape wide screens
/// (unfolded foldables in book posture & tablets in landscape).
class _MoyueVerticalDock extends StatelessWidget {
  const _MoyueVerticalDock({
    required this.selectedIndex,
    required this.onTabSelected,
    required this.onPrimaryAction,
    this.onPrimaryLongPress,
    this.primaryActionKey,
    required this.inkMode,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onPrimaryAction;
  final VoidCallback? onPrimaryLongPress;
  final Key? primaryActionKey;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final items = _dockItems(l10n);
    final actionLabel = _dockActionLabel(l10n, selectedIndex);
    final actionIcon = _dockActionIcon(selectedIndex);

    Widget buildTabButton(int index) {
      final selected = selectedIndex == index;
      final item = items[index];
      final fg = inkMode
          ? (selected ? colors.surface : colors.onSurfaceVariant)
          : (selected ? colors.onSurface : colors.onSurfaceVariant);
      final bg = selected
          ? (inkMode
                ? colors.onSurface
                : colors.primary.withValues(alpha: 0.20))
          : Colors.transparent;
      return Semantics(
        button: true,
        selected: selected,
        label: item.label,
        child: Tooltip(
          message: item.label,
          child: InkWell(
            onTap: () => onTabSelected(index),
            borderRadius: BorderRadius.circular(inkMode ? 4 : 24),
            child: AnimatedContainer(
              duration: inkMode
                  ? Duration.zero
                  : moyueMotionDuration(
                      context,
                      const Duration(milliseconds: 180),
                    ),
              curve: MoyueMotion.inPlaceCurve,
              width: 50,
              height: 54,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(inkMode ? 4 : 24),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    selected ? item.activeIcon : item.icon,
                    size: 21,
                    color: fg,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final tabsColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          buildTabButton(i),
        ],
      ],
    );

    if (inkMode) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Material(
            color: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
              side: BorderSide(color: colors.onSurface, width: 1.1),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: tabsColumn,
            ),
          ),
          Semantics(
            button: true,
            label: actionLabel,
            child: Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: colors.onSurface, width: 1.1),
              ),
              child: InkWell(
                onTap: onPrimaryAction,
                onLongPress: onPrimaryLongPress,
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  key: primaryActionKey,
                  width: 54,
                  height: 54,
                  child: Icon(actionIcon, size: 24, color: colors.onSurface),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final dockColumn = Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _MoyueGlassTabPill(
          axis: Axis.vertical,
          items: items,
          selectedIndex: selectedIndex,
          onTabSelected: onTabSelected,
        ),
        RepaintBoundary(
          child: SizedBox(
            key: primaryActionKey,
            width: 56,
            height: 56,
            child: MoyueGlassIconButton(
              icon: _MorphingActionIcon(icon: actionIcon),
              onPressed: onPrimaryAction,
              onLongPress: onPrimaryLongPress,
              semanticLabel: actionLabel,
              size: 56,
              useOwnLayer: true,
            ),
          ),
        ),
      ],
    );

    return RepaintBoundary(
      child: prism.LiquidGlassGroup(
        child: MoyueGlassStrip(
          axis: Axis.vertical,
          experimentOnly: true,
          child: dockColumn,
        ),
      ),
    );
  }
}

/// Floating Liquid Glass bottom navigation dock for phones (full width) and
/// portrait wide screens (split-corner 296dp pill + standalone 64dp action
/// button), mirroring cleanly in Left-Handed Mode.
class MoyueGlassBottomDock extends StatelessWidget {
  const MoyueGlassBottomDock({
    required this.selectedIndex,
    required this.onTabSelected,
    required this.onPrimaryAction,
    this.onPrimaryLongPress,
    this.primaryActionKey,
    this.leftHanded = false,
    this.splitWide = false,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onPrimaryAction;
  final VoidCallback? onPrimaryLongPress;
  final Key? primaryActionKey;
  final bool leftHanded;
  final bool splitWide;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final horizontalPad = splitWide ? 22.0 : 16.0;
    final actionLabel = _dockActionLabel(l10n, selectedIndex);
    final actionIcon = _dockActionIcon(selectedIndex);

    final tabPill = _MoyueGlassTabPill(
      selectedIndex: selectedIndex,
      onTabSelected: onTabSelected,
      items: _dockItems(l10n),
    );

    final actionButton = RepaintBoundary(
      child: SizedBox(
        key: primaryActionKey,
        width: 64,
        height: 64,
        child: MoyueGlassIconButton(
          icon: _MorphingActionIcon(icon: actionIcon),
          onPressed: onPrimaryAction,
          onLongPress: onPrimaryLongPress,
          semanticLabel: actionLabel,
          size: 64,
        ),
      ),
    );

    final Positioned positionedPill;
    final Widget positionedAction;
    if (splitWide) {
      positionedPill = Positioned(
        left: leftHanded ? null : 0,
        right: leftHanded ? 0 : null,
        top: 0,
        bottom: 0,
        width: MoyueLayoutMetrics.portraitDockPillWidth,
        child: tabPill,
      );
      positionedAction = Positioned(
        left: leftHanded ? 0 : null,
        right: leftHanded ? null : 0,
        top: 0,
        bottom: 0,
        width: 64,
        child: actionButton,
      );
    } else {
      positionedPill = Positioned(
        left: leftHanded ? 72 : 0,
        right: leftHanded ? 0 : 72,
        top: 0,
        bottom: 0,
        child: tabPill,
      );
      positionedAction = Positioned(
        left: leftHanded ? 0 : null,
        right: leftHanded ? null : 0,
        top: 0,
        bottom: 0,
        width: 64,
        child: actionButton,
      );
    }

    final dock = Stack(
      clipBehavior: Clip.none,
      children: [
        // Paint both stationary shells before either set of animated icons.
        // In fusion mode the strip paints the shell from its slot instead.
        Positioned(
          left: positionedPill.left,
          right: positionedPill.right,
          width: positionedPill.width,
          top: 0,
          bottom: 0,
          child: Builder(
            builder: (context) => MoyueGlassStrip.contains(context)
                ? const SizedBox.shrink()
                : RepaintBoundary(
                    child: prism.LiquidGlass(
                      style: moyuePrismRegularStyle(context),
                      steadyFrost: true,
                    ),
                  ),
          ),
        ),
        positionedAction,
        positionedPill,
      ],
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(horizontalPad, 0, horizontalPad, 14),
        child: SizedBox(
          height: 64,
          // The two shells read the page at the same depth. The movable
          // lens has its own group so it can still refract the pill.
          child: prism.LiquidGlassGroup(
            child: splitWide
                ? dock
                : MoyueGlassStrip(experimentOnly: true, child: dock),
          ),
        ),
      ),
    );
  }
}

/// Unified horizontal/vertical Liquid Glass tab pill with spring-tracked
/// refractive droplet lens.
class _MoyueGlassTabPill extends StatefulWidget {
  const _MoyueGlassTabPill({
    required this.items,
    required this.selectedIndex,
    required this.onTabSelected,
    this.axis = Axis.horizontal,
  });

  final List<_DockTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final Axis axis;

  @override
  State<_MoyueGlassTabPill> createState() => _MoyueGlassTabPillState();
}

class _MoyueGlassTabPillState extends State<_MoyueGlassTabPill>
    with TickerProviderStateMixin {
  static const double _hBarHeight = 64;
  static const double _hPadding = 4;
  static const double _vBarWidth = MoyueLayoutMetrics.verticalDockWidth;
  static const double _vPadding = 5;
  static const double _vSlotHeight = 56;

  static final _slideSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.16,
  );
  static final _dragSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 140),
    bounce: 0.08,
  );
  static final _liftSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 240),
  );

  late final _position = MoyueGlassSpring(
    this,
    widget.selectedIndex.toDouble(),
  );
  late final _lift = MoyueGlassSpring(this, 0);
  late final _motion = Listenable.merge([_position, _lift]);

  final ValueNotifier<int?> _dragIndex = ValueNotifier<int?>(null);
  int? _activePointer;
  double? _pointerDownCoord;
  bool _dragging = false;

  bool get _vertical => widget.axis == Axis.vertical;
  double get _padding => _vertical ? _vPadding : _hPadding;
  double get _verticalTotalHeight =>
      _vPadding * 2 + widget.items.length * _vSlotHeight;

  double _coordOf(Offset local) => _vertical ? local.dy : local.dx;

  double _slotExtent(double mainAxisLength) => _vertical
      ? _vSlotHeight
      : math.max(1.0, (mainAxisLength - _hPadding * 2) / widget.items.length);

  int _indexAt(double coord, double mainAxisLength) {
    final slot = _slotExtent(mainAxisLength);
    return ((coord - _padding) / slot)
        .floor()
        .clamp(0, widget.items.length - 1);
  }

  @override
  void didUpdateWidget(covariant _MoyueGlassTabPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_dragging) {
      final reduced = moyueReduceMotionOf(context);
      if (reduced) {
        _position.jumpTo(widget.selectedIndex.toDouble());
      } else {
        _position.springTo(widget.selectedIndex.toDouble(), _slideSpring);
      }
    }
  }

  @override
  void dispose() {
    _dragIndex.dispose();
    _position.dispose();
    _lift.dispose();
    super.dispose();
  }

  void _handlePointerDown(
    PointerDownEvent event,
    double mainAxisLength,
    bool reduced,
  ) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    final coord = _coordOf(event.localPosition);
    _pointerDownCoord = coord;
    _dragging = false;
    final idx = _indexAt(coord, mainAxisLength);
    _dragIndex.value = idx;
    if (!reduced) {
      _lift.springTo(1, _liftSpring);
      if (idx != widget.selectedIndex) {
        _position.springTo(idx.toDouble(), _slideSpring);
      }
    }
  }

  void _handlePointerMove(
    PointerMoveEvent event,
    double mainAxisLength,
    bool reduced,
  ) {
    if (event.pointer != _activePointer) return;
    final coord = _coordOf(event.localPosition);
    if (!_dragging &&
        _pointerDownCoord != null &&
        (coord - _pointerDownCoord!).abs() > 6) {
      _dragging = true;
    }
    final slot = _slotExtent(mainAxisLength);
    final raw = ((coord - _padding) / slot - 0.5).clamp(
      -0.08,
      widget.items.length - 1 + 0.08,
    );
    final idx = _indexAt(coord, mainAxisLength);
    if (idx != _dragIndex.value) {
      HapticFeedback.selectionClick();
      _dragIndex.value = idx;
    }
    if (reduced) {
      _position.jumpTo(idx.toDouble());
    } else if (_dragging) {
      _position.springTo(raw, _dragSpring);
    }
  }

  void _handlePointerUp(
    PointerUpEvent event,
    double mainAxisLength,
    bool reduced,
  ) {
    if (event.pointer != _activePointer) return;
    final target =
        _dragIndex.value ?? _indexAt(_coordOf(event.localPosition), mainAxisLength);
    _activePointer = null;
    _pointerDownCoord = null;
    _dragging = false;
    _dragIndex.value = null;
    if (reduced) {
      _position.jumpTo(target.toDouble());
      _lift.jumpTo(0);
    } else {
      _position.springTo(target.toDouble(), _slideSpring);
      _lift.springTo(0, _liftSpring);
    }
    widget.onTabSelected(target);
  }

  void _handlePointerCancel(PointerCancelEvent event, bool reduced) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _pointerDownCoord = null;
    _dragging = false;
    _dragIndex.value = null;
    if (reduced) {
      _position.jumpTo(widget.selectedIndex.toDouble());
      _lift.jumpTo(0);
    } else {
      _position.springTo(widget.selectedIndex.toDouble(), _slideSpring);
      _lift.springTo(0, _liftSpring);
    }
  }

  Widget _buildIndicator({
    required double mainAxisLength,
    required ColorScheme colors,
    required bool reduced,
  }) {
    final slot = _slotExtent(mainAxisLength);
    final barSize = _vertical
        ? Size(_vBarWidth, mainAxisLength)
        : Size(mainAxisLength, _hBarHeight);
    final restSize = _vertical
        ? const Size(_vBarWidth - _vPadding * 2, _vSlotHeight - 2)
        : Size(slot, _hBarHeight - 2 * _hPadding);
    final ShapeBorder restShape = _vertical
        ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))
        : const StadiumBorder();

    return MoyueGlassLensTrack(
      axis: widget.axis,
      motion: _motion,
      barSize: barSize,
      restSize: restSize,
      shadowColor: colors.shadow,
      restingIndicator: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.primary.withValues(alpha: 0.20),
          shape: restShape,
        ),
      ),
      frame: () {
        final lift = reduced ? 0.0 : _lift.value.clamp(0.0, 1.0);
        final growth = (_vertical ? 8 : 10) * lift;
        final stretch = (_position.velocity.abs() * 0.04).clamp(0.0, 0.18);
        final w = _vertical
            ? (restSize.width + growth) * (1 - stretch * 0.22)
            : (restSize.width + growth) * (1 + stretch);
        final h = _vertical
            ? (restSize.height + growth) * (1 + stretch)
            : (restSize.height + growth) * (1 - stretch * 0.22);
        return (
          center: _padding + (_position.value + 0.5) * slot,
          lift: lift,
          size: Size(w, h),
        );
      },
    );
  }

  Widget _buildTabCell(
    BuildContext context, {
    required int index,
    required int activeIndex,
    required int? dragIdx,
    required bool reduced,
    required ColorScheme colors,
    required TextTheme textTheme,
  }) {
    final item = widget.items[index];
    final isActive = index == activeIndex;
    final cell = Semantics(
      button: true,
      selected: index == widget.selectedIndex,
      label: item.label,
      onTap: () => widget.onTabSelected(index),
      child: AnimatedScale(
        scale: !reduced && dragIdx == index ? 1.08 : 1.0,
        duration: Duration(milliseconds: _vertical ? 120 : 140),
        curve: _vertical ? Curves.easeOutCubic : Curves.easeOutBack,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isActive ? item.activeIcon : item.icon,
              size: _vertical ? 21 : 24,
              color: isActive ? colors.onSurface : colors.onSurfaceVariant,
            ),
            const SizedBox(height: 2),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelSmall?.copyWith(
                fontSize: _vertical ? 10 : 11,
                fontWeight: isActive
                    ? (_vertical ? FontWeight.w700 : FontWeight.w600)
                    : FontWeight.w500,
                color: isActive ? colors.onSurface : colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
    return _vertical
        ? SizedBox(height: _vSlotHeight, child: cell)
        : Expanded(child: cell);
  }

  Widget _buildBody(BuildContext context, double mainAxisLength) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = moyueReduceMotionOf(context);
    final fusion = MoyueGlassStrip.contains(context);
    final glassStyle = moyuePrismRegularStyle(context);

    return RepaintBoundary(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _handlePointerDown(e, mainAxisLength, reduced),
        onPointerMove: (e) => _handlePointerMove(e, mainAxisLength, reduced),
        onPointerUp: (e) => _handlePointerUp(e, mainAxisLength, reduced),
        onPointerCancel: (e) => _handlePointerCancel(e, reduced),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () {},
          onVerticalDragStart: _vertical ? (_) {} : null,
          onVerticalDragUpdate: _vertical ? (_) {} : null,
          onVerticalDragEnd: _vertical ? (_) {} : null,
          onVerticalDragCancel: _vertical ? () {} : null,
          onHorizontalDragStart: _vertical ? null : (_) {},
          onHorizontalDragUpdate: _vertical ? null : (_) {},
          onHorizontalDragEnd: _vertical ? null : (_) {},
          onHorizontalDragCancel: _vertical ? null : () {},
          child: SizedBox(
            key: _vertical
                ? const ValueKey('moyue-vertical-glass-tab-pill')
                : null,
            width: _vertical ? _vBarWidth : null,
            height: _vertical ? mainAxisLength : _hBarHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (fusion)
                  Positioned.fill(
                    child: ListenableBuilder(
                      listenable: _lift,
                      builder: (_, _) => MoyueGlassSlot(
                        style: glassStyle,
                        lift: _lift.value.clamp(0.0, 1.0),
                      ),
                    ),
                  )
                else if (_vertical)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: prism.LiquidGlass(
                        style: glassStyle,
                        borderRadius: BorderRadius.circular(30),
                        hold: Rect.fromLTRB(
                          -12,
                          -12,
                          _vBarWidth + 12,
                          mainAxisLength + 12,
                        ),
                        steadyFrost: true,
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: RepaintBoundary(
                    child: prism.LiquidGlassGroup(
                      child: IgnorePointer(
                        child: _buildIndicator(
                          mainAxisLength: mainAxisLength,
                          colors: colors,
                          reduced: reduced,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: RepaintBoundary(
                    child: Padding(
                      padding: _vertical
                          ? const EdgeInsets.all(_vPadding)
                          : const EdgeInsets.symmetric(horizontal: _hPadding),
                      child: ValueListenableBuilder<int?>(
                        valueListenable: _dragIndex,
                        builder: (context, dragIdx, _) {
                          final activeIndex = dragIdx ?? widget.selectedIndex;
                          final cells = [
                            for (var i = 0; i < widget.items.length; i++)
                              _buildTabCell(
                                context,
                                index: i,
                                activeIndex: activeIndex,
                                dragIdx: dragIdx,
                                reduced: reduced,
                                colors: colors,
                                textTheme: theme.textTheme,
                              ),
                          ];
                          return _vertical
                              ? Column(children: cells)
                              : Row(children: cells);
                        },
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

  @override
  Widget build(BuildContext context) {
    if (_vertical) return _buildBody(context, _verticalTotalHeight);
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildBody(context, constraints.maxWidth),
    );
  }
}

class _DirectionalTabStack extends StatefulWidget {
  const _DirectionalTabStack({required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<_DirectionalTabStack> createState() => _DirectionalTabStackState();
}

class _DirectionalTabStackState extends State<_DirectionalTabStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  int? _previousIndex;
  int _direction = 1;
  bool _outgoingFinished = false;
  late final _progress = _controller.drive(
    CurveTween(curve: MoyueMotion.continuityCurve),
  );

  void _stopOutgoing() {
    if (_previousIndex == null || _outgoingFinished ||
        _progress.value < .25) {
      return;
    }
    _controller.removeListener(_stopOutgoing);
    setState(() => _outgoingFinished = true);
  }

  @override
  void didUpdateWidget(covariant _DirectionalTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    _controller.removeListener(_stopOutgoing);
    _outgoingFinished = false;
    _previousIndex = oldWidget.index;
    _direction = widget.index > oldWidget.index ? 1 : -1;

    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    if (inkMode) {
      _previousIndex = null;
      _controller.value = 1;
      return;
    }
    _controller.duration = reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, const Duration(milliseconds: 260));
    if (!reduced) _controller.addListener(_stopOutgoing);
    _controller.forward(from: 0).whenCompleteOrCancel(() {
      if (mounted && _controller.status == AnimationStatus.completed) {
        setState(() => _previousIndex = null);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = moyueReduceMotionOf(context);
    final inkMode = MoyueMotion.isInkModeOf(context);
    final transitioning = !inkMode && _previousIndex != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final travel = width > 0
            ? (width * 0.065).clamp(16.0, 44.0) / width
            : 0.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              _buildTabChild(
                index: i,
                child: widget.children[i],
                transitioning: transitioning,
                progress: _progress,
                travel: travel,
                physicalWidth: width * MediaQuery.devicePixelRatioOf(context),
                reduced: reduced,
              ),
          ],
        );
      },
    );
  }

  Widget _buildTabChild({
    required int index,
    required Widget child,
    required bool transitioning,
    required Animation<double> progress,
    required double travel,
    required double physicalWidth,
    required bool reduced,
  }) {
    final isCurrent = index == widget.index;
    final isPrevious = transitioning && !_outgoingFinished && index == _previousIndex;
    final visible = isCurrent || isPrevious;

    Animation<double> opacity = const AlwaysStoppedAnimation(1);
    Animation<Offset> position = const AlwaysStoppedAnimation(Offset.zero);
    if (isPrevious) {
      final fade = reduced
          ? progress
          : progress.drive(CurveTween(curve: const Interval(0, 0.25)));
      opacity = ReverseAnimation(fade);
      if (!reduced) {
        position = progress.drive(
          Tween(
            begin: Offset.zero,
            end: Offset(-_direction * travel * 0.45, 0),
          ),
        );
      }
    } else if (transitioning && isCurrent) {
      opacity = reduced
          ? progress
          : progress.drive(CurveTween(curve: const Interval(0.0, 0.65)));
      if (!reduced) {
        position = progress.drive(
          _TabLandingTween(_direction * travel, physicalWidth),
        );
      }
    }

    // Keep the wrapper hierarchy constant across idle/transitioning states so
    // tab pages (and their TickerMode ancestors) are never reparented.
    return Offstage(
      offstage: !visible,
      child: IgnorePointer(
        ignoring: !isCurrent,
        child: FadeTransition(
          opacity: opacity,
          child: SlideTransition(
            position: position,
            child: TickerMode(
              enabled: isCurrent,
              child: RepaintBoundary(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Once the remaining translation rounds to zero on this display, reuse the
/// final transform so the glass can reuse its backdrop during the curve's tail.
class _TabLandingTween extends Tween<Offset> {
  _TabLandingTween(double travel, this.physicalWidth)
    : super(begin: Offset(travel, 0), end: Offset.zero);

  final double physicalWidth;

  @override
  Offset lerp(double t) {
    final dx = begin!.dx * (1 - t);
    return dx.abs() * physicalWidth < 0.5 ? Offset.zero : Offset(dx, 0);
  }
}

class _MorphingActionIcon extends StatelessWidget {
  const _MorphingActionIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    if (inkMode) return Icon(icon);
    return AnimatedSwitcher(
      duration: reduced
          ? MoyueMotion.reducedFade
          : MoyueMotion.duration(context, const Duration(milliseconds: 340)),
      switchInCurve: MoyueMotion.continuityCurve,
      switchOutCurve: Curves.easeOut,
      transitionBuilder: (child, animation) {
        if (reduced) {
          return FadeTransition(opacity: animation, child: child);
        }
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.72, end: 1.0).animate(animation),
            child: child,
          ),
        );
      },
      child: Icon(icon, key: ValueKey(icon.codePoint)),
    );
  }
}

class _MoyueDockEdgeFade extends StatelessWidget {
  const _MoyueDockEdgeFade();

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return IgnorePointer(
      child: DecoratedBox(
        key: const ValueKey('home-dock-edge-fade'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              surface.withValues(alpha: 0),
              surface.withValues(alpha: 0.12),
              surface.withValues(alpha: 0.72),
              surface,
            ],
            stops: const [0, 0.34, 0.72, 1],
          ),
        ),
      ),
    );
  }
}
