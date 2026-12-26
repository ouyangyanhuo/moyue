import 'dart:async';
import 'dart:math' as math;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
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
import 'package:moyue_application/services/incoming_file_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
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
              localizationsDelegates: AppLocalizations.localizationsDelegates,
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

  Future<void> _reloadDocuments() async {
    final generation = ++_reloadGeneration;
    final changed = _storage.changedDocument;
    if (changed != null &&
        !_loading &&
        !_indexReloading &&
        !_libraryLoadFailed) {
      setState(() {
        _documents = [
          for (final document in _documents)
            document.id == changed.id ? changed.metadata : document,
        ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        _folders = [
          for (final folder in _folders) folder.updateDocument(changed),
        ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        _libraryPage = null;
      });
      return;
    }
    _indexReloading = true;
    final snapshot = await MoyueLibrarySnapshot.load(_storage);
    if (!mounted || generation != _reloadGeneration) return;
    setState(() {
      if (!snapshot.loadFailed) {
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
    final verticalDockInset = useVerticalDock
        ? safePadding.left + MoyueLayoutMetrics.verticalDockReserve
        : 0.0;

    final pageBody = MoyueShellDockMetrics(
      dockLayout: dockLayout,
      leftInset: verticalDockInset,
      bottomScrollClearance: useVerticalDock
          ? 28.0 + safePadding.bottom
          : (inkMode ? 24.0 : 118.0),
      child: useVerticalDock
          ? Padding(
              padding: EdgeInsets.only(left: verticalDockInset),
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: true,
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

    final Widget shellBody;
    if (useVerticalDock) {
      final verticalDock = Positioned(
        left: layout.verticalDockLeft(safeLeft: safePadding.left),
        top: safePadding.top + 16,
        bottom: safePadding.bottom + 18,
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
        bottomNavigationBar: _InkBottomNavigationBar(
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
              child: const RepaintBoundary(child: _MoyueDockEdgeFade()),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: RepaintBoundary(
                child: _MoyueGlassBottomDock(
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
    final items = [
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
    final actionLabel = switch (selectedIndex) {
      0 => l10n.createOrImport,
      1 => l10n.addSubscription,
      _ => l10n.aboutMoyue,
    };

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
                selectedIndex == 2
                    ? Icons.info_outline_rounded
                    : Icons.add_rounded,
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
    final items = [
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
    final actionLabel = switch (selectedIndex) {
      0 => l10n.createOrImport,
      1 => l10n.addSubscription,
      _ => l10n.aboutMoyue,
    };
    final actionIcon = selectedIndex == 2
        ? Icons.info_outline_rounded
        : Icons.add_rounded;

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

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        prism.ElasticPress(
          enabled: !moyueReduceMotionOf(context),
          maxGrowth: 8,
          child: SizedBox(
            width: MoyueLayoutMetrics.verticalDockWidth,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.hasBoundedWidth
                    ? constraints.maxWidth
                    : MoyueLayoutMetrics.verticalDockWidth;
                return prism.LiquidGlass(
                  style: moyuePrismRegularStyle(context),
                  borderRadius: BorderRadius.circular(30),
                  hold: Rect.fromLTRB(-12, -12, w + 12, 200),
                  steadyFrost: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 5,
                    ),
                    child: tabsColumn,
                  ),
                );
              },
            ),
          ),
        ),
        SizedBox(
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
      ],
    );
  }
}

/// Floating Liquid Glass bottom navigation dock for phones (full width) and
/// portrait wide screens (split-corner 296dp pill + standalone 64dp action
/// button), mirroring cleanly in Left-Handed Mode.
class _MoyueGlassBottomDock extends StatelessWidget {
  const _MoyueGlassBottomDock({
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
    final actionLabel = switch (selectedIndex) {
      0 => l10n.createOrImport,
      1 => l10n.addSubscription,
      _ => l10n.aboutMoyue,
    };
    final actionIcon = selectedIndex == 2
        ? Icons.info_outline_rounded
        : Icons.add_rounded;

    final tabPill = _MoyueGlassTabPill(
      selectedIndex: selectedIndex,
      onTabSelected: onTabSelected,
      items: [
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
      ],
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

    final Widget positionedPill;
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

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(horizontalPad, 0, horizontalPad, 14),
        child: SizedBox(
          height: 64,
          // Paint the stationary action button before the sliding tab pill so
          // the action button stays on level 0 and never replays the dock's
          // moving lens or active-tab icon updates.
          child: Stack(
            clipBehavior: Clip.none,
            children: [positionedAction, positionedPill],
          ),
        ),
      ),
    );
  }
}

typedef _DockTabItem = ({IconData icon, IconData activeIcon, String label});

/// Keep one clock running across pointer updates. Restarting animateWith on
/// each move can leave every frame at t=0 until the finger stops moving.
class _DockSpring extends ChangeNotifier {
  _DockSpring(TickerProvider vsync, this.value) : _target = value {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  double value;
  double velocity = 0;
  double _target;
  late SpringDescription _spring;
  SpringSimulation? _simulation;
  Duration _previous = Duration.zero;
  Duration _start = Duration.zero;

  void springTo(double target, SpringDescription spring) {
    if (_target == target && (!_ticker.isActive || _spring == spring)) return;
    _target = target;
    _spring = spring;
    // Multiple pointer samples in a frame only need one new simulation.
    _simulation = null;
    if (!_ticker.isActive) {
      _previous = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    if (_simulation == null) {
      _start = _previous;
      _simulation = SpringSimulation(_spring, value, _target, velocity);
    }
    _previous = elapsed;
    final seconds =
        (elapsed - _start).inMicroseconds / Duration.microsecondsPerSecond;
    final simulation = _simulation!;
    if (simulation.isDone(seconds)) {
      jumpTo(_target);
      return;
    }
    value = simulation.x(seconds);
    velocity = simulation.dx(seconds);
    notifyListeners();
  }

  void jumpTo(double target) {
    if (!_ticker.isActive && value == target) return;
    _ticker.stop();
    _simulation = null;
    _target = value = target;
    velocity = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

class _MoyueGlassTabPill extends StatefulWidget {
  const _MoyueGlassTabPill({
    required this.items,
    required this.selectedIndex,
    required this.onTabSelected,
  });

  final List<_DockTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;

  @override
  State<_MoyueGlassTabPill> createState() => _MoyueGlassTabPillState();
}

class _MoyueGlassTabPillState extends State<_MoyueGlassTabPill>
    with TickerProviderStateMixin {
  static const double _barHeight = 64;
  static const double _barPadding = 4;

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

  late final _position = _DockSpring(this, widget.selectedIndex.toDouble());
  late final _lift = _DockSpring(this, 0);
  late final _motion = Listenable.merge([_position, _lift]);

  final ValueNotifier<int?> _dragIndex = ValueNotifier<int?>(null);
  int? _activePointer;
  double? _pointerDownX;
  bool _dragging = false;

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

  double _slotWidth(double totalWidth) =>
      math.max(1.0, (totalWidth - _barPadding * 2) / widget.items.length);

  int _indexAt(double localX, double totalWidth) {
    final slot = _slotWidth(totalWidth);
    return ((localX - _barPadding) / slot)
        .floor()
        .clamp(0, widget.items.length - 1);
  }

  void _handlePointerDown(
    PointerDownEvent event,
    double totalWidth,
    bool reduced,
  ) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    _pointerDownX = event.localPosition.dx;
    _dragging = false;
    final idx = _indexAt(event.localPosition.dx, totalWidth);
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
    double totalWidth,
    bool reduced,
  ) {
    if (event.pointer != _activePointer) return;
    if (!_dragging &&
        _pointerDownX != null &&
        (event.localPosition.dx - _pointerDownX!).abs() > 6) {
      _dragging = true;
    }
    final slot = _slotWidth(totalWidth);
    final raw = ((event.localPosition.dx - _barPadding) / slot - 0.5).clamp(
      -0.08,
      widget.items.length - 1 + 0.08,
    );
    final idx = _indexAt(event.localPosition.dx, totalWidth);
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
    double totalWidth,
    bool reduced,
  ) {
    if (event.pointer != _activePointer) return;
    final target =
        _dragIndex.value ?? _indexAt(event.localPosition.dx, totalWidth);
    _activePointer = null;
    _pointerDownX = null;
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
    _pointerDownX = null;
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
    required double slotWidth,
    required double totalWidth,
    required ColorScheme colors,
    required prism.LiquidGlassStyle lensStyle,
    required bool reduced,
    required double pixelRatio,
  }) {
    const height = _barHeight - 2 * _barPadding;
    final corridor = (Offset.zero & Size(totalWidth, _barHeight)).inflate(24);
    // Filter subpixel spring noise from the constraints, never the position.
    final steps = pixelRatio * 4;
    double snap(double delta) => (delta * steps).roundToDouble() / steps;

    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: 0,
      maxWidth: double.infinity,
      minHeight: 0,
      maxHeight: double.infinity,
      child: ListenableBuilder(
        listenable: _motion,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.primary.withValues(alpha: 0.20),
            shape: const StadiumBorder(),
          ),
        ),
        builder: (context, platter) {
          final lift = _lift.value.clamp(0.0, 1.0);
          final raised = !reduced && lift > 0.01;
          final growth = raised ? 10 * lift : 0.0;
          final stretch = raised
              ? (_position.velocity.abs() * 0.04).clamp(0.0, 0.18)
              : 0.0;
          final width =
              slotWidth + snap(growth + (slotWidth + growth) * stretch);
          final lensHeight =
              height + snap(growth - (height + growth) * stretch * 0.22);
          final center = _barPadding + (_position.value + 0.5) * slotWidth;
          final offset = Offset(
            center - width / 2,
            (_barHeight - lensHeight) / 2,
          );

          // Translation changes paint only. The glass samples the same strip
          // of the bar even as the lens moves and changes shape.
          return Transform.translate(
            offset: offset,
            child: SizedBox(
              width: width,
              height: lensHeight,
              child: raised
                  ? prism.LiquidGlass(
                      style: lift == 1 ? lensStyle : lensStyle.scale(lift),
                      hold: corridor.shift(-offset),
                      steadyFrost: true,
                      shadows: [
                        BoxShadow(
                          color: colors.shadow.withValues(alpha: 0.14 * lift),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    )
                  : platter,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = moyueReduceMotionOf(context);
    final outerStyle = moyuePrismRegularStyle(context);
    final lensStyle = moyuePrismLensStyle(context);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final ancestorHold = MoyueGlassMotionHold.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final slotWidth = _slotWidth(totalWidth);
        final outerHold = MoyueGlassMotionHold.resolveRect(
          size: Size(totalWidth, _barHeight),
          localMargin: const EdgeInsets.all(6),
          ancestorMargin: ancestorHold,
        );
        return RepaintBoundary(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _handlePointerDown(e, totalWidth, reduced),
            onPointerMove: (e) => _handlePointerMove(e, totalWidth, reduced),
            onPointerUp: (e) => _handlePointerUp(e, totalWidth, reduced),
            onPointerCancel: (e) => _handlePointerCancel(e, reduced),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () {},
              onHorizontalDragStart: (_) {},
              onHorizontalDragUpdate: (_) {},
              onHorizontalDragEnd: (_) {},
              onHorizontalDragCancel: () {},
              child: SizedBox(
                height: _barHeight,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Layer 0: Rock-steady outer glass pill isolated in its own
                    // RepaintBoundary so lens motion never dirties level 0.
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: prism.LiquidGlass(
                          style: outerStyle,
                          hold: outerHold,
                          steadyFrost: true,
                        ),
                      ),
                    ),
                    // Layer 1: Resting platter OR lifted refractive lens in its
                    // own RepaintBoundary with a full-bar hold corridor so
                    // dragging stays at 0 toImageSync per frame.
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: IgnorePointer(
                          child: _buildIndicator(
                            slotWidth: slotWidth,
                            totalWidth: totalWidth,
                            colors: colors,
                            lensStyle: lensStyle,
                            reduced: reduced,
                            pixelRatio: pixelRatio,
                          ),
                        ),
                      ),
                    ),
                    // Layer 2: Icons & labels isolated in a RepaintBoundary
                    // above the lens so active-tab visual updates never trigger
                    // lens atlas re-capture.
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: _barPadding,
                          ),
                          child: ValueListenableBuilder<int?>(
                            valueListenable: _dragIndex,
                            builder: (context, dragIdx, _) {
                              final activeIndex =
                                  dragIdx ?? widget.selectedIndex;
                              return Row(
                                children: [
                                  for (var i = 0; i < widget.items.length; i++)
                                    Expanded(
                                      child: Semantics(
                                        button: true,
                                        selected: i == widget.selectedIndex,
                                        label: widget.items[i].label,
                                        onTap: () => widget.onTabSelected(i),
                                        child: AnimatedScale(
                                          scale: !reduced && dragIdx == i
                                              ? 1.08
                                              : 1.0,
                                          duration: const Duration(
                                            milliseconds: 140,
                                          ),
                                          curve: Curves.easeOutBack,
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                i == activeIndex
                                                    ? widget.items[i].activeIcon
                                                    : widget.items[i].icon,
                                                size: 24,
                                                color: i == activeIndex
                                                    ? colors.onSurface
                                                    : colors.onSurfaceVariant,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                widget.items[i].label,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          i == activeIndex
                                                          ? FontWeight.w600
                                                          : FontWeight.w500,
                                                      color: i == activeIndex
                                                          ? colors.onSurface
                                                          : colors
                                                                .onSurfaceVariant,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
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
            ),
          ),
        );
      },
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

  void _stopOutgoing() {
    if (_previousIndex == null || _outgoingFinished ||
        MoyueMotion.continuityCurve.transform(_controller.value) < .25) {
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
    final progress = _controller.drive(
      CurveTween(curve: MoyueMotion.continuityCurve),
    );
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
                progress: progress,
                travel: travel,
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
          Tween(begin: Offset(_direction * travel, 0), end: Offset.zero),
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
