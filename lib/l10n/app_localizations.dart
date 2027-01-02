import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @playAudio.
  ///
  /// In en, this message translates to:
  /// **'Play audio'**
  String get playAudio;

  /// No description provided for @playVideo.
  ///
  /// In en, this message translates to:
  /// **'Play video'**
  String get playVideo;

  /// No description provided for @pauseMedia.
  ///
  /// In en, this message translates to:
  /// **'Pause playback'**
  String get pauseMedia;

  /// No description provided for @playbackSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get playbackSpeed;

  /// No description provided for @audioLabel.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get audioLabel;

  /// No description provided for @audioPlaying.
  ///
  /// In en, this message translates to:
  /// **'Playing'**
  String get audioPlaying;

  /// No description provided for @audioPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get audioPaused;

  /// No description provided for @audioBuffering.
  ///
  /// In en, this message translates to:
  /// **'Buffering…'**
  String get audioBuffering;

  /// No description provided for @audioTapToPlay.
  ///
  /// In en, this message translates to:
  /// **'Tap to play'**
  String get audioTapToPlay;

  /// No description provided for @audioFailedTapToRetry.
  ///
  /// In en, this message translates to:
  /// **'Playback failed, tap to retry'**
  String get audioFailedTapToRetry;

  /// No description provided for @enterFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Enter fullscreen'**
  String get enterFullscreen;

  /// No description provided for @exitFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Exit fullscreen'**
  String get exitFullscreen;

  /// No description provided for @muteAudio.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get muteAudio;

  /// No description provided for @unmuteAudio.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get unmuteAudio;

  /// No description provided for @rewind10s.
  ///
  /// In en, this message translates to:
  /// **'Rewind 10 seconds'**
  String get rewind10s;

  /// No description provided for @forward10s.
  ///
  /// In en, this message translates to:
  /// **'Forward 10 seconds'**
  String get forward10s;

  /// No description provided for @tuckFloatingPlayer.
  ///
  /// In en, this message translates to:
  /// **'Tuck to edge'**
  String get tuckFloatingPlayer;

  /// No description provided for @expandFloatingPlayer.
  ///
  /// In en, this message translates to:
  /// **'Expand player'**
  String get expandFloatingPlayer;

  /// No description provided for @jumpToMediaPosition.
  ///
  /// In en, this message translates to:
  /// **'Jump to position'**
  String get jumpToMediaPosition;

  /// No description provided for @closeFloatingPlayer.
  ///
  /// In en, this message translates to:
  /// **'Close player'**
  String get closeFloatingPlayer;

  /// No description provided for @mediaPlaybackFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not play. Check your connection or the file format.'**
  String get mediaPlaybackFailed;

  /// The localized application name
  ///
  /// In en, this message translates to:
  /// **'Moyue'**
  String get appName;

  /// No description provided for @readingTab.
  ///
  /// In en, this message translates to:
  /// **'Reading'**
  String get readingTab;

  /// No description provided for @subscriptionsTab.
  ///
  /// In en, this message translates to:
  /// **'Subscriptions'**
  String get subscriptionsTab;

  /// No description provided for @settingsTab.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTab;

  /// No description provided for @createOrImport.
  ///
  /// In en, this message translates to:
  /// **'Create or import'**
  String get createOrImport;

  /// No description provided for @addSubscription.
  ///
  /// In en, this message translates to:
  /// **'Add subscription'**
  String get addSubscription;

  /// No description provided for @aboutMoyue.
  ///
  /// In en, this message translates to:
  /// **'About Moyue'**
  String get aboutMoyue;

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// No description provided for @updateChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking for updates…'**
  String get updateChecking;

  /// No description provided for @updateCurrentVersion.
  ///
  /// In en, this message translates to:
  /// **'Installed version'**
  String get updateCurrentVersion;

  /// No description provided for @updateRemoteVersion.
  ///
  /// In en, this message translates to:
  /// **'Latest published version'**
  String get updateRemoteVersion;

  /// No description provided for @updateBuildNumber.
  ///
  /// In en, this message translates to:
  /// **'Build {buildNumber}'**
  String updateBuildNumber(int buildNumber);

  /// No description provided for @updateAlreadyLatest.
  ///
  /// In en, this message translates to:
  /// **'You’re on the latest version.'**
  String get updateAlreadyLatest;

  /// No description provided for @updateAvailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get updateAvailableTitle;

  /// No description provided for @updateAvailable.
  ///
  /// In en, this message translates to:
  /// **'A new version is available.'**
  String get updateAvailable;

  /// No description provided for @updateReleaseNotesTitle.
  ///
  /// In en, this message translates to:
  /// **'What’s new'**
  String get updateReleaseNotesTitle;

  /// No description provided for @updateReleaseUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Release information is currently unavailable.'**
  String get updateReleaseUnavailable;

  /// No description provided for @updateCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not check for updates. Please try again.'**
  String get updateCheckFailed;

  /// No description provided for @updateRequiredTitle.
  ///
  /// In en, this message translates to:
  /// **'Update required'**
  String get updateRequiredTitle;

  /// No description provided for @updateMinimumBuild.
  ///
  /// In en, this message translates to:
  /// **'Update to build {buildNumber} or later to continue using Moyue.'**
  String updateMinimumBuild(int buildNumber);

  /// No description provided for @updateDownload.
  ///
  /// In en, this message translates to:
  /// **'Go to download'**
  String get updateDownload;

  /// No description provided for @pressBackAgain.
  ///
  /// In en, this message translates to:
  /// **'Press back again to exit'**
  String get pressBackAgain;

  /// No description provided for @fileImported.
  ///
  /// In en, this message translates to:
  /// **'Imported {fileName}'**
  String fileImported(String fileName);

  /// No description provided for @fileImportFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not import {fileName}: {error}'**
  String fileImportFailed(String fileName, String error);

  /// No description provided for @retryOperation.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retryOperation;

  /// No description provided for @operationRetryHint.
  ///
  /// In en, this message translates to:
  /// **'Please try again.'**
  String get operationRetryHint;

  /// No description provided for @importFileUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Could not open the file. Share it again or import a local copy.'**
  String get importFileUnreadable;

  /// No description provided for @libraryLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the library.'**
  String get libraryLoadFailed;

  /// No description provided for @deleteOperationFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete the selected items. Please try again.'**
  String get deleteOperationFailed;

  /// No description provided for @deletePartiallyFailed.
  ///
  /// In en, this message translates to:
  /// **'Deleted {completed} items. Could not confirm deletion of {failed} items.'**
  String deletePartiallyFailed(int completed, int failed);

  /// No description provided for @packageTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This package exceeds the import size or file count limit. Try a smaller package.'**
  String get packageTooLarge;

  /// No description provided for @invalidDocumentPackage.
  ///
  /// In en, this message translates to:
  /// **'This package is damaged or uses an unsupported format. Download it again or export a new copy.'**
  String get invalidDocumentPackage;

  /// No description provided for @encryptedDocumentPackage.
  ///
  /// In en, this message translates to:
  /// **'Encrypted packages are unsupported. Extract the package and import an unencrypted copy.'**
  String get encryptedDocumentPackage;

  /// No description provided for @packageNeedsTwoFiles.
  ///
  /// In en, this message translates to:
  /// **'The package must contain at least two files.'**
  String get packageNeedsTwoFiles;

  /// No description provided for @packageNeedsDocument.
  ///
  /// In en, this message translates to:
  /// **'The package must contain a Markdown or HTML document.'**
  String get packageNeedsDocument;

  /// No description provided for @unsupportedPackageEntry.
  ///
  /// In en, this message translates to:
  /// **'The package contains an unsupported file type. Remove it and try again.'**
  String get unsupportedPackageEntry;

  /// No description provided for @duplicateFolderName.
  ///
  /// In en, this message translates to:
  /// **'A folder with this name already exists here. Choose another name.'**
  String get duplicateFolderName;

  /// No description provided for @documentDestinationMissing.
  ///
  /// In en, this message translates to:
  /// **'A file or folder is no longer available. Refresh the library and select it again.'**
  String get documentDestinationMissing;

  /// No description provided for @invalidFolderMove.
  ///
  /// In en, this message translates to:
  /// **'A folder cannot be moved into itself or one of its subfolders.'**
  String get invalidFolderMove;

  /// No description provided for @emptyFolderExport.
  ///
  /// In en, this message translates to:
  /// **'Add a document to the folder before exporting it.'**
  String get emptyFolderExport;

  /// No description provided for @exportPackageTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The export is too large. Share fewer items at a time.'**
  String get exportPackageTooLarge;

  /// No description provided for @editorSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Save failed. Edits are still here.'**
  String get editorSaveFailed;

  /// No description provided for @editorImageTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The image exceeds 8 MB. Choose a smaller image.'**
  String get editorImageTooLarge;

  /// No description provided for @rssStoredFeedsFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load saved subscriptions.'**
  String get rssStoredFeedsFailed;

  /// No description provided for @rssFeedNotFound.
  ///
  /// In en, this message translates to:
  /// **'The feed was not found. Check its address.'**
  String get rssFeedNotFound;

  /// No description provided for @rssFeedAccessDenied.
  ///
  /// In en, this message translates to:
  /// **'The site denied access to this feed.'**
  String get rssFeedAccessDenied;

  /// No description provided for @rssFeedServerError.
  ///
  /// In en, this message translates to:
  /// **'The feed server could not complete the request. Try again later.'**
  String get rssFeedServerError;

  /// No description provided for @rssFeedTimeout.
  ///
  /// In en, this message translates to:
  /// **'The request timed out. Please try again.'**
  String get rssFeedTimeout;

  /// No description provided for @rssFeedTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The feed exceeds the 8 MB download limit.'**
  String get rssFeedTooLarge;

  /// No description provided for @rssFeedInvalid.
  ///
  /// In en, this message translates to:
  /// **'This address did not return a valid RSS or Atom feed.'**
  String get rssFeedInvalid;

  /// No description provided for @rssFeedNetworkError.
  ///
  /// In en, this message translates to:
  /// **'Could not connect to the feed. Check your connection and retry.'**
  String get rssFeedNetworkError;

  /// No description provided for @htmlLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load this HTML document.'**
  String get htmlLoadFailed;

  /// No description provided for @openNativeReader.
  ///
  /// In en, this message translates to:
  /// **'Open in the native reader'**
  String get openNativeReader;

  /// No description provided for @cannotOpenLink.
  ///
  /// In en, this message translates to:
  /// **'Could not open this link.'**
  String get cannotOpenLink;

  /// No description provided for @shareImageTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This document is too long to share as one image. Share it as a file or text.'**
  String get shareImageTooLarge;

  /// No description provided for @shareImageRetryAsFile.
  ///
  /// In en, this message translates to:
  /// **'Could not create the share image. Try again or share the file.'**
  String get shareImageRetryAsFile;

  /// No description provided for @documentReadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not read this document. Check that the file exists, then retry.'**
  String get documentReadFailed;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @displaySection.
  ///
  /// In en, this message translates to:
  /// **'Appearance & paper'**
  String get displaySection;

  /// No description provided for @typographySection.
  ///
  /// In en, this message translates to:
  /// **'Type & size'**
  String get typographySection;

  /// No description provided for @generalSection.
  ///
  /// In en, this message translates to:
  /// **'Interaction & language'**
  String get generalSection;

  /// No description provided for @readingSection.
  ///
  /// In en, this message translates to:
  /// **'Reading & content'**
  String get readingSection;

  /// No description provided for @debugSection.
  ///
  /// In en, this message translates to:
  /// **'Developer & diagnostics'**
  String get debugSection;

  /// No description provided for @appColors.
  ///
  /// In en, this message translates to:
  /// **'Accent color'**
  String get appColors;

  /// No description provided for @liquidGlass.
  ///
  /// In en, this message translates to:
  /// **'Liquid glass'**
  String get liquidGlass;

  /// No description provided for @liquidGlassDescription.
  ///
  /// In en, this message translates to:
  /// **'Adjust translucency and liquid fusion'**
  String get liquidGlassDescription;

  /// No description provided for @liquidGlassTranslucency.
  ///
  /// In en, this message translates to:
  /// **'Translucency'**
  String get liquidGlassTranslucency;

  /// No description provided for @liquidGlassFusion.
  ///
  /// In en, this message translates to:
  /// **'Liquid fusion'**
  String get liquidGlassFusion;

  /// No description provided for @liquidGlassFusionDescription.
  ///
  /// In en, this message translates to:
  /// **'Nearby glass edges flow together and widen where you press.'**
  String get liquidGlassFusionDescription;

  /// No description provided for @liquidGlassFusionPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused while reduce motion is on'**
  String get liquidGlassFusionPaused;

  /// No description provided for @glassPresetClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get glassPresetClear;

  /// No description provided for @glassPresetSoft.
  ///
  /// In en, this message translates to:
  /// **'Soft'**
  String get glassPresetSoft;

  /// No description provided for @glassPresetFrosted.
  ///
  /// In en, this message translates to:
  /// **'Frosted'**
  String get glassPresetFrosted;

  /// No description provided for @paperAppearance.
  ///
  /// In en, this message translates to:
  /// **'Paper appearance'**
  String get paperAppearance;

  /// No description provided for @paperStyleDaolin.
  ///
  /// In en, this message translates to:
  /// **'Book paper'**
  String get paperStyleDaolin;

  /// No description provided for @paperStyleCotton.
  ///
  /// In en, this message translates to:
  /// **'Cotton'**
  String get paperStyleCotton;

  /// No description provided for @paperStyleXuan.
  ///
  /// In en, this message translates to:
  /// **'Xuan paper'**
  String get paperStyleXuan;

  /// No description provided for @paperTextureStrength.
  ///
  /// In en, this message translates to:
  /// **'Texture strength'**
  String get paperTextureStrength;

  /// No description provided for @monetColors.
  ///
  /// In en, this message translates to:
  /// **'Monet colors'**
  String get monetColors;

  /// No description provided for @customColor.
  ///
  /// In en, this message translates to:
  /// **'Custom color'**
  String get customColor;

  /// No description provided for @appColorsDescription.
  ///
  /// In en, this message translates to:
  /// **'Choose the accent for buttons, selections, and notices. Supported Android devices can follow the wallpaper; otherwise use a preset or the color picker.'**
  String get appColorsDescription;

  /// No description provided for @iosAppColorsDescription.
  ///
  /// In en, this message translates to:
  /// **'Use a preset or the color picker to choose the accent for buttons, selections, and notices.'**
  String get iosAppColorsDescription;

  /// No description provided for @useSystemMonet.
  ///
  /// In en, this message translates to:
  /// **'Use wallpaper Monet colors'**
  String get useSystemMonet;

  /// No description provided for @monetUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Monet colors are unavailable on this system. A custom color will be used.'**
  String get monetUnavailable;

  /// No description provided for @customAppColor.
  ///
  /// In en, this message translates to:
  /// **'Custom app color'**
  String get customAppColor;

  /// No description provided for @nightMode.
  ///
  /// In en, this message translates to:
  /// **'Night mode'**
  String get nightMode;

  /// No description provided for @followSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get followSystem;

  /// No description provided for @followSystemThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Automatically follow the system light or dark appearance'**
  String get followSystemThemeDescription;

  /// No description provided for @lightMode.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get lightMode;

  /// No description provided for @lightModeDescription.
  ///
  /// In en, this message translates to:
  /// **'Always use the light paper appearance'**
  String get lightModeDescription;

  /// No description provided for @darkMode.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get darkMode;

  /// No description provided for @darkModeDescription.
  ///
  /// In en, this message translates to:
  /// **'Always use the low-light night appearance'**
  String get darkModeDescription;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @systemPreferredLanguage.
  ///
  /// In en, this message translates to:
  /// **'Use the system preferred language'**
  String get systemPreferredLanguage;

  /// No description provided for @chinese.
  ///
  /// In en, this message translates to:
  /// **'中文'**
  String get chinese;

  /// No description provided for @simplifiedChinese.
  ///
  /// In en, this message translates to:
  /// **'Simplified Chinese'**
  String get simplifiedChinese;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @sansSerifFont.
  ///
  /// In en, this message translates to:
  /// **'Font style'**
  String get sansSerifFont;

  /// No description provided for @systemSans.
  ///
  /// In en, this message translates to:
  /// **'System font'**
  String get systemSans;

  /// No description provided for @claudeStyleSans.
  ///
  /// In en, this message translates to:
  /// **'Serif'**
  String get claudeStyleSans;

  /// No description provided for @roundedSans.
  ///
  /// In en, this message translates to:
  /// **'Rounded sans-serif'**
  String get roundedSans;

  /// No description provided for @systemFontDescription.
  ///
  /// In en, this message translates to:
  /// **'Follow the system typeface for the best compatibility'**
  String get systemFontDescription;

  /// No description provided for @serifFontDescription.
  ///
  /// In en, this message translates to:
  /// **'A more expressive and aesthetically refined bookish serif typeface'**
  String get serifFontDescription;

  /// No description provided for @roundedFontDescription.
  ///
  /// In en, this message translates to:
  /// **'A soft, modern rounded sans-serif typeface'**
  String get roundedFontDescription;

  /// No description provided for @inkMode.
  ///
  /// In en, this message translates to:
  /// **'Ink mode'**
  String get inkMode;

  /// No description provided for @unavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get unavailable;

  /// No description provided for @inkModeDescription.
  ///
  /// In en, this message translates to:
  /// **'Give the app a grayscale, e-ink look. When reading Markdown, tap the left or right edge of the screen to turn the page.\n\nTurning Ink Mode on or off requires restarting Moyue. Your display settings are saved.'**
  String get inkModeDescription;

  /// No description provided for @iosInkModeRestartDescription.
  ///
  /// In en, this message translates to:
  /// **'After saving, swipe up on Moyue in the app switcher and reopen it. Your font, text size and color preferences will be kept.'**
  String get iosInkModeRestartDescription;

  /// No description provided for @iosInkModePending.
  ///
  /// In en, this message translates to:
  /// **'Applies after restart'**
  String get iosInkModePending;

  /// No description provided for @inkModeRestartDescription.
  ///
  /// In en, this message translates to:
  /// **'Switching ink mode restarts Moyue. Your font, size, color, and reader-style preferences are preserved and return when ink mode is disabled.'**
  String get inkModeRestartDescription;

  /// No description provided for @inkModeSavedRestartManually.
  ///
  /// In en, this message translates to:
  /// **'Ink mode was saved. Reopen Moyue to apply it everywhere.'**
  String get inkModeSavedRestartManually;

  /// No description provided for @managedByInkMode.
  ///
  /// In en, this message translates to:
  /// **'Managed by ink mode'**
  String get managedByInkMode;

  /// No description provided for @managedByInkModeDescription.
  ///
  /// In en, this message translates to:
  /// **'Ink mode is using its dedicated matte e-ink palette, system serif typeface, flat ink chrome, and book typography. Your saved choices remain intact and return after ink mode is disabled.'**
  String get managedByInkModeDescription;

  /// No description provided for @inkTypeface.
  ///
  /// In en, this message translates to:
  /// **'System serif'**
  String get inkTypeface;

  /// No description provided for @inkPaperPalette.
  ///
  /// In en, this message translates to:
  /// **'16-level ink palette'**
  String get inkPaperPalette;

  /// No description provided for @inkReaderStyle.
  ///
  /// In en, this message translates to:
  /// **'Ink reader style'**
  String get inkReaderStyle;

  /// No description provided for @softwareFontSize.
  ///
  /// In en, this message translates to:
  /// **'Font size'**
  String get softwareFontSize;

  /// No description provided for @fontSizeDescription.
  ///
  /// In en, this message translates to:
  /// **'Adjust the interface text size across Moyue. The current choice is {percent}%, and applying it requires a restart.'**
  String fontSizeDescription(int percent);

  /// No description provided for @iosFontSizeDescription.
  ///
  /// In en, this message translates to:
  /// **'Interface text size is set to {percent}%. Tap Apply to update it immediately.'**
  String iosFontSizeDescription(int percent);

  /// No description provided for @restartRequired.
  ///
  /// In en, this message translates to:
  /// **'Restart Moyue'**
  String get restartRequired;

  /// No description provided for @restartRequiredDescription.
  ///
  /// In en, this message translates to:
  /// **'Moyue will restart after applying the new app font size so every page updates consistently.'**
  String get restartRequiredDescription;

  /// No description provided for @fontSavedRestartManually.
  ///
  /// In en, this message translates to:
  /// **'Font size saved. Reopen Moyue to apply it everywhere.'**
  String get fontSavedRestartManually;

  /// No description provided for @reduceMotion.
  ///
  /// In en, this message translates to:
  /// **'Reduce motion'**
  String get reduceMotion;

  /// No description provided for @reduceMotionDescription.
  ///
  /// In en, this message translates to:
  /// **'Reduce page transitions, sheet animations, and decorative motion for a calmer interface without changing how reading or controls work.'**
  String get reduceMotionDescription;

  /// No description provided for @enabled.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get enabled;

  /// No description provided for @disabled.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get disabled;

  /// No description provided for @webReader.
  ///
  /// In en, this message translates to:
  /// **'HTML web engine'**
  String get webReader;

  /// No description provided for @webReaderDescription.
  ///
  /// In en, this message translates to:
  /// **'By default, the native layout engine renders both Markdown and HTML for lighter performance and Ink Mode support. Turn on to use the system WebView for HTML with complex styling or scripts; Markdown always uses the native renderer.'**
  String get webReaderDescription;

  /// No description provided for @markdownRenderingStyle.
  ///
  /// In en, this message translates to:
  /// **'Text color theme'**
  String get markdownRenderingStyle;

  /// No description provided for @moyueAdaptiveMarkdownTheme.
  ///
  /// In en, this message translates to:
  /// **'Moyue adaptive'**
  String get moyueAdaptiveMarkdownTheme;

  /// No description provided for @moyueAdaptiveMarkdownThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Follow the app appearance and active color scheme for a unified reading surface'**
  String get moyueAdaptiveMarkdownThemeDescription;

  /// No description provided for @warmPaperMarkdownTheme.
  ///
  /// In en, this message translates to:
  /// **'Warm paper'**
  String get warmPaperMarkdownTheme;

  /// No description provided for @warmPaperMarkdownThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'A low-glare warm paper surface with brown-black body text'**
  String get warmPaperMarkdownThemeDescription;

  /// No description provided for @githubLightMarkdownThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'A clear and restrained light technical-document palette'**
  String get githubLightMarkdownThemeDescription;

  /// No description provided for @githubDarkMarkdownThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'A low-luminance dark surface with crisp blue links'**
  String get githubDarkMarkdownThemeDescription;

  /// No description provided for @solarizedLightMarkdownThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'The classic warm Solarized light reading palette'**
  String get solarizedLightMarkdownThemeDescription;

  /// No description provided for @solarizedDarkMarkdownThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'The classic deep-cyan, low-contrast Solarized dark palette'**
  String get solarizedDarkMarkdownThemeDescription;

  /// No description provided for @codeBlockAppearance.
  ///
  /// In en, this message translates to:
  /// **'Code color theme'**
  String get codeBlockAppearance;

  /// No description provided for @vscodeAutomaticTheme.
  ///
  /// In en, this message translates to:
  /// **'VS Code automatic'**
  String get vscodeAutomaticTheme;

  /// No description provided for @vscodeAutomaticThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Use VS Code Light+ or Dark+ with the app appearance'**
  String get vscodeAutomaticThemeDescription;

  /// No description provided for @vscodeLightThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Classic light VS Code syntax highlighting'**
  String get vscodeLightThemeDescription;

  /// No description provided for @vscodeDarkThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Classic dark VS Code syntax highlighting'**
  String get vscodeDarkThemeDescription;

  /// No description provided for @monokaiThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'The highly recognizable dark Monokai token palette'**
  String get monokaiThemeDescription;

  /// No description provided for @monokaiDimmedThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'A lower-luminance, less intense Monokai variant'**
  String get monokaiDimmedThemeDescription;

  /// No description provided for @solarizedCodeThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Low-contrast, eye-friendly Solarized syntax colors'**
  String get solarizedCodeThemeDescription;

  /// No description provided for @kimbieThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Dark syntax highlighting built on warm brown tones'**
  String get kimbieThemeDescription;

  /// No description provided for @tomorrowThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Classic high-contrast tokens on a deep blue surface'**
  String get tomorrowThemeDescription;

  /// No description provided for @highContrastCodeThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Strong token-to-background separation for accessibility'**
  String get highContrastCodeThemeDescription;

  /// No description provided for @communityCodeThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'The {themeName} syntax palette from the editor theme ecosystem'**
  String communityCodeThemeDescription(String themeName);

  /// No description provided for @copyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get copyCode;

  /// No description provided for @codeCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get codeCopied;

  /// No description provided for @fpsDisplay.
  ///
  /// In en, this message translates to:
  /// **'FPS display'**
  String get fpsDisplay;

  /// No description provided for @hidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden'**
  String get hidden;

  /// No description provided for @apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @applyAndRestart.
  ///
  /// In en, this message translates to:
  /// **'Apply and restart'**
  String get applyAndRestart;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @aboutTagline.
  ///
  /// In en, this message translates to:
  /// **'A calm, eye-friendly Markdown, HTML, and RSS reader'**
  String get aboutTagline;

  /// No description provided for @author.
  ///
  /// In en, this message translates to:
  /// **'Author'**
  String get author;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// No description provided for @versionUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Could not read version information'**
  String get versionUnavailable;

  /// No description provided for @versionLoading.
  ///
  /// In en, this message translates to:
  /// **'Reading version information…'**
  String get versionLoading;

  /// No description provided for @openSourceLicenses.
  ///
  /// In en, this message translates to:
  /// **'Open-source licenses'**
  String get openSourceLicenses;

  /// No description provided for @internalBuildVersion.
  ///
  /// In en, this message translates to:
  /// **'Internal version'**
  String get internalBuildVersion;

  /// No description provided for @projectSource.
  ///
  /// In en, this message translates to:
  /// **'Moyue source code'**
  String get projectSource;

  /// No description provided for @thirdPartyOpenSource.
  ///
  /// In en, this message translates to:
  /// **'Third-party open-source projects'**
  String get thirdPartyOpenSource;

  /// No description provided for @bundledLicenseNotices.
  ///
  /// In en, this message translates to:
  /// **'Full license texts'**
  String get bundledLicenseNotices;

  /// No description provided for @bundledLicenseNoticesDescription.
  ///
  /// In en, this message translates to:
  /// **'Read the license and copyright notices bundled with the app'**
  String get bundledLicenseNoticesDescription;

  /// No description provided for @closeSearch.
  ///
  /// In en, this message translates to:
  /// **'Close search'**
  String get closeSearch;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @renameFolder.
  ///
  /// In en, this message translates to:
  /// **'Rename folder'**
  String get renameFolder;

  /// No description provided for @newMarkdown.
  ///
  /// In en, this message translates to:
  /// **'New Markdown'**
  String get newMarkdown;

  /// No description provided for @newFolder.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get newFolder;

  /// No description provided for @importFileOrPackage.
  ///
  /// In en, this message translates to:
  /// **'Import file or document package'**
  String get importFileOrPackage;

  /// No description provided for @supportedFileFormats.
  ///
  /// In en, this message translates to:
  /// **'Supported file formats'**
  String get supportedFileFormats;

  /// No description provided for @supportedFiles.
  ///
  /// In en, this message translates to:
  /// **'Supported files'**
  String get supportedFiles;

  /// No description provided for @supportedFilesDescription.
  ///
  /// In en, this message translates to:
  /// **'Supports md, html, htm, zip, moyue, epub, and txt.\nPackages need 2+ files, including a document; styles, scripts, images, and videos are allowed. More than 2 documents creates a folder.'**
  String get supportedFilesDescription;

  /// No description provided for @gotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt;

  /// No description provided for @selectedItems.
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String selectedItems(int count);

  /// No description provided for @searchDocuments.
  ///
  /// In en, this message translates to:
  /// **'Search documents'**
  String get searchDocuments;

  /// No description provided for @shareSelectedItems.
  ///
  /// In en, this message translates to:
  /// **'Share selected items'**
  String get shareSelectedItems;

  /// No description provided for @deleteSelectedItems.
  ///
  /// In en, this message translates to:
  /// **'Delete selected items'**
  String get deleteSelectedItems;

  /// No description provided for @libraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Reading'**
  String get libraryTitle;

  /// No description provided for @moveFailed.
  ///
  /// In en, this message translates to:
  /// **'Move failed'**
  String get moveFailed;

  /// No description provided for @movePartial.
  ///
  /// In en, this message translates to:
  /// **'Moved {completed} items. {remaining} items remain unconfirmed.'**
  String movePartial(int completed, int remaining);

  /// No description provided for @movedToDestination.
  ///
  /// In en, this message translates to:
  /// **'Moved to \"{destination}\"'**
  String movedToDestination(String destination);

  /// No description provided for @movedItemsToDestination.
  ///
  /// In en, this message translates to:
  /// **'Moved {count} items to \"{destination}\"'**
  String movedItemsToDestination(int count, String destination);

  /// No description provided for @shareFailed.
  ///
  /// In en, this message translates to:
  /// **'Share failed'**
  String get shareFailed;

  /// No description provided for @deleteItemsQuestion.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} items?'**
  String deleteItemsQuestion(int count);

  /// No description provided for @deleteItemsWarning.
  ///
  /// In en, this message translates to:
  /// **'The selected documents will be removed from local storage. This cannot be undone.'**
  String get deleteItemsWarning;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @redo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get redo;

  /// No description provided for @folderCreateFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not create folder: {error}'**
  String folderCreateFailed(String error);

  /// No description provided for @documentTextLimit.
  ///
  /// In en, this message translates to:
  /// **'This file cannot exceed {limit} MB'**
  String documentTextLimit(int limit);

  /// No description provided for @importingBook.
  ///
  /// In en, this message translates to:
  /// **'Importing book…'**
  String get importingBook;

  /// No description provided for @chooseSupportedDocument.
  ///
  /// In en, this message translates to:
  /// **'Choose a .zip, .moyue, .md, .html, .htm, .epub, or .txt file'**
  String get chooseSupportedDocument;

  /// No description provided for @documentCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No documents} =1{1 document} other{{count} documents}}'**
  String documentCount(int count);

  /// No description provided for @emptyDirectory.
  ///
  /// In en, this message translates to:
  /// **'This folder is empty'**
  String get emptyDirectory;

  /// No description provided for @selectedItemActions.
  ///
  /// In en, this message translates to:
  /// **'Selected item actions'**
  String get selectedItemActions;

  /// No description provided for @newOrImportDocument.
  ///
  /// In en, this message translates to:
  /// **'Create or import a document'**
  String get newOrImportDocument;

  /// No description provided for @moveTo.
  ///
  /// In en, this message translates to:
  /// **'Move to…'**
  String get moveTo;

  /// No description provided for @shareEntireFolder.
  ///
  /// In en, this message translates to:
  /// **'Share entire folder (.moyue)'**
  String get shareEntireFolder;

  /// No description provided for @deleteProjectsQuestion.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} items?'**
  String deleteProjectsQuestion(int count);

  /// No description provided for @deleteFoldersWarning.
  ///
  /// In en, this message translates to:
  /// **'Selected folders and all documents and subfolders inside them will be deleted. This cannot be undone.'**
  String get deleteFoldersWarning;

  /// No description provided for @deleteDocumentsWarning.
  ///
  /// In en, this message translates to:
  /// **'Only selected documents will be deleted. Other folder content will remain.'**
  String get deleteDocumentsWarning;

  /// No description provided for @renameFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename folder'**
  String get renameFolderTitle;

  /// No description provided for @folderName.
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get folderName;

  /// No description provided for @createMarkdownFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not create Markdown: {error}'**
  String createMarkdownFailed(String error);

  /// No description provided for @readingHome.
  ///
  /// In en, this message translates to:
  /// **'Reading home'**
  String get readingHome;

  /// No description provided for @moveSelectedItems.
  ///
  /// In en, this message translates to:
  /// **'Move selected items'**
  String get moveSelectedItems;

  /// No description provided for @moveHere.
  ///
  /// In en, this message translates to:
  /// **'Move here'**
  String get moveHere;

  /// No description provided for @dragHomeShort.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get dragHomeShort;

  /// No description provided for @dragParentShort.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get dragParentShort;

  /// No description provided for @moreLocations.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get moreLocations;

  /// No description provided for @noSubfoldersHere.
  ///
  /// In en, this message translates to:
  /// **'No subfolders here'**
  String get noSubfoldersHere;

  /// No description provided for @noMatchingDocuments.
  ///
  /// In en, this message translates to:
  /// **'No matching documents'**
  String get noMatchingDocuments;

  /// No description provided for @noDocuments.
  ///
  /// In en, this message translates to:
  /// **'No documents yet'**
  String get noDocuments;

  /// No description provided for @tryAnotherKeyword.
  ///
  /// In en, this message translates to:
  /// **'Try another keyword'**
  String get tryAnotherKeyword;

  /// No description provided for @importFile.
  ///
  /// In en, this message translates to:
  /// **'Import file'**
  String get importFile;

  /// No description provided for @searchSubscriptions.
  ///
  /// In en, this message translates to:
  /// **'Search subscriptions or articles'**
  String get searchSubscriptions;

  /// No description provided for @deleteSelectedSubscriptions.
  ///
  /// In en, this message translates to:
  /// **'Delete selected subscriptions'**
  String get deleteSelectedSubscriptions;

  /// No description provided for @subscriptionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Subscriptions'**
  String get subscriptionsTitle;

  /// No description provided for @subscriptionCountRefresh.
  ///
  /// In en, this message translates to:
  /// **'{count} sources, pull to refresh'**
  String subscriptionCountRefresh(int count);

  /// No description provided for @sourcesSection.
  ///
  /// In en, this message translates to:
  /// **'Sources'**
  String get sourcesSection;

  /// No description provided for @latestArticles.
  ///
  /// In en, this message translates to:
  /// **'Latest articles'**
  String get latestArticles;

  /// No description provided for @searchResults.
  ///
  /// In en, this message translates to:
  /// **'Search results'**
  String get searchResults;

  /// No description provided for @refreshSourceFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh {name}: {error}'**
  String refreshSourceFailed(String name, String error);

  /// No description provided for @articleHasNoLink.
  ///
  /// In en, this message translates to:
  /// **'This article has no link to open'**
  String get articleHasNoLink;

  /// No description provided for @addSubscriptionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not add subscription: {error}'**
  String addSubscriptionFailed(String error);

  /// No description provided for @deleteSubscriptionsQuestion.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} subscriptions?'**
  String deleteSubscriptionsQuestion(int count);

  /// No description provided for @deleteSubscriptionsWarning.
  ///
  /// In en, this message translates to:
  /// **'Selected sources and their saved RSS files will be deleted.'**
  String get deleteSubscriptionsWarning;

  /// No description provided for @addRssSubscription.
  ///
  /// In en, this message translates to:
  /// **'Add RSS subscription'**
  String get addRssSubscription;

  /// No description provided for @subscriptionAddress.
  ///
  /// In en, this message translates to:
  /// **'Subscription URL'**
  String get subscriptionAddress;

  /// No description provided for @optionalName.
  ///
  /// In en, this message translates to:
  /// **'Name (optional)'**
  String get optionalName;

  /// No description provided for @invalidHttpsAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a complete HTTPS subscription URL'**
  String get invalidHttpsAddress;

  /// No description provided for @noMatchingSubscriptions.
  ///
  /// In en, this message translates to:
  /// **'No matching subscriptions'**
  String get noMatchingSubscriptions;

  /// No description provided for @noSubscriptions.
  ///
  /// In en, this message translates to:
  /// **'No subscriptions yet'**
  String get noSubscriptions;

  /// No description provided for @subscriptionsTryAnotherKeyword.
  ///
  /// In en, this message translates to:
  /// **'Try another keyword'**
  String get subscriptionsTryAnotherKeyword;

  /// No description provided for @untitledArticle.
  ///
  /// In en, this message translates to:
  /// **'Untitled article'**
  String get untitledArticle;

  /// No description provided for @unknownTime.
  ///
  /// In en, this message translates to:
  /// **'Unknown time'**
  String get unknownTime;

  /// No description provided for @minutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} min ago'**
  String minutesAgo(int count);

  /// No description provided for @hoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} hr ago'**
  String hoursAgo(int count);

  /// No description provided for @daysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} d ago'**
  String daysAgo(int count);

  /// No description provided for @noMatchingArticles.
  ///
  /// In en, this message translates to:
  /// **'No matching articles'**
  String get noMatchingArticles;

  /// No description provided for @pullToRefreshSources.
  ///
  /// In en, this message translates to:
  /// **'Pull to refresh subscriptions'**
  String get pullToRefreshSources;

  /// No description provided for @editMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Edit Markdown'**
  String get editMarkdown;

  /// No description provided for @editTxt.
  ///
  /// In en, this message translates to:
  /// **'Edit TXT'**
  String get editTxt;

  /// No description provided for @documentHasNoHeadings.
  ///
  /// In en, this message translates to:
  /// **'This document has no heading outline'**
  String get documentHasNoHeadings;

  /// No description provided for @tableOfContents.
  ///
  /// In en, this message translates to:
  /// **'Table of contents'**
  String get tableOfContents;

  /// No description provided for @chooseHeadingToJump.
  ///
  /// In en, this message translates to:
  /// **'Choose a heading to jump to it'**
  String get chooseHeadingToJump;

  /// No description provided for @shareDocumentFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not share document: {error}'**
  String shareDocumentFailed(String error);

  /// No description provided for @decreaseFontSize.
  ///
  /// In en, this message translates to:
  /// **'Decrease font size'**
  String get decreaseFontSize;

  /// No description provided for @increaseFontSize.
  ///
  /// In en, this message translates to:
  /// **'Increase font size'**
  String get increaseFontSize;

  /// No description provided for @shareDocument.
  ///
  /// In en, this message translates to:
  /// **'Share document'**
  String get shareDocument;

  /// No description provided for @shareMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Share Markdown'**
  String get shareMarkdown;

  /// No description provided for @shareTxt.
  ///
  /// In en, this message translates to:
  /// **'Share TXT'**
  String get shareTxt;

  /// No description provided for @chooseMarkdownShareFormat.
  ///
  /// In en, this message translates to:
  /// **'Share the file, plain text, or one image of the complete rendered document'**
  String get chooseMarkdownShareFormat;

  /// No description provided for @shareAsFile.
  ///
  /// In en, this message translates to:
  /// **'Share Markdown file'**
  String get shareAsFile;

  /// No description provided for @shareAsTxtFile.
  ///
  /// In en, this message translates to:
  /// **'Share TXT file'**
  String get shareAsTxtFile;

  /// No description provided for @shareAsText.
  ///
  /// In en, this message translates to:
  /// **'Share as plain text'**
  String get shareAsText;

  /// No description provided for @shareAsImage.
  ///
  /// In en, this message translates to:
  /// **'Share full rendered document as image'**
  String get shareAsImage;

  /// No description provided for @cannotCreateShareImage.
  ///
  /// In en, this message translates to:
  /// **'Could not create the share image'**
  String get cannotCreateShareImage;

  /// No description provided for @saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saving;

  /// No description provided for @draftQueued.
  ///
  /// In en, this message translates to:
  /// **'Draft added to the recovery queue'**
  String get draftQueued;

  /// No description provided for @autoSaved.
  ///
  /// In en, this message translates to:
  /// **'Autosaved'**
  String get autoSaved;

  /// No description provided for @characterCount.
  ///
  /// In en, this message translates to:
  /// **'{count} characters'**
  String characterCount(int count);

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get preview;

  /// No description provided for @continueEditing.
  ///
  /// In en, this message translates to:
  /// **'Continue editing'**
  String get continueEditing;

  /// No description provided for @imageImportSucceeded.
  ///
  /// In en, this message translates to:
  /// **'Image imported'**
  String get imageImportSucceeded;

  /// No description provided for @imageImportFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not import image'**
  String get imageImportFailed;

  /// No description provided for @editorReplace.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get editorReplace;

  /// No description provided for @editorReplaceAll.
  ///
  /// In en, this message translates to:
  /// **'Replace all'**
  String get editorReplaceAll;

  /// No description provided for @editorNoMatch.
  ///
  /// In en, this message translates to:
  /// **'No matches'**
  String get editorNoMatch;

  /// No description provided for @editorLines.
  ///
  /// In en, this message translates to:
  /// **'Lines'**
  String get editorLines;

  /// No description provided for @editorWords.
  ///
  /// In en, this message translates to:
  /// **'Words'**
  String get editorWords;

  /// No description provided for @editorMinutes.
  ///
  /// In en, this message translates to:
  /// **'Read time'**
  String get editorMinutes;

  /// No description provided for @editorChars.
  ///
  /// In en, this message translates to:
  /// **'Characters'**
  String get editorChars;

  /// No description provided for @editorAsTable.
  ///
  /// In en, this message translates to:
  /// **'Convert to a table'**
  String get editorAsTable;

  /// No description provided for @editorAsCode.
  ///
  /// In en, this message translates to:
  /// **'Convert to a code block'**
  String get editorAsCode;

  /// No description provided for @editorKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep original'**
  String get editorKeep;

  /// No description provided for @editorPasteError.
  ///
  /// In en, this message translates to:
  /// **'No usable clipboard content'**
  String get editorPasteError;

  /// No description provided for @editorLinkText.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get editorLinkText;

  /// No description provided for @editorCaption.
  ///
  /// In en, this message translates to:
  /// **'Image description'**
  String get editorCaption;

  /// No description provided for @editorLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language (optional)'**
  String get editorLanguage;

  /// No description provided for @editorCopySource.
  ///
  /// In en, this message translates to:
  /// **'Copy Markdown'**
  String get editorCopySource;

  /// No description provided for @editorCellBreak.
  ///
  /// In en, this message translates to:
  /// **'Cell break'**
  String get editorCellBreak;

  /// No description provided for @editorAddRow.
  ///
  /// In en, this message translates to:
  /// **'Add row'**
  String get editorAddRow;

  /// No description provided for @editorDeleteRow.
  ///
  /// In en, this message translates to:
  /// **'Delete row'**
  String get editorDeleteRow;

  /// No description provided for @editorAddColumn.
  ///
  /// In en, this message translates to:
  /// **'Add column'**
  String get editorAddColumn;

  /// No description provided for @editorDeleteColumn.
  ///
  /// In en, this message translates to:
  /// **'Delete column'**
  String get editorDeleteColumn;

  /// No description provided for @editorEncoding.
  ///
  /// In en, this message translates to:
  /// **'Encoding'**
  String get editorEncoding;

  /// No description provided for @editorEncodingRedecodeHint.
  ///
  /// In en, this message translates to:
  /// **'Re-decodes the original file with the selected encoding'**
  String get editorEncodingRedecodeHint;

  /// No description provided for @editorEncodingSaveHint.
  ///
  /// In en, this message translates to:
  /// **'Saves current edits with the selected encoding'**
  String get editorEncodingSaveHint;

  /// No description provided for @editorEncodingSwitched.
  ///
  /// In en, this message translates to:
  /// **'Switched to {encoding}'**
  String editorEncodingSwitched(Object encoding);

  /// No description provided for @editorEncodingSaveSet.
  ///
  /// In en, this message translates to:
  /// **'Save encoding set to {encoding}'**
  String editorEncodingSaveSet(Object encoding);

  /// No description provided for @editorTableHeader.
  ///
  /// In en, this message translates to:
  /// **'Column'**
  String get editorTableHeader;

  /// No description provided for @editorView.
  ///
  /// In en, this message translates to:
  /// **'View image'**
  String get editorView;

  /// No description provided for @editorReplaceImage.
  ///
  /// In en, this message translates to:
  /// **'Replace image'**
  String get editorReplaceImage;

  /// No description provided for @editorCopyAll.
  ///
  /// In en, this message translates to:
  /// **'Copy all'**
  String get editorCopyAll;

  /// No description provided for @editorMode.
  ///
  /// In en, this message translates to:
  /// **'Markdown editing mode'**
  String get editorMode;

  /// No description provided for @liveWriting.
  ///
  /// In en, this message translates to:
  /// **'Live editing'**
  String get liveWriting;

  /// No description provided for @sourceWriting.
  ///
  /// In en, this message translates to:
  /// **'Source editing'**
  String get sourceWriting;

  /// No description provided for @liveWritingDetail.
  ///
  /// In en, this message translates to:
  /// **'See formatting as you write, with common Markdown markers hidden.'**
  String get liveWritingDetail;

  /// No description provided for @sourceWritingDetail.
  ///
  /// In en, this message translates to:
  /// **'Edit the original text with all Markdown markers visible.'**
  String get sourceWritingDetail;

  /// No description provided for @optionalTitle.
  ///
  /// In en, this message translates to:
  /// **'Title (optional)'**
  String get optionalTitle;

  /// No description provided for @suggestTitle.
  ///
  /// In en, this message translates to:
  /// **'Suggest title'**
  String get suggestTitle;

  /// No description provided for @imageNote.
  ///
  /// In en, this message translates to:
  /// **'Photo note'**
  String get imageNote;

  /// No description provided for @noteFallback.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get noteFallback;

  /// No description provided for @editorMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get editorMore;

  /// No description provided for @editorFind.
  ///
  /// In en, this message translates to:
  /// **'Find'**
  String get editorFind;

  /// No description provided for @editorStats.
  ///
  /// In en, this message translates to:
  /// **'Stats'**
  String get editorStats;

  /// No description provided for @editorPaste.
  ///
  /// In en, this message translates to:
  /// **'Smart paste'**
  String get editorPaste;

  /// No description provided for @editorTask.
  ///
  /// In en, this message translates to:
  /// **'Checklist'**
  String get editorTask;

  /// No description provided for @editorStrike.
  ///
  /// In en, this message translates to:
  /// **'Strikethrough'**
  String get editorStrike;

  /// No description provided for @editorMath.
  ///
  /// In en, this message translates to:
  /// **'Math'**
  String get editorMath;

  /// No description provided for @editorTable.
  ///
  /// In en, this message translates to:
  /// **'Table'**
  String get editorTable;

  /// No description provided for @editorRule.
  ///
  /// In en, this message translates to:
  /// **'Divider'**
  String get editorRule;

  /// No description provided for @editorFence.
  ///
  /// In en, this message translates to:
  /// **'Code block'**
  String get editorFence;

  /// No description provided for @editorOrdered.
  ///
  /// In en, this message translates to:
  /// **'Numbered list'**
  String get editorOrdered;

  /// No description provided for @editorIndent.
  ///
  /// In en, this message translates to:
  /// **'Indent'**
  String get editorIndent;

  /// No description provided for @editorOutdent.
  ///
  /// In en, this message translates to:
  /// **'Outdent'**
  String get editorOutdent;

  /// No description provided for @startWriting.
  ///
  /// In en, this message translates to:
  /// **'Start writing here…'**
  String get startWriting;

  /// No description provided for @heading.
  ///
  /// In en, this message translates to:
  /// **'Heading'**
  String get heading;

  /// No description provided for @bold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get bold;

  /// No description provided for @italic.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get italic;

  /// No description provided for @quote.
  ///
  /// In en, this message translates to:
  /// **'Quote'**
  String get quote;

  /// No description provided for @list.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get list;

  /// No description provided for @link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// No description provided for @code.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get code;

  /// No description provided for @image.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get image;

  /// No description provided for @unsupportedWebViewPlatform.
  ///
  /// In en, this message translates to:
  /// **'System WebView is unavailable on this platform. Turn off the Web reader in Settings.'**
  String get unsupportedWebViewPlatform;

  /// No description provided for @cannotRenderElement.
  ///
  /// In en, this message translates to:
  /// **'Could not render {element}'**
  String cannotRenderElement(String element);

  /// No description provided for @imageResourceMissing.
  ///
  /// In en, this message translates to:
  /// **'Image resource not found'**
  String get imageResourceMissing;

  /// No description provided for @referencedResourceMissing.
  ///
  /// In en, this message translates to:
  /// **'The referenced resource is missing'**
  String get referencedResourceMissing;

  /// No description provided for @storageSection.
  ///
  /// In en, this message translates to:
  /// **'Data & storage'**
  String get storageSection;

  /// No description provided for @clearCache.
  ///
  /// In en, this message translates to:
  /// **'Clear cache'**
  String get clearCache;

  /// No description provided for @clearCacheSummary.
  ///
  /// In en, this message translates to:
  /// **'Keeps documents, subscriptions, and settings'**
  String get clearCacheSummary;

  /// No description provided for @clearApplicationData.
  ///
  /// In en, this message translates to:
  /// **'Clear all data'**
  String get clearApplicationData;

  /// No description provided for @clearApplicationDataSummary.
  ///
  /// In en, this message translates to:
  /// **'Deletes documents, subscriptions, and settings'**
  String get clearApplicationDataSummary;

  /// No description provided for @clearCacheQuestion.
  ///
  /// In en, this message translates to:
  /// **'Clear the cache?'**
  String get clearCacheQuestion;

  /// No description provided for @iosClearCacheWarning.
  ///
  /// In en, this message translates to:
  /// **'This clears cached reading layouts and cover previews. Documents, reading positions, bookmarks, subscriptions and settings will be kept.'**
  String get iosClearCacheWarning;

  /// No description provided for @clearCacheWarning.
  ///
  /// In en, this message translates to:
  /// **'This is a dangerous operation. Temporary imports and cached files will be deleted; documents, subscriptions, and settings will remain.'**
  String get clearCacheWarning;

  /// No description provided for @clearApplicationDataQuestion.
  ///
  /// In en, this message translates to:
  /// **'Clear all application data?'**
  String get clearApplicationDataQuestion;

  /// No description provided for @clearApplicationDataWarning.
  ///
  /// In en, this message translates to:
  /// **'This dangerous operation cannot be undone. All documents, folders, RSS subscriptions, settings, and caches will be permanently deleted, and the app will close.'**
  String get clearApplicationDataWarning;

  /// No description provided for @cacheCleared.
  ///
  /// In en, this message translates to:
  /// **'Cache cleared'**
  String get cacheCleared;

  /// No description provided for @storageOperationFailed.
  ///
  /// In en, this message translates to:
  /// **'The operation failed. Try again later.'**
  String get storageOperationFailed;

  /// No description provided for @createSampleDocument.
  ///
  /// In en, this message translates to:
  /// **'Open sample document'**
  String get createSampleDocument;

  /// No description provided for @emptyLibraryNote.
  ///
  /// In en, this message translates to:
  /// **'Write a Markdown note, import files from your device, or open a sample document to preview the reading layout.'**
  String get emptyLibraryNote;

  /// No description provided for @emptySourcesNote.
  ///
  /// In en, this message translates to:
  /// **'Tap the button below to add an HTTPS feed. Fetched XML is cached locally.'**
  String get emptySourcesNote;

  /// No description provided for @justNow.
  ///
  /// In en, this message translates to:
  /// **'Just now'**
  String get justNow;

  /// No description provided for @todayAt.
  ///
  /// In en, this message translates to:
  /// **'Today {time}'**
  String todayAt(String time);

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @reduceMotionShort.
  ///
  /// In en, this message translates to:
  /// **'Minimize transitions and decorative motion'**
  String get reduceMotionShort;

  /// No description provided for @fpsDisplayShort.
  ///
  /// In en, this message translates to:
  /// **'Show live FPS badge at top-right'**
  String get fpsDisplayShort;

  /// No description provided for @inkModeShort.
  ///
  /// In en, this message translates to:
  /// **'Grayscale display with tap-to-turn pages'**
  String get inkModeShort;

  /// No description provided for @webReaderShort.
  ///
  /// In en, this message translates to:
  /// **'Native layout when off; WebView for HTML when on'**
  String get webReaderShort;

  /// No description provided for @readingProgressPercent.
  ///
  /// In en, this message translates to:
  /// **'{percent}% read'**
  String readingProgressPercent(int percent);

  /// No description provided for @documentReadingProgress.
  ///
  /// In en, this message translates to:
  /// **'{percent}% read'**
  String documentReadingProgress(int percent);

  /// No description provided for @documentCreatedAt.
  ///
  /// In en, this message translates to:
  /// **'Created {time}'**
  String documentCreatedAt(String time);

  /// No description provided for @documentImportedAt.
  ///
  /// In en, this message translates to:
  /// **'Imported {time}'**
  String documentImportedAt(String time);

  /// No description provided for @documentAddedAt.
  ///
  /// In en, this message translates to:
  /// **'Added {time}'**
  String documentAddedAt(String time);

  /// No description provided for @documentEditedAt.
  ///
  /// In en, this message translates to:
  /// **'Edited {time}'**
  String documentEditedAt(String time);

  /// No description provided for @readingCompleted.
  ///
  /// In en, this message translates to:
  /// **'Finished'**
  String get readingCompleted;

  /// No description provided for @rssReaderTitle.
  ///
  /// In en, this message translates to:
  /// **'Reader mode'**
  String get rssReaderTitle;

  /// No description provided for @rssTextOnlyMode.
  ///
  /// In en, this message translates to:
  /// **'Text only'**
  String get rssTextOnlyMode;

  /// No description provided for @rssWithImagesMode.
  ///
  /// In en, this message translates to:
  /// **'With images'**
  String get rssWithImagesMode;

  /// No description provided for @rssSwitchToTextOnly.
  ///
  /// In en, this message translates to:
  /// **'Text only'**
  String get rssSwitchToTextOnly;

  /// No description provided for @rssSwitchToWithImages.
  ///
  /// In en, this message translates to:
  /// **'Show images'**
  String get rssSwitchToWithImages;

  /// No description provided for @rssTextOnlyEnabled.
  ///
  /// In en, this message translates to:
  /// **'Switched to text-only mode'**
  String get rssTextOnlyEnabled;

  /// No description provided for @rssImagesEnabled.
  ///
  /// In en, this message translates to:
  /// **'Article images restored'**
  String get rssImagesEnabled;

  /// No description provided for @rssExtractingBody.
  ///
  /// In en, this message translates to:
  /// **'Extracting article text…'**
  String get rssExtractingBody;

  /// No description provided for @rssDeepExtractingBody.
  ///
  /// In en, this message translates to:
  /// **'Running deep Reader Mode extraction…'**
  String get rssDeepExtractingBody;

  /// No description provided for @rssDeepExtractAction.
  ///
  /// In en, this message translates to:
  /// **'Deep extract'**
  String get rssDeepExtractAction;

  /// No description provided for @rssRefreshExtractAction.
  ///
  /// In en, this message translates to:
  /// **'Re-extract'**
  String get rssRefreshExtractAction;

  /// No description provided for @rssOpenInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get rssOpenInBrowser;

  /// No description provided for @rssSaveToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Save to library'**
  String get rssSaveToLibrary;

  /// No description provided for @rssSavingToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Saving to library...'**
  String get rssSavingToLibrary;

  /// No description provided for @rssUpdatingLibraryCopy.
  ///
  /// In en, this message translates to:
  /// **'Updating library copy...'**
  String get rssUpdatingLibraryCopy;

  /// No description provided for @rssSavingImagesProgress.
  ///
  /// In en, this message translates to:
  /// **'Downloading images ({completed}/{total})...'**
  String rssSavingImagesProgress(int completed, int total);

  /// No description provided for @rssExtractMenu.
  ///
  /// In en, this message translates to:
  /// **'Extract'**
  String get rssExtractMenu;

  /// No description provided for @rssFontSize.
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get rssFontSize;

  /// No description provided for @rssSavedToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Saved to library'**
  String get rssSavedToLibrary;

  /// No description provided for @rssSavedToLibraryPartialImages.
  ///
  /// In en, this message translates to:
  /// **'Saved to library; {count} image(s) could not be saved offline'**
  String rssSavedToLibraryPartialImages(int count);

  /// No description provided for @rssLibraryCopyUpdatedPartialImages.
  ///
  /// In en, this message translates to:
  /// **'Library copy updated; {count} image(s) could not be saved offline'**
  String rssLibraryCopyUpdatedPartialImages(int count);

  /// No description provided for @rssSaveImagesLocally.
  ///
  /// In en, this message translates to:
  /// **'Save RSS images locally'**
  String get rssSaveImagesLocally;

  /// No description provided for @rssSaveImagesLocallyShort.
  ///
  /// In en, this message translates to:
  /// **'Download article images for offline reading'**
  String get rssSaveImagesLocallyShort;

  /// No description provided for @rssSaveImagesLocallyDescription.
  ///
  /// In en, this message translates to:
  /// **'When enabled, saving an RSS article to your library downloads its images into the local document package so they remain viewable completely offline. Turn off to keep remote links and save storage.'**
  String get rssSaveImagesLocallyDescription;

  /// No description provided for @rssSaveToLibraryFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to save to library'**
  String get rssSaveToLibraryFailed;

  /// No description provided for @rssSummaryFallbackNotice.
  ///
  /// In en, this message translates to:
  /// **'Could not extract the full page automatically. Showing the feed summary.'**
  String get rssSummaryFallbackNotice;

  /// No description provided for @rssEmptyArticleNotice.
  ///
  /// In en, this message translates to:
  /// **'No article preview available. Open the original link in your browser.'**
  String get rssEmptyArticleNotice;

  /// No description provided for @rssRetryExtract.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get rssRetryExtract;

  /// No description provided for @rssOriginCache.
  ///
  /// In en, this message translates to:
  /// **'Cached'**
  String get rssOriginCache;

  /// No description provided for @rssOriginFeedFull.
  ///
  /// In en, this message translates to:
  /// **'Feed full text'**
  String get rssOriginFeedFull;

  /// No description provided for @rssOriginReader.
  ///
  /// In en, this message translates to:
  /// **'Reader mode'**
  String get rssOriginReader;

  /// No description provided for @rssOriginDeepReader.
  ///
  /// In en, this message translates to:
  /// **'Deep extract'**
  String get rssOriginDeepReader;

  /// No description provided for @rssOriginSummary.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get rssOriginSummary;

  /// No description provided for @rssIncreaseFontSize.
  ///
  /// In en, this message translates to:
  /// **'Larger'**
  String get rssIncreaseFontSize;

  /// No description provided for @rssDecreaseFontSize.
  ///
  /// In en, this message translates to:
  /// **'Smaller'**
  String get rssDecreaseFontSize;

  /// No description provided for @rssResetFontSize.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get rssResetFontSize;

  /// No description provided for @rssImageLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load image'**
  String get rssImageLoadFailed;

  /// No description provided for @rssStatusConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get rssStatusConnecting;

  /// No description provided for @rssStatusDownloading.
  ///
  /// In en, this message translates to:
  /// **'Updating {percent}%'**
  String rssStatusDownloading(int percent);

  /// No description provided for @rssStatusDownloadingTotal.
  ///
  /// In en, this message translates to:
  /// **'{percent}% ({size})'**
  String rssStatusDownloadingTotal(int percent, String size);

  /// No description provided for @rssStatusDownloadingReceived.
  ///
  /// In en, this message translates to:
  /// **'{percent}% ({size})'**
  String rssStatusDownloadingReceived(int percent, String size);

  /// No description provided for @rssStatusUpdating.
  ///
  /// In en, this message translates to:
  /// **'Updating…'**
  String get rssStatusUpdating;

  /// No description provided for @rssStatusParsing.
  ///
  /// In en, this message translates to:
  /// **'Processing articles…'**
  String get rssStatusParsing;

  /// No description provided for @rssStatusUpdated.
  ///
  /// In en, this message translates to:
  /// **'Updated'**
  String get rssStatusUpdated;

  /// No description provided for @rssOpenInLibrary.
  ///
  /// In en, this message translates to:
  /// **'Open in library'**
  String get rssOpenInLibrary;

  /// No description provided for @rssUpdateLibraryCopy.
  ///
  /// In en, this message translates to:
  /// **'Update copy'**
  String get rssUpdateLibraryCopy;

  /// No description provided for @rssLibraryCopyUpdated.
  ///
  /// In en, this message translates to:
  /// **'Library copy updated'**
  String get rssLibraryCopyUpdated;

  /// No description provided for @rssEditWarningTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit RSS-linked document?'**
  String get rssEditWarningTitle;

  /// No description provided for @rssEditWarningBody.
  ///
  /// In en, this message translates to:
  /// **'This document was saved from an RSS feed. Saving changes will remove its RSS link so future RSS updates won\'t overwrite your edits. Continue editing?'**
  String get rssEditWarningBody;

  /// No description provided for @imageCompression.
  ///
  /// In en, this message translates to:
  /// **'Image compression'**
  String get imageCompression;

  /// No description provided for @imageCompressionOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original (no compression)'**
  String get imageCompressionOriginal;

  /// No description provided for @imageCompressionOriginalDescription.
  ///
  /// In en, this message translates to:
  /// **'Keep original images untouched; uses more storage'**
  String get imageCompressionOriginalDescription;

  /// No description provided for @imageCompressionHigh.
  ///
  /// In en, this message translates to:
  /// **'High quality (90%)'**
  String get imageCompressionHigh;

  /// No description provided for @imageCompressionHighDescription.
  ///
  /// In en, this message translates to:
  /// **'Near-lossless quality with smaller file size'**
  String get imageCompressionHighDescription;

  /// No description provided for @imageCompressionBalanced.
  ///
  /// In en, this message translates to:
  /// **'Balanced (75%)'**
  String get imageCompressionBalanced;

  /// No description provided for @imageCompressionBalancedDescription.
  ///
  /// In en, this message translates to:
  /// **'Balanced clarity and storage (recommended)'**
  String get imageCompressionBalancedDescription;

  /// No description provided for @imageCompressionCompact.
  ///
  /// In en, this message translates to:
  /// **'Compact (60%)'**
  String get imageCompressionCompact;

  /// No description provided for @imageCompressionCompactDescription.
  ///
  /// In en, this message translates to:
  /// **'Maximum storage savings for image-heavy libraries'**
  String get imageCompressionCompactDescription;

  /// No description provided for @networkPolicy.
  ///
  /// In en, this message translates to:
  /// **'Network policy'**
  String get networkPolicy;

  /// No description provided for @networkPolicyHeadline.
  ///
  /// In en, this message translates to:
  /// **'Local-first, transparent networking'**
  String get networkPolicyHeadline;

  /// No description provided for @networkPolicySummary.
  ///
  /// In en, this message translates to:
  /// **'Moyue contains no analytics, ads, or cloud account tracking. Below is every online endpoint the app may contact and why. Outside update checks and actions you trigger, the app does not make background network requests.'**
  String get networkPolicySummary;

  /// No description provided for @networkBuiltInSection.
  ///
  /// In en, this message translates to:
  /// **'Built-in endpoints'**
  String get networkBuiltInSection;

  /// No description provided for @networkUserTriggeredSection.
  ///
  /// In en, this message translates to:
  /// **'Triggered by your content & actions'**
  String get networkUserTriggeredSection;

  /// No description provided for @networkUpdateCheckTitle.
  ///
  /// In en, this message translates to:
  /// **'App update check'**
  String get networkUpdateCheckTitle;

  /// No description provided for @networkUpdateCheckTrigger.
  ///
  /// In en, this message translates to:
  /// **'Launch or manual check (Android)'**
  String get networkUpdateCheckTrigger;

  /// No description provided for @networkUpdateCheckReason.
  ///
  /// In en, this message translates to:
  /// **'Fetches release metadata, release notes, and enforcement flags to prompt for new or required versions at launch or on demand. No device identifiers, account info, or local documents are sent.'**
  String get networkUpdateCheckReason;

  /// No description provided for @networkRssFeedTitle.
  ///
  /// In en, this message translates to:
  /// **'RSS feed fetch'**
  String get networkRssFeedTitle;

  /// No description provided for @networkRssFeedEndpoint.
  ///
  /// In en, this message translates to:
  /// **'RSS / Atom feed URLs you add'**
  String get networkRssFeedEndpoint;

  /// No description provided for @networkRssFeedTrigger.
  ///
  /// In en, this message translates to:
  /// **'Adding or refreshing feeds'**
  String get networkRssFeedTrigger;

  /// No description provided for @networkRssFeedReason.
  ///
  /// In en, this message translates to:
  /// **'Downloads feed XML to update your article list and cache entries locally. Only URLs you subscribe to are contacted.'**
  String get networkRssFeedReason;

  /// No description provided for @networkFeedIconTitle.
  ///
  /// In en, this message translates to:
  /// **'Feed site icons'**
  String get networkFeedIconTitle;

  /// No description provided for @networkFeedIconEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Feed icon URLs, site /favicon.ico, /apple-touch-icon.png, and homepage <head>'**
  String get networkFeedIconEndpoint;

  /// No description provided for @networkFeedIconTrigger.
  ///
  /// In en, this message translates to:
  /// **'Loading feed icons'**
  String get networkFeedIconTrigger;

  /// No description provided for @networkFeedIconReason.
  ///
  /// In en, this message translates to:
  /// **'Fetches and caches site icons locally so your subscription list is easier to scan.'**
  String get networkFeedIconReason;

  /// No description provided for @networkRssExtractTitle.
  ///
  /// In en, this message translates to:
  /// **'RSS full-text extraction'**
  String get networkRssExtractTitle;

  /// No description provided for @networkRssExtractEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Original article URLs from RSS entries'**
  String get networkRssExtractEndpoint;

  /// No description provided for @networkRssExtractTrigger.
  ///
  /// In en, this message translates to:
  /// **'Opening or deep-extracting articles'**
  String get networkRssExtractTrigger;

  /// No description provided for @networkRssExtractReason.
  ///
  /// In en, this message translates to:
  /// **'Fetches the source web page when a feed only includes a summary, extracting readable article content locally.'**
  String get networkRssExtractReason;

  /// No description provided for @networkRemoteImagesTitle.
  ///
  /// In en, this message translates to:
  /// **'Remote images & offline saving'**
  String get networkRemoteImagesTitle;

  /// No description provided for @networkRemoteImagesEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Remote http(s):// image URLs referenced in Markdown, HTML, or RSS'**
  String get networkRemoteImagesEndpoint;

  /// No description provided for @networkRemoteImagesTrigger.
  ///
  /// In en, this message translates to:
  /// **'Viewing or saving offline'**
  String get networkRemoteImagesTrigger;

  /// No description provided for @networkRemoteImagesReason.
  ///
  /// In en, this message translates to:
  /// **'Displays linked images while reading or downloads them locally when saving RSS articles to your library.'**
  String get networkRemoteImagesReason;

  /// No description provided for @networkRemoteMediaTitle.
  ///
  /// In en, this message translates to:
  /// **'Remote audio & video playback'**
  String get networkRemoteMediaTitle;

  /// No description provided for @networkRemoteMediaEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Remote http(s):// audio and video URLs referenced in Markdown, HTML, or RSS'**
  String get networkRemoteMediaEndpoint;

  /// No description provided for @networkRemoteMediaTrigger.
  ///
  /// In en, this message translates to:
  /// **'Loading video poster or playing media'**
  String get networkRemoteMediaTrigger;

  /// No description provided for @networkRemoteMediaReason.
  ///
  /// In en, this message translates to:
  /// **'Streams linked audio and video inside the reader and fetches the first video frame as a poster. Only URLs in your documents are contacted; background playback uses system media session APIs without uploading playback history.'**
  String get networkRemoteMediaReason;

  /// No description provided for @networkWebViewResourcesTitle.
  ///
  /// In en, this message translates to:
  /// **'HTML WebView resources & local loopback'**
  String get networkWebViewResourcesTitle;

  /// No description provided for @networkWebViewResourcesEndpoint.
  ///
  /// In en, this message translates to:
  /// **'External styles/media declared in HTML documents, plus device-only http://127.0.0.1:<port>/'**
  String get networkWebViewResourcesEndpoint;

  /// No description provided for @networkWebViewResourcesTrigger.
  ///
  /// In en, this message translates to:
  /// **'Opening HTML in WebView mode'**
  String get networkWebViewResourcesTrigger;

  /// No description provided for @networkWebViewResourcesReason.
  ///
  /// In en, this message translates to:
  /// **'When WebView HTML rendering is enabled, the system WebView loads remote assets referenced by the page; bundled local styles and media are served over a loopback-only 127.0.0.1 port that never leaves your device.'**
  String get networkWebViewResourcesReason;

  /// No description provided for @networkExternalLinksTitle.
  ///
  /// In en, this message translates to:
  /// **'External links'**
  String get networkExternalLinksTitle;

  /// No description provided for @networkExternalLinksEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Article links, release download pages, repository links, and open-source homepages you tap'**
  String get networkExternalLinksEndpoint;

  /// No description provided for @networkExternalLinksTrigger.
  ///
  /// In en, this message translates to:
  /// **'When you tap a link'**
  String get networkExternalLinksTrigger;

  /// No description provided for @networkExternalLinksReason.
  ///
  /// In en, this message translates to:
  /// **'Hands the URL to your system browser without proxying or tracking.'**
  String get networkExternalLinksReason;

  /// No description provided for @exportingShareImage.
  ///
  /// In en, this message translates to:
  /// **'Exporting image…'**
  String get exportingShareImage;

  /// No description provided for @exportingShareImageProgress.
  ///
  /// In en, this message translates to:
  /// **'Exporting image ({current}/{total})…'**
  String exportingShareImageProgress(int current, int total);

  /// No description provided for @importingPackage.
  ///
  /// In en, this message translates to:
  /// **'Reading document package…'**
  String get importingPackage;

  /// No description provided for @importInspecting.
  ///
  /// In en, this message translates to:
  /// **'Checking package…'**
  String get importInspecting;

  /// No description provided for @importExtracting.
  ///
  /// In en, this message translates to:
  /// **'Extracting files'**
  String get importExtracting;

  /// No description provided for @importDocuments.
  ///
  /// In en, this message translates to:
  /// **'Processing documents'**
  String get importDocuments;

  /// No description provided for @importResources.
  ///
  /// In en, this message translates to:
  /// **'Processing resources'**
  String get importResources;

  /// No description provided for @importSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving documents…'**
  String get importSaving;

  /// No description provided for @importMoving.
  ///
  /// In en, this message translates to:
  /// **'Moving into folder'**
  String get importMoving;

  /// No description provided for @importSlow.
  ///
  /// In en, this message translates to:
  /// **'Import is taking longer than usual'**
  String get importSlow;

  /// No description provided for @importStalled.
  ///
  /// In en, this message translates to:
  /// **'Import may have stopped responding'**
  String get importStalled;

  /// No description provided for @importCancelling.
  ///
  /// In en, this message translates to:
  /// **'Cancelling import…'**
  String get importCancelling;

  /// No description provided for @importCancelled.
  ///
  /// In en, this message translates to:
  /// **'Import cancelled'**
  String get importCancelled;

  /// No description provided for @importTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Import timed out and was cancelled'**
  String get importTimedOut;

  /// No description provided for @importTimeoutStopping.
  ///
  /// In en, this message translates to:
  /// **'Import timed out. Cancelling…'**
  String get importTimeoutStopping;

  /// No description provided for @importBusy.
  ///
  /// In en, this message translates to:
  /// **'Another package is being imported'**
  String get importBusy;

  /// No description provided for @hideKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Hide keyboard'**
  String get hideKeyboard;

  /// No description provided for @allUpdates.
  ///
  /// In en, this message translates to:
  /// **'All updates'**
  String get allUpdates;

  /// No description provided for @editRssSubscription.
  ///
  /// In en, this message translates to:
  /// **'Edit subscription'**
  String get editRssSubscription;

  /// No description provided for @refreshThisSource.
  ///
  /// In en, this message translates to:
  /// **'Refresh feed'**
  String get refreshThisSource;

  /// No description provided for @copySubscriptionAddress.
  ///
  /// In en, this message translates to:
  /// **'Copy feed URL'**
  String get copySubscriptionAddress;

  /// No description provided for @subscriptionAddressCopied.
  ///
  /// In en, this message translates to:
  /// **'Feed URL copied'**
  String get subscriptionAddressCopied;

  /// No description provided for @rssSourceActions.
  ///
  /// In en, this message translates to:
  /// **'Feed actions'**
  String get rssSourceActions;

  /// No description provided for @rssSectionToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get rssSectionToday;

  /// No description provided for @rssSectionYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get rssSectionYesterday;

  /// No description provided for @rssSectionEarlier.
  ///
  /// In en, this message translates to:
  /// **'Earlier'**
  String get rssSectionEarlier;

  /// No description provided for @rssRefreshFailedShort.
  ///
  /// In en, this message translates to:
  /// **'Update failed'**
  String get rssRefreshFailedShort;

  /// No description provided for @rssEditAddressAction.
  ///
  /// In en, this message translates to:
  /// **'Edit URL'**
  String get rssEditAddressAction;

  /// No description provided for @rssPullToRefreshFeed.
  ///
  /// In en, this message translates to:
  /// **'Pull down to refresh this feed'**
  String get rssPullToRefreshFeed;

  /// No description provided for @viewMoreUpdates.
  ///
  /// In en, this message translates to:
  /// **'View more updates'**
  String get viewMoreUpdates;

  /// No description provided for @viewMoreMatchingArticles.
  ///
  /// In en, this message translates to:
  /// **'View all {count} matching articles'**
  String viewMoreMatchingArticles(int count);

  /// No description provided for @searchArticles.
  ///
  /// In en, this message translates to:
  /// **'Search articles'**
  String get searchArticles;

  /// No description provided for @importSucceeded.
  ///
  /// In en, this message translates to:
  /// **'Imported successfully'**
  String get importSucceeded;

  /// No description provided for @importMultipleSucceeded.
  ///
  /// In en, this message translates to:
  /// **'Imported {count} files'**
  String importMultipleSucceeded(int count);

  /// No description provided for @importPartiallySucceeded.
  ///
  /// In en, this message translates to:
  /// **'Imported {succeeded}, failed {failed}'**
  String importPartiallySucceeded(int succeeded, int failed);

  /// No description provided for @importFailedPlain.
  ///
  /// In en, this message translates to:
  /// **'Import failed'**
  String get importFailedPlain;

  /// No description provided for @importingFilesProgress.
  ///
  /// In en, this message translates to:
  /// **'Importing ({current}/{total})…'**
  String importingFilesProgress(int current, int total);

  /// No description provided for @guideSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get guideSkip;

  /// No description provided for @guidePrevious.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get guidePrevious;

  /// No description provided for @guideNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get guideNext;

  /// No description provided for @guideStartUsing.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get guideStartUsing;

  /// No description provided for @guideGotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get guideGotIt;

  /// No description provided for @guideHomeCreateTitle.
  ///
  /// In en, this message translates to:
  /// **'Create & import'**
  String get guideHomeCreateTitle;

  /// No description provided for @guideHomeCreateBody.
  ///
  /// In en, this message translates to:
  /// **'Tap or long press the add button. Works inside folders too.'**
  String get guideHomeCreateBody;

  /// No description provided for @guideHomeTapTag.
  ///
  /// In en, this message translates to:
  /// **'Tap'**
  String get guideHomeTapTag;

  /// No description provided for @guideHomeTapDesc.
  ///
  /// In en, this message translates to:
  /// **'New document, folder, or batch import'**
  String get guideHomeTapDesc;

  /// No description provided for @guideHomeLongPressTag.
  ///
  /// In en, this message translates to:
  /// **'Hold'**
  String get guideHomeLongPressTag;

  /// No description provided for @guideHomeLongPressDesc.
  ///
  /// In en, this message translates to:
  /// **'Open Markdown editor directly'**
  String get guideHomeLongPressDesc;

  /// No description provided for @guideHomeSelectTitle.
  ///
  /// In en, this message translates to:
  /// **'Hold to select'**
  String get guideHomeSelectTitle;

  /// No description provided for @guideHomeSelectBody.
  ///
  /// In en, this message translates to:
  /// **'Long press any item to select, tap more to multi-select, or keep holding to drag.'**
  String get guideHomeSelectBody;

  /// No description provided for @guideHomeSelectSampleDoc.
  ///
  /// In en, this message translates to:
  /// **'Reading list'**
  String get guideHomeSelectSampleDoc;

  /// No description provided for @guideHomeSelectHintLeft.
  ///
  /// In en, this message translates to:
  /// **'Drag to the bottom bar to move or delete'**
  String get guideHomeSelectHintLeft;

  /// No description provided for @guideHomeDragTitle.
  ///
  /// In en, this message translates to:
  /// **'Drag to organize'**
  String get guideHomeDragTitle;

  /// No description provided for @guideHomeDragBody.
  ///
  /// In en, this message translates to:
  /// **'Drop onto a folder to file it, or between items to reorder.'**
  String get guideHomeDragBody;

  /// No description provided for @guideHomeDragSampleFolder.
  ///
  /// In en, this message translates to:
  /// **'Reading notes'**
  String get guideHomeDragSampleFolder;

  /// No description provided for @guideHomeDragDropBadge.
  ///
  /// In en, this message translates to:
  /// **'Move in'**
  String get guideHomeDragDropBadge;

  /// No description provided for @guideHomeDragSampleBook.
  ///
  /// In en, this message translates to:
  /// **'Walden'**
  String get guideHomeDragSampleBook;

  /// No description provided for @guideHomeDragDragging.
  ///
  /// In en, this message translates to:
  /// **'Drop to file'**
  String get guideHomeDragDragging;

  /// No description provided for @guideEpubPrevTitle.
  ///
  /// In en, this message translates to:
  /// **'Previous'**
  String get guideEpubPrevTitle;

  /// No description provided for @guideEpubPrevDesc.
  ///
  /// In en, this message translates to:
  /// **'Tap or swipe right'**
  String get guideEpubPrevDesc;

  /// No description provided for @guideEpubMenuTitle.
  ///
  /// In en, this message translates to:
  /// **'Toolbar'**
  String get guideEpubMenuTitle;

  /// No description provided for @guideEpubMenuDesc.
  ///
  /// In en, this message translates to:
  /// **'Tap center to toggle'**
  String get guideEpubMenuDesc;

  /// No description provided for @guideEpubNextTitle.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get guideEpubNextTitle;

  /// No description provided for @guideEpubNextDesc.
  ///
  /// In en, this message translates to:
  /// **'Tap or swipe left'**
  String get guideEpubNextDesc;

  /// No description provided for @guideEpubFooterTip.
  ///
  /// In en, this message translates to:
  /// **'Use the bottom bar for contents, bookmarks, layout, and progress'**
  String get guideEpubFooterTip;

  /// No description provided for @guideEditorTopTitle.
  ///
  /// In en, this message translates to:
  /// **'Top action bar'**
  String get guideEditorTopTitle;

  /// No description provided for @guideEditorTopBody.
  ///
  /// In en, this message translates to:
  /// **'Tap or slide across to switch undo, redo, more, preview, and done.'**
  String get guideEditorTopBody;

  /// No description provided for @guideEditorTopSlideTag.
  ///
  /// In en, this message translates to:
  /// **'Slide'**
  String get guideEditorTopSlideTag;

  /// No description provided for @guideEditorTopSlideDesc.
  ///
  /// In en, this message translates to:
  /// **'Glide across buttons with the glass lens'**
  String get guideEditorTopSlideDesc;

  /// No description provided for @guideEditorTopMoreTag.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get guideEditorTopMoreTag;

  /// No description provided for @guideEditorTopMoreDesc.
  ///
  /// In en, this message translates to:
  /// **'Find and replace, word count, and mode'**
  String get guideEditorTopMoreDesc;

  /// No description provided for @guideEditorDockTitle.
  ///
  /// In en, this message translates to:
  /// **'Scrollable format bar'**
  String get guideEditorDockTitle;

  /// No description provided for @guideEditorDockBody.
  ///
  /// In en, this message translates to:
  /// **'Sits above the keyboard while writing. Scroll horizontally for headings, tables, code, and math.'**
  String get guideEditorDockBody;

  /// No description provided for @guideEditorDockSwipeHint.
  ///
  /// In en, this message translates to:
  /// **'Scroll'**
  String get guideEditorDockSwipeHint;

  /// No description provided for @guideEditorDockListNote.
  ///
  /// In en, this message translates to:
  /// **'Inside a list, a floating indent control appears above the bar.'**
  String get guideEditorDockListNote;

  /// No description provided for @guideFolderRenameTitle.
  ///
  /// In en, this message translates to:
  /// **'Tap title to rename'**
  String get guideFolderRenameTitle;

  /// No description provided for @guideFolderRenameBody.
  ///
  /// In en, this message translates to:
  /// **'Tap the folder name at the top to rename it anytime, including subfolders.'**
  String get guideFolderRenameBody;

  /// No description provided for @leftHandedMode.
  ///
  /// In en, this message translates to:
  /// **'Left-handed mode'**
  String get leftHandedMode;

  /// No description provided for @leftHandedModeShort.
  ///
  /// In en, this message translates to:
  /// **'Cluster primary actions left and widen left page-turn zone'**
  String get leftHandedModeShort;

  /// No description provided for @leftHandedModeDescription.
  ///
  /// In en, this message translates to:
  /// **'Moves the bottom primary action to the lower-left, gathers top-bar actions and search on the left, widens the left tap zone for turning pages forward, and docks floating media and lightbox close controls on the left while preserving left-aligned reading order.'**
  String get leftHandedModeDescription;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
