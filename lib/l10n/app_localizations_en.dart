// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get playAudio => 'Play audio';

  @override
  String get playVideo => 'Play video';

  @override
  String get pauseMedia => 'Pause playback';

  @override
  String get playbackSpeed => 'Playback speed';

  @override
  String get audioLabel => 'Audio';

  @override
  String get audioPlaying => 'Playing';

  @override
  String get audioPaused => 'Paused';

  @override
  String get audioBuffering => 'Buffering…';

  @override
  String get audioTapToPlay => 'Tap to play';

  @override
  String get audioFailedTapToRetry => 'Playback failed, tap to retry';

  @override
  String get enterFullscreen => 'Enter fullscreen';

  @override
  String get exitFullscreen => 'Exit fullscreen';

  @override
  String get muteAudio => 'Mute';

  @override
  String get unmuteAudio => 'Unmute';

  @override
  String get rewind10s => 'Rewind 10 seconds';

  @override
  String get forward10s => 'Forward 10 seconds';

  @override
  String get tuckFloatingPlayer => 'Tuck to edge';

  @override
  String get expandFloatingPlayer => 'Expand player';

  @override
  String get jumpToMediaPosition => 'Jump to position';

  @override
  String get closeFloatingPlayer => 'Close player';

  @override
  String get mediaPlaybackFailed =>
      'Could not play. Check your connection or the file format.';

  @override
  String get appName => 'Moyue';

  @override
  String get readingTab => 'Reading';

  @override
  String get subscriptionsTab => 'Subscriptions';

  @override
  String get settingsTab => 'Settings';

  @override
  String get createOrImport => 'Create or import';

  @override
  String get addSubscription => 'Add subscription';

  @override
  String get aboutMoyue => 'About Moyue';

  @override
  String get checkForUpdates => 'Check for updates';

  @override
  String get updateChecking => 'Checking for updates…';

  @override
  String get updateCurrentVersion => 'Installed version';

  @override
  String get updateRemoteVersion => 'Latest published version';

  @override
  String updateBuildNumber(int buildNumber) {
    return 'Build $buildNumber';
  }

  @override
  String get updateAlreadyLatest => 'You’re on the latest version.';

  @override
  String get updateAvailableTitle => 'Update available';

  @override
  String get updateAvailable => 'A new version is available.';

  @override
  String get updateReleaseNotesTitle => 'What’s new';

  @override
  String get updateReleaseUnavailable =>
      'Release information is currently unavailable.';

  @override
  String get updateCheckFailed =>
      'Could not check for updates. Please try again.';

  @override
  String get updateRequiredTitle => 'Update required';

  @override
  String updateMinimumBuild(int buildNumber) {
    return 'Update to build $buildNumber or later to continue using Moyue.';
  }

  @override
  String get updateDownload => 'Go to download';

  @override
  String get pressBackAgain => 'Press back again to exit';

  @override
  String fileImported(String fileName) {
    return 'Imported $fileName';
  }

  @override
  String fileImportFailed(String fileName, String error) {
    return 'Could not import $fileName: $error';
  }

  @override
  String get retryOperation => 'Retry';

  @override
  String get operationRetryHint => 'Please try again.';

  @override
  String get importFileUnreadable =>
      'Could not open the file. Share it again or import a local copy.';

  @override
  String get libraryLoadFailed => 'Could not load the library.';

  @override
  String get deleteOperationFailed =>
      'Could not delete the selected items. Please try again.';

  @override
  String deletePartiallyFailed(int completed, int failed) {
    return 'Deleted $completed items. Could not confirm deletion of $failed items.';
  }

  @override
  String get packageTooLarge =>
      'This package exceeds the import size or file count limit. Try a smaller package.';

  @override
  String get invalidDocumentPackage =>
      'This package is damaged or uses an unsupported format. Download it again or export a new copy.';

  @override
  String get encryptedDocumentPackage =>
      'Encrypted packages are unsupported. Extract the package and import an unencrypted copy.';

  @override
  String get packageNeedsTwoFiles =>
      'The package must contain at least two files.';

  @override
  String get packageNeedsDocument =>
      'The package must contain a Markdown or HTML document.';

  @override
  String get unsupportedPackageEntry =>
      'The package contains an unsupported file type. Remove it and try again.';

  @override
  String get duplicateFolderName =>
      'A folder with this name already exists here. Choose another name.';

  @override
  String get documentDestinationMissing =>
      'A file or folder is no longer available. Refresh the library and select it again.';

  @override
  String get invalidFolderMove =>
      'A folder cannot be moved into itself or one of its subfolders.';

  @override
  String get emptyFolderExport =>
      'Add a document to the folder before exporting it.';

  @override
  String get exportPackageTooLarge =>
      'The export is too large. Share fewer items at a time.';

  @override
  String get editorSaveFailed => 'Save failed. Edits are still here.';

  @override
  String get editorImageTooLarge =>
      'The image exceeds 8 MB. Choose a smaller image.';

  @override
  String get rssStoredFeedsFailed => 'Could not load saved subscriptions.';

  @override
  String get rssFeedNotFound => 'The feed was not found. Check its address.';

  @override
  String get rssFeedAccessDenied => 'The site denied access to this feed.';

  @override
  String get rssFeedServerError =>
      'The feed server could not complete the request. Try again later.';

  @override
  String get rssFeedTimeout => 'The request timed out. Please try again.';

  @override
  String get rssFeedTooLarge => 'The feed exceeds the 8 MB download limit.';

  @override
  String get rssFeedInvalid =>
      'This address did not return a valid RSS or Atom feed.';

  @override
  String get rssFeedNetworkError =>
      'Could not connect to the feed. Check your connection and retry.';

  @override
  String get htmlLoadFailed => 'Could not load this HTML document.';

  @override
  String get openNativeReader => 'Open in the native reader';

  @override
  String get cannotOpenLink => 'Could not open this link.';

  @override
  String get shareImageTooLarge =>
      'This document is too long to share as one image. Share it as a file or text.';

  @override
  String get shareImageRetryAsFile =>
      'Could not create the share image. Try again or share the file.';

  @override
  String get documentReadFailed =>
      'Could not read this document. Check that the file exists, then retry.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get displaySection => 'Appearance & paper';

  @override
  String get typographySection => 'Type & size';

  @override
  String get generalSection => 'Interaction & language';

  @override
  String get readingSection => 'Reading & content';

  @override
  String get debugSection => 'Developer & diagnostics';

  @override
  String get appColors => 'Accent color';

  @override
  String get liquidGlass => 'Liquid glass';

  @override
  String get liquidGlassDescription => 'Adjust translucency and liquid fusion';

  @override
  String get liquidGlassTranslucency => 'Translucency';

  @override
  String get liquidGlassFusion => 'Liquid fusion';

  @override
  String get liquidGlassFusionDescription =>
      'Nearby glass edges flow together and widen where you press.';

  @override
  String get liquidGlassFusionPaused => 'Paused while reduce motion is on';

  @override
  String get glassPresetClear => 'Clear';

  @override
  String get glassPresetSoft => 'Soft';

  @override
  String get glassPresetFrosted => 'Frosted';

  @override
  String get paperAppearance => 'Paper appearance';

  @override
  String get paperStyleDaolin => 'Book paper';

  @override
  String get paperStyleCotton => 'Cotton';

  @override
  String get paperStyleXuan => 'Xuan paper';

  @override
  String get paperTextureStrength => 'Texture strength';

  @override
  String get monetColors => 'Monet colors';

  @override
  String get customColor => 'Custom color';

  @override
  String get appColorsDescription =>
      'Choose the accent for buttons, selections, and notices. Supported Android devices can follow the wallpaper; otherwise use a preset or the color picker.';

  @override
  String get iosAppColorsDescription =>
      'Use a preset or the color picker to choose the accent for buttons, selections, and notices.';

  @override
  String get useSystemMonet => 'Use wallpaper Monet colors';

  @override
  String get monetUnavailable =>
      'Monet colors are unavailable on this system. A custom color will be used.';

  @override
  String get customAppColor => 'Custom app color';

  @override
  String get nightMode => 'Night mode';

  @override
  String get followSystem => 'Follow system';

  @override
  String get followSystemThemeDescription =>
      'Automatically follow the system light or dark appearance';

  @override
  String get lightMode => 'Light';

  @override
  String get lightModeDescription => 'Always use the light paper appearance';

  @override
  String get darkMode => 'Dark';

  @override
  String get darkModeDescription => 'Always use the low-light night appearance';

  @override
  String get language => 'Language';

  @override
  String get systemPreferredLanguage => 'Use the system preferred language';

  @override
  String get chinese => '中文';

  @override
  String get simplifiedChinese => 'Simplified Chinese';

  @override
  String get english => 'English';

  @override
  String get sansSerifFont => 'Font style';

  @override
  String get systemSans => 'System font';

  @override
  String get claudeStyleSans => 'Serif';

  @override
  String get roundedSans => 'Rounded sans-serif';

  @override
  String get systemFontDescription =>
      'Follow the system typeface for the best compatibility';

  @override
  String get serifFontDescription =>
      'A more expressive and aesthetically refined bookish serif typeface';

  @override
  String get roundedFontDescription =>
      'A soft, modern rounded sans-serif typeface';

  @override
  String get inkMode => 'Ink mode';

  @override
  String get unavailable => 'Unavailable';

  @override
  String get inkModeDescription =>
      'Give the app a grayscale, e-ink look. When reading Markdown, tap the left or right edge of the screen to turn the page.\n\nTurning Ink Mode on or off requires restarting Moyue. Your display settings are saved.';

  @override
  String get iosInkModeRestartDescription =>
      'After saving, swipe up on Moyue in the app switcher and reopen it. Your font, text size and color preferences will be kept.';

  @override
  String get iosInkModePending => 'Applies after restart';

  @override
  String get inkModeRestartDescription =>
      'Switching ink mode restarts Moyue. Your font, size, color, and reader-style preferences are preserved and return when ink mode is disabled.';

  @override
  String get inkModeSavedRestartManually =>
      'Ink mode was saved. Reopen Moyue to apply it everywhere.';

  @override
  String get managedByInkMode => 'Managed by ink mode';

  @override
  String get managedByInkModeDescription =>
      'Ink mode is using its dedicated matte e-ink palette, system serif typeface, flat ink chrome, and book typography. Your saved choices remain intact and return after ink mode is disabled.';

  @override
  String get inkTypeface => 'System serif';

  @override
  String get inkPaperPalette => '16-level ink palette';

  @override
  String get inkReaderStyle => 'Ink reader style';

  @override
  String get softwareFontSize => 'Font size';

  @override
  String fontSizeDescription(int percent) {
    return 'Adjust the interface text size across Moyue. The current choice is $percent%, and applying it requires a restart.';
  }

  @override
  String iosFontSizeDescription(int percent) {
    return 'Interface text size is set to $percent%. Tap Apply to update it immediately.';
  }

  @override
  String get restartRequired => 'Restart Moyue';

  @override
  String get restartRequiredDescription =>
      'Moyue will restart after applying the new app font size so every page updates consistently.';

  @override
  String get fontSavedRestartManually =>
      'Font size saved. Reopen Moyue to apply it everywhere.';

  @override
  String get reduceMotion => 'Reduce motion';

  @override
  String get reduceMotionDescription =>
      'Reduce page transitions, sheet animations, and decorative motion for a calmer interface without changing how reading or controls work.';

  @override
  String get enabled => 'On';

  @override
  String get disabled => 'Off';

  @override
  String get webReader => 'HTML web engine';

  @override
  String get webReaderDescription =>
      'By default, the native layout engine renders both Markdown and HTML for lighter performance and Ink Mode support. Turn on to use the system WebView for HTML with complex styling or scripts; Markdown always uses the native renderer.';

  @override
  String get markdownRenderingStyle => 'Text color theme';

  @override
  String get moyueAdaptiveMarkdownTheme => 'Moyue adaptive';

  @override
  String get moyueAdaptiveMarkdownThemeDescription =>
      'Follow the app appearance and active color scheme for a unified reading surface';

  @override
  String get warmPaperMarkdownTheme => 'Warm paper';

  @override
  String get warmPaperMarkdownThemeDescription =>
      'A low-glare warm paper surface with brown-black body text';

  @override
  String get githubLightMarkdownThemeDescription =>
      'A clear and restrained light technical-document palette';

  @override
  String get githubDarkMarkdownThemeDescription =>
      'A low-luminance dark surface with crisp blue links';

  @override
  String get solarizedLightMarkdownThemeDescription =>
      'The classic warm Solarized light reading palette';

  @override
  String get solarizedDarkMarkdownThemeDescription =>
      'The classic deep-cyan, low-contrast Solarized dark palette';

  @override
  String get codeBlockAppearance => 'Code color theme';

  @override
  String get vscodeAutomaticTheme => 'VS Code automatic';

  @override
  String get vscodeAutomaticThemeDescription =>
      'Use VS Code Light+ or Dark+ with the app appearance';

  @override
  String get vscodeLightThemeDescription =>
      'Classic light VS Code syntax highlighting';

  @override
  String get vscodeDarkThemeDescription =>
      'Classic dark VS Code syntax highlighting';

  @override
  String get monokaiThemeDescription =>
      'The highly recognizable dark Monokai token palette';

  @override
  String get monokaiDimmedThemeDescription =>
      'A lower-luminance, less intense Monokai variant';

  @override
  String get solarizedCodeThemeDescription =>
      'Low-contrast, eye-friendly Solarized syntax colors';

  @override
  String get kimbieThemeDescription =>
      'Dark syntax highlighting built on warm brown tones';

  @override
  String get tomorrowThemeDescription =>
      'Classic high-contrast tokens on a deep blue surface';

  @override
  String get highContrastCodeThemeDescription =>
      'Strong token-to-background separation for accessibility';

  @override
  String communityCodeThemeDescription(String themeName) {
    return 'The $themeName syntax palette from the editor theme ecosystem';
  }

  @override
  String get copyCode => 'Copy code';

  @override
  String get codeCopied => 'Copied';

  @override
  String get fpsDisplay => 'FPS display';

  @override
  String get hidden => 'Hidden';

  @override
  String get apply => 'Apply';

  @override
  String get applyAndRestart => 'Apply and restart';

  @override
  String get cancel => 'Cancel';

  @override
  String get aboutTagline =>
      'A calm, eye-friendly Markdown, HTML, and RSS reader';

  @override
  String get author => 'Author';

  @override
  String get version => 'Version';

  @override
  String get versionUnavailable => 'Could not read version information';

  @override
  String get versionLoading => 'Reading version information…';

  @override
  String get openSourceLicenses => 'Open-source licenses';

  @override
  String get internalBuildVersion => 'Internal version';

  @override
  String get projectSource => 'Moyue source code';

  @override
  String get thirdPartyOpenSource => 'Third-party open-source projects';

  @override
  String get bundledLicenseNotices => 'Full license texts';

  @override
  String get bundledLicenseNoticesDescription =>
      'Read the license and copyright notices bundled with the app';

  @override
  String get closeSearch => 'Close search';

  @override
  String get search => 'Search';

  @override
  String get close => 'Close';

  @override
  String get back => 'Back';

  @override
  String get renameFolder => 'Rename folder';

  @override
  String get newMarkdown => 'New Markdown';

  @override
  String get newFolder => 'New folder';

  @override
  String get importFileOrPackage => 'Import file or document package';

  @override
  String get supportedFileFormats => 'Supported file formats';

  @override
  String get supportedFiles => 'Supported files';

  @override
  String get supportedFilesDescription =>
      'Supports md, html, htm, zip, moyue, epub, and txt.\nPackages need 2+ files, including a document; styles, scripts, images, and videos are allowed. More than 2 documents creates a folder.';

  @override
  String get gotIt => 'Got it';

  @override
  String selectedItems(int count) {
    return '$count selected';
  }

  @override
  String get searchDocuments => 'Search documents';

  @override
  String get shareSelectedItems => 'Share selected items';

  @override
  String get deleteSelectedItems => 'Delete selected items';

  @override
  String get libraryTitle => 'Reading';

  @override
  String get moveFailed => 'Move failed';

  @override
  String movePartial(int completed, int remaining) {
    return 'Moved $completed items. $remaining items remain unconfirmed.';
  }

  @override
  String movedToDestination(String destination) {
    return 'Moved to \"$destination\"';
  }

  @override
  String movedItemsToDestination(int count, String destination) {
    return 'Moved $count items to \"$destination\"';
  }

  @override
  String get shareFailed => 'Share failed';

  @override
  String deleteItemsQuestion(int count) {
    return 'Delete $count items?';
  }

  @override
  String get deleteItemsWarning =>
      'The selected documents will be removed from local storage. This cannot be undone.';

  @override
  String get delete => 'Delete';

  @override
  String get create => 'Create';

  @override
  String get save => 'Save';

  @override
  String get undo => 'Undo';

  @override
  String get redo => 'Redo';

  @override
  String folderCreateFailed(String error) {
    return 'Could not create folder: $error';
  }

  @override
  String documentTextLimit(int limit) {
    return 'This file cannot exceed $limit MB';
  }

  @override
  String get importingBook => 'Importing book…';

  @override
  String get chooseSupportedDocument =>
      'Choose a .zip, .moyue, .md, .html, .htm, .epub, or .txt file';

  @override
  String documentCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count documents',
      one: '1 document',
      zero: 'No documents',
    );
    return '$_temp0';
  }

  @override
  String get emptyDirectory => 'This folder is empty';

  @override
  String get selectedItemActions => 'Selected item actions';

  @override
  String get newOrImportDocument => 'Create or import a document';

  @override
  String get moveTo => 'Move to…';

  @override
  String get shareEntireFolder => 'Share entire folder (.moyue)';

  @override
  String deleteProjectsQuestion(int count) {
    return 'Delete $count items?';
  }

  @override
  String get deleteFoldersWarning =>
      'Selected folders and all documents and subfolders inside them will be deleted. This cannot be undone.';

  @override
  String get deleteDocumentsWarning =>
      'Only selected documents will be deleted. Other folder content will remain.';

  @override
  String get renameFolderTitle => 'Rename folder';

  @override
  String get folderName => 'Folder name';

  @override
  String createMarkdownFailed(String error) {
    return 'Could not create Markdown: $error';
  }

  @override
  String get readingHome => 'Reading home';

  @override
  String get moveSelectedItems => 'Move selected items';

  @override
  String get moveHere => 'Move here';

  @override
  String get dragHomeShort => 'Home';

  @override
  String get dragParentShort => 'Up';

  @override
  String get moreLocations => 'More';

  @override
  String get noSubfoldersHere => 'No subfolders here';

  @override
  String get noMatchingDocuments => 'No matching documents';

  @override
  String get noDocuments => 'No documents yet';

  @override
  String get tryAnotherKeyword => 'Try another keyword';

  @override
  String get importFile => 'Import file';

  @override
  String get searchSubscriptions => 'Search subscriptions or articles';

  @override
  String get deleteSelectedSubscriptions => 'Delete selected subscriptions';

  @override
  String get subscriptionsTitle => 'Subscriptions';

  @override
  String subscriptionCountRefresh(int count) {
    return '$count sources, pull to refresh';
  }

  @override
  String get sourcesSection => 'Sources';

  @override
  String get latestArticles => 'Latest articles';

  @override
  String get searchResults => 'Search results';

  @override
  String refreshSourceFailed(String name, String error) {
    return 'Could not refresh $name: $error';
  }

  @override
  String get articleHasNoLink => 'This article has no link to open';

  @override
  String addSubscriptionFailed(String error) {
    return 'Could not add subscription: $error';
  }

  @override
  String deleteSubscriptionsQuestion(int count) {
    return 'Delete $count subscriptions?';
  }

  @override
  String get deleteSubscriptionsWarning =>
      'Selected sources and their saved RSS files will be deleted.';

  @override
  String get addRssSubscription => 'Add RSS subscription';

  @override
  String get subscriptionAddress => 'Subscription URL';

  @override
  String get optionalName => 'Name (optional)';

  @override
  String get invalidHttpsAddress => 'Enter a complete HTTPS subscription URL';

  @override
  String get noMatchingSubscriptions => 'No matching subscriptions';

  @override
  String get noSubscriptions => 'No subscriptions yet';

  @override
  String get subscriptionsTryAnotherKeyword => 'Try another keyword';

  @override
  String get untitledArticle => 'Untitled article';

  @override
  String get unknownTime => 'Unknown time';

  @override
  String minutesAgo(int count) {
    return '$count min ago';
  }

  @override
  String hoursAgo(int count) {
    return '$count hr ago';
  }

  @override
  String daysAgo(int count) {
    return '$count d ago';
  }

  @override
  String get noMatchingArticles => 'No matching articles';

  @override
  String get pullToRefreshSources => 'Pull to refresh subscriptions';

  @override
  String get editMarkdown => 'Edit Markdown';

  @override
  String get editTxt => 'Edit TXT';

  @override
  String get documentHasNoHeadings => 'This document has no heading outline';

  @override
  String get tableOfContents => 'Table of contents';

  @override
  String get chooseHeadingToJump => 'Choose a heading to jump to it';

  @override
  String shareDocumentFailed(String error) {
    return 'Could not share document: $error';
  }

  @override
  String get decreaseFontSize => 'Decrease font size';

  @override
  String get increaseFontSize => 'Increase font size';

  @override
  String get shareDocument => 'Share document';

  @override
  String get shareMarkdown => 'Share Markdown';

  @override
  String get shareTxt => 'Share TXT';

  @override
  String get chooseMarkdownShareFormat =>
      'Share the file, plain text, or one image of the complete rendered document';

  @override
  String get shareAsFile => 'Share Markdown file';

  @override
  String get shareAsTxtFile => 'Share TXT file';

  @override
  String get shareAsText => 'Share as plain text';

  @override
  String get shareAsImage => 'Share full rendered document as image';

  @override
  String get cannotCreateShareImage => 'Could not create the share image';

  @override
  String get saving => 'Saving…';

  @override
  String get draftQueued => 'Draft added to the recovery queue';

  @override
  String get autoSaved => 'Autosaved';

  @override
  String characterCount(int count) {
    return '$count characters';
  }

  @override
  String get preview => 'Preview';

  @override
  String get continueEditing => 'Continue editing';

  @override
  String get imageImportSucceeded => 'Image imported';

  @override
  String get imageImportFailed => 'Could not import image';

  @override
  String get editorReplace => 'Replace';

  @override
  String get editorReplaceAll => 'Replace all';

  @override
  String get editorNoMatch => 'No matches';

  @override
  String get editorLines => 'Lines';

  @override
  String get editorWords => 'Words';

  @override
  String get editorMinutes => 'Read time';

  @override
  String get editorChars => 'Characters';

  @override
  String get editorAsTable => 'Convert to a table';

  @override
  String get editorAsCode => 'Convert to a code block';

  @override
  String get editorKeep => 'Keep original';

  @override
  String get editorPasteError => 'No usable clipboard content';

  @override
  String get editorLinkText => 'Text';

  @override
  String get editorCaption => 'Image description';

  @override
  String get editorLanguage => 'Language (optional)';

  @override
  String get editorCopySource => 'Copy Markdown';

  @override
  String get editorCellBreak => 'Cell break';

  @override
  String get editorAddRow => 'Add row';

  @override
  String get editorDeleteRow => 'Delete row';

  @override
  String get editorAddColumn => 'Add column';

  @override
  String get editorDeleteColumn => 'Delete column';

  @override
  String get editorEncoding => 'Encoding';

  @override
  String get editorEncodingRedecodeHint =>
      'Re-decodes the original file with the selected encoding';

  @override
  String get editorEncodingSaveHint =>
      'Saves current edits with the selected encoding';

  @override
  String editorEncodingSwitched(Object encoding) {
    return 'Switched to $encoding';
  }

  @override
  String editorEncodingSaveSet(Object encoding) {
    return 'Save encoding set to $encoding';
  }

  @override
  String get editorTableHeader => 'Column';

  @override
  String get editorView => 'View image';

  @override
  String get editorReplaceImage => 'Replace image';

  @override
  String get editorCopyAll => 'Copy all';

  @override
  String get editorMode => 'Markdown editing mode';

  @override
  String get liveWriting => 'Live editing';

  @override
  String get sourceWriting => 'Source editing';

  @override
  String get liveWritingDetail =>
      'See formatting as you write, with common Markdown markers hidden.';

  @override
  String get sourceWritingDetail =>
      'Edit the original text with all Markdown markers visible.';

  @override
  String get optionalTitle => 'Title (optional)';

  @override
  String get suggestTitle => 'Suggest title';

  @override
  String get imageNote => 'Photo note';

  @override
  String get noteFallback => 'Note';

  @override
  String get editorMore => 'More';

  @override
  String get editorFind => 'Find';

  @override
  String get editorStats => 'Stats';

  @override
  String get editorPaste => 'Smart paste';

  @override
  String get editorTask => 'Checklist';

  @override
  String get editorStrike => 'Strikethrough';

  @override
  String get editorMath => 'Math';

  @override
  String get editorTable => 'Table';

  @override
  String get editorRule => 'Divider';

  @override
  String get editorFence => 'Code block';

  @override
  String get editorOrdered => 'Numbered list';

  @override
  String get editorIndent => 'Indent';

  @override
  String get editorOutdent => 'Outdent';

  @override
  String get startWriting => 'Start writing here…';

  @override
  String get heading => 'Heading';

  @override
  String get bold => 'Bold';

  @override
  String get italic => 'Italic';

  @override
  String get quote => 'Quote';

  @override
  String get list => 'List';

  @override
  String get link => 'Link';

  @override
  String get code => 'Code';

  @override
  String get image => 'Image';

  @override
  String get unsupportedWebViewPlatform =>
      'System WebView is unavailable on this platform. Turn off the Web reader in Settings.';

  @override
  String cannotRenderElement(String element) {
    return 'Could not render $element';
  }

  @override
  String get imageResourceMissing => 'Image resource not found';

  @override
  String get referencedResourceMissing => 'The referenced resource is missing';

  @override
  String get storageSection => 'Data & storage';

  @override
  String get clearCache => 'Clear cache';

  @override
  String get clearCacheSummary =>
      'Keeps documents, subscriptions, and settings';

  @override
  String get clearApplicationData => 'Clear all data';

  @override
  String get clearApplicationDataSummary =>
      'Deletes documents, subscriptions, and settings';

  @override
  String get clearCacheQuestion => 'Clear the cache?';

  @override
  String get iosClearCacheWarning =>
      'This clears cached reading layouts and cover previews. Documents, reading positions, bookmarks, subscriptions and settings will be kept.';

  @override
  String get clearCacheWarning =>
      'This is a dangerous operation. Temporary imports and cached files will be deleted; documents, subscriptions, and settings will remain.';

  @override
  String get clearApplicationDataQuestion => 'Clear all application data?';

  @override
  String get clearApplicationDataWarning =>
      'This dangerous operation cannot be undone. All documents, folders, RSS subscriptions, settings, and caches will be permanently deleted, and the app will close.';

  @override
  String get cacheCleared => 'Cache cleared';

  @override
  String get storageOperationFailed => 'The operation failed. Try again later.';

  @override
  String get createSampleDocument => 'Open sample document';

  @override
  String get emptyLibraryNote =>
      'Write a Markdown note, import files from your device, or open a sample document to preview the reading layout.';

  @override
  String get emptySourcesNote =>
      'Tap the button below to add an HTTPS feed. Fetched XML is cached locally.';

  @override
  String get justNow => 'Just now';

  @override
  String todayAt(String time) {
    return 'Today $time';
  }

  @override
  String get yesterday => 'Yesterday';

  @override
  String get reduceMotionShort => 'Minimize transitions and decorative motion';

  @override
  String get fpsDisplayShort => 'Show live FPS badge at top-right';

  @override
  String get inkModeShort => 'Grayscale display with tap-to-turn pages';

  @override
  String get webReaderShort =>
      'Native layout when off; WebView for HTML when on';

  @override
  String readingProgressPercent(int percent) {
    return '$percent% read';
  }

  @override
  String documentReadingProgress(int percent) {
    return '$percent% read';
  }

  @override
  String documentCreatedAt(String time) {
    return 'Created $time';
  }

  @override
  String documentImportedAt(String time) {
    return 'Imported $time';
  }

  @override
  String documentAddedAt(String time) {
    return 'Added $time';
  }

  @override
  String documentEditedAt(String time) {
    return 'Edited $time';
  }

  @override
  String get readingCompleted => 'Finished';

  @override
  String get rssReaderTitle => 'Reader mode';

  @override
  String get rssTextOnlyMode => 'Text only';

  @override
  String get rssWithImagesMode => 'With images';

  @override
  String get rssSwitchToTextOnly => 'Text only';

  @override
  String get rssSwitchToWithImages => 'Show images';

  @override
  String get rssTextOnlyEnabled => 'Switched to text-only mode';

  @override
  String get rssImagesEnabled => 'Article images restored';

  @override
  String get rssExtractingBody => 'Extracting article text…';

  @override
  String get rssDeepExtractingBody => 'Running deep Reader Mode extraction…';

  @override
  String get rssDeepExtractAction => 'Deep extract';

  @override
  String get rssRefreshExtractAction => 'Re-extract';

  @override
  String get rssOpenInBrowser => 'Browser';

  @override
  String get rssSaveToLibrary => 'Save to library';

  @override
  String get rssSavingToLibrary => 'Saving to library...';

  @override
  String get rssUpdatingLibraryCopy => 'Updating library copy...';

  @override
  String rssSavingImagesProgress(int completed, int total) {
    return 'Downloading images ($completed/$total)...';
  }

  @override
  String get rssExtractMenu => 'Extract';

  @override
  String get rssFontSize => 'Text size';

  @override
  String get rssSavedToLibrary => 'Saved to library';

  @override
  String rssSavedToLibraryPartialImages(int count) {
    return 'Saved to library; $count image(s) could not be saved offline';
  }

  @override
  String rssLibraryCopyUpdatedPartialImages(int count) {
    return 'Library copy updated; $count image(s) could not be saved offline';
  }

  @override
  String get rssSaveImagesLocally => 'Save RSS images locally';

  @override
  String get rssSaveImagesLocallyShort =>
      'Download article images for offline reading';

  @override
  String get rssSaveImagesLocallyDescription =>
      'When enabled, saving an RSS article to your library downloads its images into the local document package so they remain viewable completely offline. Turn off to keep remote links and save storage.';

  @override
  String get rssSaveToLibraryFailed => 'Failed to save to library';

  @override
  String get rssSummaryFallbackNotice =>
      'Could not extract the full page automatically. Showing the feed summary.';

  @override
  String get rssEmptyArticleNotice =>
      'No article preview available. Open the original link in your browser.';

  @override
  String get rssRetryExtract => 'Retry';

  @override
  String get rssOriginCache => 'Cached';

  @override
  String get rssOriginFeedFull => 'Feed full text';

  @override
  String get rssOriginReader => 'Reader mode';

  @override
  String get rssOriginDeepReader => 'Deep extract';

  @override
  String get rssOriginSummary => 'Summary';

  @override
  String get rssIncreaseFontSize => 'Larger';

  @override
  String get rssDecreaseFontSize => 'Smaller';

  @override
  String get rssResetFontSize => 'Reset';

  @override
  String get rssImageLoadFailed => 'Failed to load image';

  @override
  String get rssStatusConnecting => 'Connecting…';

  @override
  String rssStatusDownloading(int percent) {
    return 'Updating $percent%';
  }

  @override
  String rssStatusDownloadingTotal(int percent, String size) {
    return '$percent% ($size)';
  }

  @override
  String rssStatusDownloadingReceived(int percent, String size) {
    return '$percent% ($size)';
  }

  @override
  String get rssStatusUpdating => 'Updating…';

  @override
  String get rssStatusParsing => 'Processing articles…';

  @override
  String get rssStatusUpdated => 'Updated';

  @override
  String get rssOpenInLibrary => 'Open in library';

  @override
  String get rssUpdateLibraryCopy => 'Update copy';

  @override
  String get rssLibraryCopyUpdated => 'Library copy updated';

  @override
  String get rssEditWarningTitle => 'Edit RSS-linked document?';

  @override
  String get rssEditWarningBody =>
      'This document was saved from an RSS feed. Saving changes will remove its RSS link so future RSS updates won\'t overwrite your edits. Continue editing?';

  @override
  String get imageCompression => 'Image compression';

  @override
  String get imageCompressionOriginal => 'Original (no compression)';

  @override
  String get imageCompressionOriginalDescription =>
      'Keep original images untouched; uses more storage';

  @override
  String get imageCompressionHigh => 'High quality (90%)';

  @override
  String get imageCompressionHighDescription =>
      'Near-lossless quality with smaller file size';

  @override
  String get imageCompressionBalanced => 'Balanced (75%)';

  @override
  String get imageCompressionBalancedDescription =>
      'Balanced clarity and storage (recommended)';

  @override
  String get imageCompressionCompact => 'Compact (60%)';

  @override
  String get imageCompressionCompactDescription =>
      'Maximum storage savings for image-heavy libraries';

  @override
  String get networkPolicy => 'Network policy';

  @override
  String get networkPolicyHeadline => 'Local-first, transparent networking';

  @override
  String get networkPolicySummary =>
      'Moyue contains no analytics, ads, or cloud account tracking. Below is every online endpoint the app may contact and why. Outside update checks and actions you trigger, the app does not make background network requests.';

  @override
  String get networkBuiltInSection => 'Built-in endpoints';

  @override
  String get networkUserTriggeredSection =>
      'Triggered by your content & actions';

  @override
  String get networkUpdateCheckTitle => 'App update check';

  @override
  String get networkUpdateCheckTrigger => 'Launch or manual check (Android)';

  @override
  String get networkUpdateCheckReason =>
      'Fetches release metadata, release notes, and enforcement flags to prompt for new or required versions at launch or on demand. No device identifiers, account info, or local documents are sent.';

  @override
  String get networkRssFeedTitle => 'RSS feed fetch';

  @override
  String get networkRssFeedEndpoint => 'RSS / Atom feed URLs you add';

  @override
  String get networkRssFeedTrigger => 'Adding or refreshing feeds';

  @override
  String get networkRssFeedReason =>
      'Downloads feed XML to update your article list and cache entries locally. Only URLs you subscribe to are contacted.';

  @override
  String get networkFeedIconTitle => 'Feed site icons';

  @override
  String get networkFeedIconEndpoint =>
      'Feed icon URLs, site /favicon.ico, /apple-touch-icon.png, and homepage <head>';

  @override
  String get networkFeedIconTrigger => 'Loading feed icons';

  @override
  String get networkFeedIconReason =>
      'Fetches and caches site icons locally so your subscription list is easier to scan.';

  @override
  String get networkRssExtractTitle => 'RSS full-text extraction';

  @override
  String get networkRssExtractEndpoint =>
      'Original article URLs from RSS entries';

  @override
  String get networkRssExtractTrigger => 'Opening or deep-extracting articles';

  @override
  String get networkRssExtractReason =>
      'Fetches the source web page when a feed only includes a summary, extracting readable article content locally.';

  @override
  String get networkRemoteImagesTitle => 'Remote images & offline saving';

  @override
  String get networkRemoteImagesEndpoint =>
      'Remote http(s):// image URLs referenced in Markdown, HTML, or RSS';

  @override
  String get networkRemoteImagesTrigger => 'Viewing or saving offline';

  @override
  String get networkRemoteImagesReason =>
      'Displays linked images while reading or downloads them locally when saving RSS articles to your library.';

  @override
  String get networkRemoteMediaTitle => 'Remote audio & video playback';

  @override
  String get networkRemoteMediaEndpoint =>
      'Remote http(s):// audio and video URLs referenced in Markdown, HTML, or RSS';

  @override
  String get networkRemoteMediaTrigger =>
      'Loading video poster or playing media';

  @override
  String get networkRemoteMediaReason =>
      'Streams linked audio and video inside the reader and fetches the first video frame as a poster. Only URLs in your documents are contacted; background playback uses system media session APIs without uploading playback history.';

  @override
  String get networkWebViewResourcesTitle =>
      'HTML WebView resources & local loopback';

  @override
  String get networkWebViewResourcesEndpoint =>
      'External styles/media declared in HTML documents, plus device-only http://127.0.0.1:<port>/';

  @override
  String get networkWebViewResourcesTrigger => 'Opening HTML in WebView mode';

  @override
  String get networkWebViewResourcesReason =>
      'When WebView HTML rendering is enabled, the system WebView loads remote assets referenced by the page; bundled local styles and media are served over a loopback-only 127.0.0.1 port that never leaves your device.';

  @override
  String get networkExternalLinksTitle => 'External links';

  @override
  String get networkExternalLinksEndpoint =>
      'Article links, release download pages, repository links, and open-source homepages you tap';

  @override
  String get networkExternalLinksTrigger => 'When you tap a link';

  @override
  String get networkExternalLinksReason =>
      'Hands the URL to your system browser without proxying or tracking.';

  @override
  String get exportingShareImage => 'Exporting image…';

  @override
  String exportingShareImageProgress(int current, int total) {
    return 'Exporting image ($current/$total)…';
  }

  @override
  String get importingPackage => 'Reading document package…';

  @override
  String get importInspecting => 'Checking package…';

  @override
  String get importExtracting => 'Extracting files';

  @override
  String get importDocuments => 'Processing documents';

  @override
  String get importResources => 'Processing resources';

  @override
  String get importSaving => 'Saving documents…';

  @override
  String get importMoving => 'Moving into folder';

  @override
  String get importSlow => 'Import is taking longer than usual';

  @override
  String get importStalled => 'Import may have stopped responding';

  @override
  String get importCancelling => 'Cancelling import…';

  @override
  String get importCancelled => 'Import cancelled';

  @override
  String get importTimedOut => 'Import timed out and was cancelled';

  @override
  String get importTimeoutStopping => 'Import timed out. Cancelling…';

  @override
  String get importBusy => 'Another package is being imported';

  @override
  String get hideKeyboard => 'Hide keyboard';

  @override
  String get allUpdates => 'All updates';

  @override
  String get editRssSubscription => 'Edit subscription';

  @override
  String get refreshThisSource => 'Refresh feed';

  @override
  String get copySubscriptionAddress => 'Copy feed URL';

  @override
  String get subscriptionAddressCopied => 'Feed URL copied';

  @override
  String get rssSourceActions => 'Feed actions';

  @override
  String get rssSectionToday => 'Today';

  @override
  String get rssSectionYesterday => 'Yesterday';

  @override
  String get rssSectionEarlier => 'Earlier';

  @override
  String get rssRefreshFailedShort => 'Update failed';

  @override
  String get rssEditAddressAction => 'Edit URL';

  @override
  String get rssPullToRefreshFeed => 'Pull down to refresh this feed';

  @override
  String get viewMoreUpdates => 'View more updates';

  @override
  String viewMoreMatchingArticles(int count) {
    return 'View all $count matching articles';
  }

  @override
  String get searchArticles => 'Search articles';

  @override
  String get importSucceeded => 'Imported successfully';

  @override
  String importMultipleSucceeded(int count) {
    return 'Imported $count files';
  }

  @override
  String importPartiallySucceeded(int succeeded, int failed) {
    return 'Imported $succeeded, failed $failed';
  }

  @override
  String get importFailedPlain => 'Import failed';

  @override
  String importingFilesProgress(int current, int total) {
    return 'Importing ($current/$total)…';
  }

  @override
  String get guideSkip => 'Skip';

  @override
  String get guidePrevious => 'Back';

  @override
  String get guideNext => 'Next';

  @override
  String get guideStartUsing => 'Done';

  @override
  String get guideGotIt => 'Got it';

  @override
  String get guideHomeCreateTitle => 'Create & import';

  @override
  String get guideHomeCreateBody =>
      'Tap or long press the add button. Works inside folders too.';

  @override
  String get guideHomeTapTag => 'Tap';

  @override
  String get guideHomeTapDesc => 'New document, folder, or batch import';

  @override
  String get guideHomeLongPressTag => 'Hold';

  @override
  String get guideHomeLongPressDesc => 'Open Markdown editor directly';

  @override
  String get guideHomeSelectTitle => 'Hold to select';

  @override
  String get guideHomeSelectBody =>
      'Long press any item to select, tap more to multi-select, or keep holding to drag.';

  @override
  String get guideHomeSelectSampleDoc => 'Reading list';

  @override
  String get guideHomeSelectHintLeft =>
      'Drag to the bottom bar to move or delete';

  @override
  String get guideHomeDragTitle => 'Drag to organize';

  @override
  String get guideHomeDragBody =>
      'Drop onto a folder to file it, or between items to reorder.';

  @override
  String get guideHomeDragSampleFolder => 'Reading notes';

  @override
  String get guideHomeDragDropBadge => 'Move in';

  @override
  String get guideHomeDragSampleBook => 'Walden';

  @override
  String get guideHomeDragDragging => 'Drop to file';

  @override
  String get guideEpubPrevTitle => 'Previous';

  @override
  String get guideEpubPrevDesc => 'Tap or swipe right';

  @override
  String get guideEpubMenuTitle => 'Toolbar';

  @override
  String get guideEpubMenuDesc => 'Tap center to toggle';

  @override
  String get guideEpubNextTitle => 'Next';

  @override
  String get guideEpubNextDesc => 'Tap or swipe left';

  @override
  String get guideEpubFooterTip =>
      'Use the bottom bar for contents, bookmarks, layout, and progress';

  @override
  String get guideEditorTopTitle => 'Top action bar';

  @override
  String get guideEditorTopBody =>
      'Tap or slide across to switch undo, redo, more, preview, and done.';

  @override
  String get guideEditorTopSlideTag => 'Slide';

  @override
  String get guideEditorTopSlideDesc =>
      'Glide across buttons with the glass lens';

  @override
  String get guideEditorTopMoreTag => 'More';

  @override
  String get guideEditorTopMoreDesc => 'Find and replace, word count, and mode';

  @override
  String get guideEditorDockTitle => 'Scrollable format bar';

  @override
  String get guideEditorDockBody =>
      'Sits above the keyboard while writing. Scroll horizontally for headings, tables, code, and math.';

  @override
  String get guideEditorDockSwipeHint => 'Scroll';

  @override
  String get guideEditorDockListNote =>
      'Inside a list, a floating indent control appears above the bar.';

  @override
  String get guideFolderRenameTitle => 'Tap title to rename';

  @override
  String get guideFolderRenameBody =>
      'Tap the folder name at the top to rename it anytime, including subfolders.';

  @override
  String get leftHandedMode => 'Left-handed mode';

  @override
  String get leftHandedModeShort =>
      'Cluster primary actions left and widen left page-turn zone';

  @override
  String get leftHandedModeDescription =>
      'Moves the bottom primary action to the lower-left, gathers top-bar actions and search on the left, widens the left tap zone for turning pages forward, and docks floating media and lightbox close controls on the left while preserving left-aligned reading order.';
}
