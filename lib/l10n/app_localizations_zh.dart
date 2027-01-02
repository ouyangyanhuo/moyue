// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get playAudio => '播放音频';

  @override
  String get playVideo => '播放视频';

  @override
  String get pauseMedia => '暂停播放';

  @override
  String get playbackSpeed => '播放速度';

  @override
  String get audioLabel => '音频';

  @override
  String get audioPlaying => '正在播放';

  @override
  String get audioPaused => '已暂停';

  @override
  String get audioBuffering => '正在缓冲…';

  @override
  String get audioTapToPlay => '轻点播放';

  @override
  String get audioFailedTapToRetry => '无法播放，轻点重试';

  @override
  String get enterFullscreen => '全屏播放';

  @override
  String get exitFullscreen => '退出全屏';

  @override
  String get muteAudio => '静音';

  @override
  String get unmuteAudio => '取消静音';

  @override
  String get rewind10s => '后退 10 秒';

  @override
  String get forward10s => '前进 10 秒';

  @override
  String get tuckFloatingPlayer => '贴边收起';

  @override
  String get expandFloatingPlayer => '展开浮窗';

  @override
  String get jumpToMediaPosition => '回到正文位置';

  @override
  String get closeFloatingPlayer => '关闭浮窗';

  @override
  String get mediaPlaybackFailed => '无法播放，请检查网络或文件格式';

  @override
  String get appName => '墨阅';

  @override
  String get readingTab => '阅读';

  @override
  String get subscriptionsTab => '订阅';

  @override
  String get settingsTab => '设置';

  @override
  String get createOrImport => '新建或导入';

  @override
  String get addSubscription => '添加订阅';

  @override
  String get aboutMoyue => '关于墨阅';

  @override
  String get checkForUpdates => '检查更新';

  @override
  String get updateChecking => '正在检查更新…';

  @override
  String get updateCurrentVersion => '当前版本';

  @override
  String get updateRemoteVersion => '最新版本';

  @override
  String updateBuildNumber(int buildNumber) {
    return '构建号 $buildNumber';
  }

  @override
  String get updateAlreadyLatest => '已是最新版本';

  @override
  String get updateAvailableTitle => '发现新版本';

  @override
  String get updateAvailable => '发现新版本';

  @override
  String get updateReleaseNotesTitle => '更新内容';

  @override
  String get updateReleaseUnavailable => '暂无可用的版本信息';

  @override
  String get updateCheckFailed => '暂时无法检查更新，请重试。';

  @override
  String get updateRequiredTitle => '需要更新墨阅';

  @override
  String updateMinimumBuild(int buildNumber) {
    return '请更新到构建号 $buildNumber 或更高的版本后继续使用墨阅。';
  }

  @override
  String get updateDownload => '前往下载';

  @override
  String get pressBackAgain => '再按一次返回桌面';

  @override
  String fileImported(String fileName) {
    return '已导入 $fileName';
  }

  @override
  String fileImportFailed(String fileName, String error) {
    return '导入 $fileName 失败：$error';
  }

  @override
  String get retryOperation => '重试';

  @override
  String get operationRetryHint => '请重试。';

  @override
  String get importFileUnreadable => '无法读取文件，请重新分享或导入本地副本。';

  @override
  String get libraryLoadFailed => '无法读取书库。';

  @override
  String get deleteOperationFailed => '无法删除所选项目，请重试。';

  @override
  String deletePartiallyFailed(int completed, int failed) {
    return '已删除 $completed 项，$failed 项未能确认删除。';
  }

  @override
  String get packageTooLarge => '文档包超过大小或文件数量限制，请缩小文档包后重试。';

  @override
  String get invalidDocumentPackage => '文档包已损坏或格式不受支持，请重新下载或导出一份。';

  @override
  String get encryptedDocumentPackage => '暂不支持加密压缩包。请解压后导入未加密的副本。';

  @override
  String get packageNeedsTwoFiles => '文档包至少需要包含两个文件。';

  @override
  String get packageNeedsDocument => '文档包中至少需要一个 Markdown 或 HTML 文档。';

  @override
  String get unsupportedPackageEntry => '文档包内包含不支持的文件类型，请移除后重试。';

  @override
  String get duplicateFolderName => '此处已有同名文件夹，请使用其他名称。';

  @override
  String get documentDestinationMissing => '文件或文件夹已不存在，请刷新书库后重新选择。';

  @override
  String get invalidFolderMove => '不能把文件夹移入自身或其子文件夹。';

  @override
  String get emptyFolderExport => '空文件夹无法导出，请先添加文档。';

  @override
  String get exportPackageTooLarge => '文档包超过导出限制，请分批分享。';

  @override
  String get editorSaveFailed => '保存失败，修改仍在编辑器中。';

  @override
  String get editorImageTooLarge => '图片超过 8 MB，请选择较小的图片。';

  @override
  String get rssStoredFeedsFailed => '无法读取本地订阅。';

  @override
  String get rssFeedNotFound => '订阅源不存在，请检查地址。';

  @override
  String get rssFeedAccessDenied => '网站拒绝访问此订阅源。';

  @override
  String get rssFeedServerError => '订阅源服务器未能完成请求，请稍后重试。';

  @override
  String get rssFeedTimeout => '订阅源请求超时，请重试。';

  @override
  String get rssFeedTooLarge => '订阅源超过 8 MB 的下载限制。';

  @override
  String get rssFeedInvalid => '这个地址未返回有效的 RSS 或 Atom 内容。';

  @override
  String get rssFeedNetworkError => '无法连接订阅源，请检查网络后重试。';

  @override
  String get htmlLoadFailed => '无法加载此 HTML 文档。';

  @override
  String get openNativeReader => '用原生阅读器打开';

  @override
  String get cannotOpenLink => '无法打开此链接。';

  @override
  String get shareImageTooLarge => '文档太长，无法生成一张分享图片。请改为分享文件或文字。';

  @override
  String get shareImageRetryAsFile => '无法生成分享图片，请重试或改为分享文件。';

  @override
  String get documentReadFailed => '无法读取文档，请确认文件存在后重试。';

  @override
  String get settingsTitle => '设置';

  @override
  String get displaySection => '外观与纸面';

  @override
  String get typographySection => '文字与字号';

  @override
  String get generalSection => '交互与语言';

  @override
  String get readingSection => '阅读与内容';

  @override
  String get debugSection => '开发与诊断';

  @override
  String get appColors => '主题颜色';

  @override
  String get liquidGlass => '液态玻璃';

  @override
  String get liquidGlassDescription => '调节玻璃透度与液态融合';

  @override
  String get liquidGlassTranslucency => '玻璃透度';

  @override
  String get liquidGlassFusion => '液态融合';

  @override
  String get liquidGlassFusionDescription => '相邻的玻璃边缘会自然相连，按压时连接处会变宽';

  @override
  String get liquidGlassFusionPaused => '已开启减少动态效果，当前暂停融合';

  @override
  String get glassPresetClear => '清透';

  @override
  String get glassPresetSoft => '柔和';

  @override
  String get glassPresetFrosted => '雾面';

  @override
  String get paperAppearance => '纸纹外观';

  @override
  String get paperStyleDaolin => '轻型书纸';

  @override
  String get paperStyleCotton => '棉浆纸';

  @override
  String get paperStyleXuan => '玉版素宣';

  @override
  String get paperTextureStrength => '纸纹强度';

  @override
  String get monetColors => '莫奈取色';

  @override
  String get customColor => '自定义颜色';

  @override
  String get appColorsDescription =>
      '调整按钮、选中状态与提示的强调色。支持壁纸取色的 Android 设备可跟随壁纸；关闭后可选择预设色或用调色盘自定义。';

  @override
  String get iosAppColorsDescription => '选择预设色或使用调色盘，调整按钮、选中状态和提示的强调色。';

  @override
  String get useSystemMonet => '使用壁纸莫奈取色';

  @override
  String get monetUnavailable => '当前系统不支持莫奈取色，将使用自定义颜色。';

  @override
  String get customAppColor => '自定义软件颜色';

  @override
  String get nightMode => '夜间模式';

  @override
  String get followSystem => '跟随系统';

  @override
  String get followSystemThemeDescription => '根据系统浅色或深色外观自动切换';

  @override
  String get lightMode => '浅色';

  @override
  String get lightModeDescription => '始终使用纸张浅色外观';

  @override
  String get darkMode => '深色';

  @override
  String get darkModeDescription => '始终使用低亮度夜间外观';

  @override
  String get language => '语言';

  @override
  String get systemPreferredLanguage => '使用系统首选语言';

  @override
  String get chinese => '中文';

  @override
  String get simplifiedChinese => '简体中文';

  @override
  String get english => 'English';

  @override
  String get sansSerifFont => '字体风格';

  @override
  String get systemSans => '系统字体';

  @override
  String get claudeStyleSans => '衬线体';

  @override
  String get roundedSans => '无衬线';

  @override
  String get systemFontDescription => '跟随系统默认字体，兼容性最佳';

  @override
  String get serifFontDescription => '更富有灵动与美感的衬线书面字体';

  @override
  String get roundedFontDescription => '柔和、现代的圆角无衬线字体';

  @override
  String get inkMode => '墨模式';

  @override
  String get unavailable => '暂未开放';

  @override
  String get inkModeDescription =>
      '界面会变成墨水屏一样的黑白灰。阅读 Markdown 时，轻点屏幕左侧或右侧即可翻页。\n\n开启或关闭墨模式都需要重启墨阅，原来的显示设置会保留。';

  @override
  String get iosInkModeRestartDescription =>
      '保存后，请从应用切换器中向上轻扫关闭墨阅，再重新打开。原有的字体、字号和配色会保留。';

  @override
  String get iosInkModePending => '重启墨阅后生效';

  @override
  String get inkModeRestartDescription =>
      '切换墨模式需要重启墨阅。原来的字体、字号、配色和阅读器风格会保留，并在关闭墨模式后恢复。';

  @override
  String get inkModeSavedRestartManually => '墨模式已保存，请手动重新打开墨阅以完全生效';

  @override
  String get managedByInkMode => '由墨模式接管';

  @override
  String get managedByInkModeDescription =>
      '墨模式正在使用专属的石白墨水屏配色、系统衬线字体、实体墨线界面与印刷排版。这里保存的原设置不会丢失，关闭墨模式后会自动恢复。';

  @override
  String get inkTypeface => '系统衬线字体';

  @override
  String get inkPaperPalette => '16级墨纸灰阶';

  @override
  String get inkReaderStyle => '墨模式专属风格';

  @override
  String get softwareFontSize => '字体大小';

  @override
  String fontSizeDescription(int percent) {
    return '调整墨阅所有页面的界面字号。当前选择 $percent%，应用后需要重启。';
  }

  @override
  String iosFontSizeDescription(int percent) {
    return '调整墨阅的界面字号。当前选择 $percent%，应用后立即生效。';
  }

  @override
  String get restartRequired => '需要重启墨阅';

  @override
  String get restartRequiredDescription => '应用新的字体大小后，墨阅会立即重启，以确保所有页面同步生效。';

  @override
  String get fontSavedRestartManually => '字号已保存，请手动重新打开墨阅以完全生效';

  @override
  String get reduceMotion => '减少动态效果';

  @override
  String get reduceMotionDescription => '减少页面切换、弹层和装饰动画，让界面更安静；不影响阅读和操作。';

  @override
  String get enabled => '已开启';

  @override
  String get disabled => '已关闭';

  @override
  String get webReader => 'HTML 网页引擎';

  @override
  String get webReaderDescription =>
      '默认由原生排版引擎渲染 Markdown 与 HTML，更轻量且支持墨模式。开启后将使用系统 WebView 渲染包含复杂样式或脚本的 HTML，Markdown 仍始终原生渲染。';

  @override
  String get markdownRenderingStyle => '正文配色';

  @override
  String get moyueAdaptiveMarkdownTheme => '墨阅自适应';

  @override
  String get moyueAdaptiveMarkdownThemeDescription => '跟随应用亮暗模式与当前配色，保持统一的阅读观感';

  @override
  String get warmPaperMarkdownTheme => '暖纸';

  @override
  String get warmPaperMarkdownThemeDescription => '低刺激的暖白纸张与棕黑正文，适合长时间阅读';

  @override
  String get githubLightMarkdownThemeDescription => '清晰克制的浅色技术文档配色';

  @override
  String get githubDarkMarkdownThemeDescription => '低亮度深色背景与清晰的蓝色链接';

  @override
  String get solarizedLightMarkdownThemeDescription => 'Solarized 经典暖色浅底阅读配色';

  @override
  String get solarizedDarkMarkdownThemeDescription => 'Solarized 经典深青色低对比阅读配色';

  @override
  String get codeBlockAppearance => '代码配色';

  @override
  String get vscodeAutomaticTheme => 'VS Code 自动';

  @override
  String get vscodeAutomaticThemeDescription =>
      '根据应用亮暗模式自动使用 VS Code Light+ 或 Dark+';

  @override
  String get vscodeLightThemeDescription => 'VS Code 经典浅色语法高亮';

  @override
  String get vscodeDarkThemeDescription => 'VS Code 经典深色语法高亮';

  @override
  String get monokaiThemeDescription => '高辨识度的 Monokai 深色语法配色';

  @override
  String get monokaiDimmedThemeDescription => '降低亮度与刺激感的 Monokai 变体';

  @override
  String get solarizedCodeThemeDescription => 'Solarized 的低对比、护眼语法配色';

  @override
  String get kimbieThemeDescription => '温暖棕色基调的深色语法高亮';

  @override
  String get tomorrowThemeDescription => '以深蓝背景承载高对比 Token 的经典主题';

  @override
  String get highContrastCodeThemeDescription => '强化 Token 与背景区分的高对比主题';

  @override
  String communityCodeThemeDescription(String themeName) {
    return '来自编辑器生态的 $themeName 高亮配色';
  }

  @override
  String get copyCode => '复制代码';

  @override
  String get codeCopied => '已复制';

  @override
  String get fpsDisplay => '帧率显示';

  @override
  String get hidden => '已隐藏';

  @override
  String get apply => '应用';

  @override
  String get applyAndRestart => '应用并重启';

  @override
  String get cancel => '取消';

  @override
  String get aboutTagline => '朴素、护眼的 Markdown、HTML 与 RSS 阅读器';

  @override
  String get author => '作者';

  @override
  String get version => '版本';

  @override
  String get versionUnavailable => '无法读取版本信息';

  @override
  String get versionLoading => '正在读取版本信息…';

  @override
  String get openSourceLicenses => '开源协议';

  @override
  String get internalBuildVersion => '内部版本号';

  @override
  String get projectSource => '墨阅源码';

  @override
  String get thirdPartyOpenSource => '第三方开源项目';

  @override
  String get bundledLicenseNotices => '许可证原文';

  @override
  String get bundledLicenseNoticesDescription => '查看随应用打包的许可证和版权声明';

  @override
  String get closeSearch => '关闭搜索';

  @override
  String get search => '搜索';

  @override
  String get close => '关闭';

  @override
  String get back => '返回';

  @override
  String get renameFolder => '修改文件夹名称';

  @override
  String get newMarkdown => '新建 Markdown';

  @override
  String get newFolder => '新建文件夹';

  @override
  String get importFileOrPackage => '导入文件或文档包';

  @override
  String get supportedFileFormats => '支持的文件格式';

  @override
  String get supportedFiles => '支持的文件';

  @override
  String get supportedFilesDescription =>
      '支持 md、html、htm、zip、moyue、epub 和 txt。\n文档包至少含 2 个文件（须含文档），可附样式、脚本、图片和视频；超过 2 篇文档自动建文件夹。';

  @override
  String get gotIt => '知道了';

  @override
  String selectedItems(int count) {
    return '已选择 $count 项';
  }

  @override
  String get searchDocuments => '搜索文档';

  @override
  String get shareSelectedItems => '分享所选项目';

  @override
  String get deleteSelectedItems => '删除所选项目';

  @override
  String get libraryTitle => '阅读';

  @override
  String get moveFailed => '移动失败';

  @override
  String movePartial(int completed, int remaining) {
    return '已移动 $completed 项，剩余 $remaining 项未完成。';
  }

  @override
  String movedToDestination(String destination) {
    return '已移至「$destination」';
  }

  @override
  String movedItemsToDestination(int count, String destination) {
    return '已将 $count 项移至「$destination」';
  }

  @override
  String get shareFailed => '分享失败';

  @override
  String deleteItemsQuestion(int count) {
    return '删除 $count 个项目？';
  }

  @override
  String get deleteItemsWarning => '所选文档将从本地数据目录中删除，此操作无法撤销。';

  @override
  String get delete => '删除';

  @override
  String get create => '创建';

  @override
  String get save => '保存';

  @override
  String get undo => '撤回';

  @override
  String get redo => '重做';

  @override
  String folderCreateFailed(String error) {
    return '创建文件夹失败：$error';
  }

  @override
  String documentTextLimit(int limit) {
    return '该文件不能超过 $limit MB';
  }

  @override
  String get importingBook => '正在导入电子书…';

  @override
  String get chooseSupportedDocument =>
      '请选择 .zip、.moyue、.md、.html、.htm、.epub 或 .txt 文件';

  @override
  String documentCount(int count) {
    return '$count 个文档';
  }

  @override
  String get emptyDirectory => '这个目录还是空的';

  @override
  String get selectedItemActions => '所选项目操作';

  @override
  String get newOrImportDocument => '新建或导入文档';

  @override
  String get moveTo => '移动到…';

  @override
  String get shareEntireFolder => '分享整个文件夹 (.moyue)';

  @override
  String deleteProjectsQuestion(int count) {
    return '删除 $count 个项目？';
  }

  @override
  String get deleteFoldersWarning => '所选文件夹及其中的全部文档和子文件夹都会被删除，此操作无法撤销。';

  @override
  String get deleteDocumentsWarning => '只会删除所选文档，文件夹中的其他内容会保留。';

  @override
  String get renameFolderTitle => '修改文件夹名称';

  @override
  String get folderName => '文件夹名称';

  @override
  String createMarkdownFailed(String error) {
    return '创建 Markdown 失败：$error';
  }

  @override
  String get readingHome => '阅读首页';

  @override
  String get moveSelectedItems => '移动所选项目';

  @override
  String get moveHere => '移到此处';

  @override
  String get dragHomeShort => '首页';

  @override
  String get dragParentShort => '上一级';

  @override
  String get moreLocations => '更多位置';

  @override
  String get noSubfoldersHere => '此目录下没有子文件夹';

  @override
  String get noMatchingDocuments => '没有匹配的文档';

  @override
  String get noDocuments => '还没有文档';

  @override
  String get tryAnotherKeyword => '换一个关键词试试';

  @override
  String get importFile => '导入文件';

  @override
  String get searchSubscriptions => '搜索订阅或文章';

  @override
  String get deleteSelectedSubscriptions => '删除所选订阅';

  @override
  String get subscriptionsTitle => '订阅';

  @override
  String subscriptionCountRefresh(int count) {
    return '$count 个订阅源，下拉刷新';
  }

  @override
  String get sourcesSection => '订阅源';

  @override
  String get latestArticles => '最新文章';

  @override
  String get searchResults => '搜索结果';

  @override
  String refreshSourceFailed(String name, String error) {
    return '刷新 $name 失败：$error';
  }

  @override
  String get articleHasNoLink => '这篇文章没有可打开的链接';

  @override
  String addSubscriptionFailed(String error) {
    return '添加订阅失败：$error';
  }

  @override
  String deleteSubscriptionsQuestion(int count) {
    return '删除 $count 个订阅？';
  }

  @override
  String get deleteSubscriptionsWarning => '所选订阅源及已保存的 RSS 文件会一并删除。';

  @override
  String get addRssSubscription => '添加 RSS 订阅';

  @override
  String get subscriptionAddress => '订阅地址';

  @override
  String get optionalName => '名称（可选）';

  @override
  String get invalidHttpsAddress => '请输入完整的 https 订阅地址';

  @override
  String get noMatchingSubscriptions => '没有匹配的订阅';

  @override
  String get noSubscriptions => '还没有订阅';

  @override
  String get subscriptionsTryAnotherKeyword => '换一个关键词试试';

  @override
  String get untitledArticle => '无标题文章';

  @override
  String get unknownTime => '时间未知';

  @override
  String minutesAgo(int count) {
    return '$count 分钟前';
  }

  @override
  String hoursAgo(int count) {
    return '$count 小时前';
  }

  @override
  String daysAgo(int count) {
    return '$count 天前';
  }

  @override
  String get noMatchingArticles => '没有匹配的文章';

  @override
  String get pullToRefreshSources => '下拉刷新订阅源';

  @override
  String get editMarkdown => '编辑 Markdown';

  @override
  String get editTxt => '编辑 TXT';

  @override
  String get documentHasNoHeadings => '当前文档没有标题目录';

  @override
  String get tableOfContents => '目录';

  @override
  String get chooseHeadingToJump => '选择标题以跳转';

  @override
  String shareDocumentFailed(String error) {
    return '分享文档失败：$error';
  }

  @override
  String get decreaseFontSize => '缩小字体';

  @override
  String get increaseFontSize => '放大字体';

  @override
  String get shareDocument => '分享文档';

  @override
  String get shareMarkdown => '分享 Markdown';

  @override
  String get shareTxt => '分享 TXT';

  @override
  String get chooseMarkdownShareFormat => '选择分享文件、纯文字或整篇排版图片';

  @override
  String get shareAsFile => '分享 Markdown 文件';

  @override
  String get shareAsTxtFile => '分享 TXT 文件';

  @override
  String get shareAsText => '分享为纯文字';

  @override
  String get shareAsImage => '分享整篇排版图片';

  @override
  String get cannotCreateShareImage => '无法生成分享图片';

  @override
  String get saving => '正在保存…';

  @override
  String get draftQueued => '草稿已进入恢复队列';

  @override
  String get autoSaved => '已自动保存';

  @override
  String characterCount(int count) {
    return '$count 字';
  }

  @override
  String get preview => '预览';

  @override
  String get continueEditing => '继续编辑';

  @override
  String get imageImportSucceeded => '图片导入成功';

  @override
  String get imageImportFailed => '图片导入失败';

  @override
  String get editorReplace => '替换';

  @override
  String get editorReplaceAll => '全部替换';

  @override
  String get editorNoMatch => '没有找到匹配内容';

  @override
  String get editorLines => '行数';

  @override
  String get editorWords => '词数';

  @override
  String get editorMinutes => '用时';

  @override
  String get editorChars => '字符';

  @override
  String get editorAsTable => '转为表格';

  @override
  String get editorAsCode => '转为代码块';

  @override
  String get editorKeep => '保留原文';

  @override
  String get editorPasteError => '剪贴板中没有可粘贴的内容';

  @override
  String get editorLinkText => '显示文字';

  @override
  String get editorCaption => '图片说明';

  @override
  String get editorLanguage => '代码语言（可选）';

  @override
  String get editorCopySource => '复制 Markdown';

  @override
  String get editorCellBreak => '单元格换行';

  @override
  String get editorAddRow => '新增行';

  @override
  String get editorDeleteRow => '删除行';

  @override
  String get editorAddColumn => '新增列';

  @override
  String get editorDeleteColumn => '删除列';

  @override
  String get editorEncoding => '编码设置';

  @override
  String get editorEncodingRedecodeHint => '切换后将按所选编码重新读取原文';

  @override
  String get editorEncodingSaveHint => '已有修改，保存时将按所选编码写入';

  @override
  String editorEncodingSwitched(Object encoding) {
    return '已切换为 $encoding';
  }

  @override
  String editorEncodingSaveSet(Object encoding) {
    return '保存编码已设为 $encoding';
  }

  @override
  String get editorTableHeader => '列';

  @override
  String get editorView => '查看原图';

  @override
  String get editorReplaceImage => '替换图片';

  @override
  String get editorCopyAll => '复制全文';

  @override
  String get editorMode => 'Markdown 编辑模式';

  @override
  String get liveWriting => '即时模式';

  @override
  String get sourceWriting => '源码模式';

  @override
  String get liveWritingDetail => '书写时直接显示排版，隐藏常用 Markdown 标记。';

  @override
  String get sourceWritingDetail => '保留全部 Markdown 标记，直接编辑原文。';

  @override
  String get optionalTitle => '标题（可选）';

  @override
  String get suggestTitle => '生成标题';

  @override
  String get imageNote => '图片笔记';

  @override
  String get noteFallback => '笔记';

  @override
  String get editorMore => '更多';

  @override
  String get editorFind => '查找替换';

  @override
  String get editorStats => '字数统计';

  @override
  String get editorPaste => '智能粘贴';

  @override
  String get editorTask => '待办事项';

  @override
  String get editorStrike => '删除线';

  @override
  String get editorMath => '数学公式';

  @override
  String get editorTable => '表格';

  @override
  String get editorRule => '分割线';

  @override
  String get editorFence => '代码块';

  @override
  String get editorOrdered => '有序列表';

  @override
  String get editorIndent => '增加缩进';

  @override
  String get editorOutdent => '减少缩进';

  @override
  String get startWriting => '从这里开始写作…';

  @override
  String get heading => '标题';

  @override
  String get bold => '粗体';

  @override
  String get italic => '斜体';

  @override
  String get quote => '引用';

  @override
  String get list => '列表';

  @override
  String get link => '链接';

  @override
  String get code => '代码';

  @override
  String get image => '图片';

  @override
  String get unsupportedWebViewPlatform => '当前平台不支持系统 WebView，请关闭设置中的 Web 阅读器。';

  @override
  String cannotRenderElement(String element) {
    return '无法渲染 $element';
  }

  @override
  String get imageResourceMissing => '图片资源不存在';

  @override
  String get referencedResourceMissing => '引用的资源不存在';

  @override
  String get storageSection => '数据与存储';

  @override
  String get clearCache => '清空缓存';

  @override
  String get clearCacheSummary => '不影响文档、订阅和设置';

  @override
  String get clearApplicationData => '清空全部数据';

  @override
  String get clearApplicationDataSummary => '删除文档、订阅及全部设置';

  @override
  String get clearCacheQuestion => '确定清空缓存？';

  @override
  String get iosClearCacheWarning => '将清除阅读排版和封面预览缓存。文档、阅读进度、书签、订阅和设置都会保留。';

  @override
  String get clearCacheWarning => '这是危险操作。临时导入文件及缓存会被删除，但文档、订阅和设置会保留。';

  @override
  String get clearApplicationDataQuestion => '确定清空全部数据？';

  @override
  String get clearApplicationDataWarning =>
      '这是不可撤销的危险操作。所有文档、文件夹、RSS 订阅、设置和缓存都会被永久删除，应用随后会关闭。';

  @override
  String get cacheCleared => '缓存已清空';

  @override
  String get storageOperationFailed => '操作失败，请稍后重试';

  @override
  String get createSampleDocument => '打开示例文档';

  @override
  String get emptyLibraryNote => '新建一篇 Markdown、导入本地文档，或先翻开示例文档看看排版效果。';

  @override
  String get emptySourcesNote => '点击底部「+」按钮添加 HTTPS 订阅源，拉取后的原始订阅会缓存在本地。';

  @override
  String get justNow => '刚刚';

  @override
  String todayAt(String time) {
    return '今天 $time';
  }

  @override
  String get yesterday => '昨天';

  @override
  String get reduceMotionShort => '关闭页面转场与装饰动效';

  @override
  String get fpsDisplayShort => '在右上角显示实时帧率';

  @override
  String get inkModeShort => '黑白灰界面，点按翻页';

  @override
  String get webReaderShort => '关闭用原生排版，开启用 WebView 渲染 HTML';

  @override
  String readingProgressPercent(int percent) {
    return '已读 $percent%';
  }

  @override
  String documentReadingProgress(int percent) {
    return '阅读 $percent%';
  }

  @override
  String documentCreatedAt(String time) {
    return '$time创建';
  }

  @override
  String documentImportedAt(String time) {
    return '$time导入';
  }

  @override
  String documentAddedAt(String time) {
    return '$time加入';
  }

  @override
  String documentEditedAt(String time) {
    return '$time修改';
  }

  @override
  String get readingCompleted => '已读完';

  @override
  String get rssReaderTitle => '阅读模式';

  @override
  String get rssTextOnlyMode => '纯文字';

  @override
  String get rssWithImagesMode => '图文';

  @override
  String get rssSwitchToTextOnly => '纯文字';

  @override
  String get rssSwitchToWithImages => '显示插图';

  @override
  String get rssTextOnlyEnabled => '已切换为纯文字模式';

  @override
  String get rssImagesEnabled => '已恢复显示正文插图';

  @override
  String get rssExtractingBody => '正在提取网页正文…';

  @override
  String get rssDeepExtractingBody => '正在使用深度阅读模式提取正文…';

  @override
  String get rssDeepExtractAction => '深度提取';

  @override
  String get rssRefreshExtractAction => '重新提取';

  @override
  String get rssOpenInBrowser => '浏览器打开';

  @override
  String get rssSaveToLibrary => '存入书库';

  @override
  String get rssSavingToLibrary => '正在存入书库…';

  @override
  String get rssUpdatingLibraryCopy => '正在更新书库副本…';

  @override
  String rssSavingImagesProgress(int completed, int total) {
    return '正在下载图片 ($completed/$total)…';
  }

  @override
  String get rssExtractMenu => '正文提取';

  @override
  String get rssFontSize => '字号';

  @override
  String get rssSavedToLibrary => '已保存到书库';

  @override
  String rssSavedToLibraryPartialImages(int count) {
    return '已保存到书库，$count 张图片未能离线保存';
  }

  @override
  String rssLibraryCopyUpdatedPartialImages(int count) {
    return '已更新书库副本，$count 张图片未能离线保存';
  }

  @override
  String get rssSaveImagesLocally => '保存 RSS 图片到本地';

  @override
  String get rssSaveImagesLocallyShort => '保存到书库时离线下载文章插图';

  @override
  String get rssSaveImagesLocallyDescription =>
      '开启后，将 RSS 文章保存到本地书库时会自动把正文图片一并下载进文档包，彻底离线时也能正常查看插图。关闭后仅保留原图片链接，节省存储空间与流量。';

  @override
  String get rssSaveToLibraryFailed => '保存到书库失败';

  @override
  String get rssSummaryFallbackNotice => '未能自动提取网页全文，当前显示订阅源摘要。';

  @override
  String get rssEmptyArticleNotice => '订阅源未提供正文摘要，请在浏览器中打开原文。';

  @override
  String get rssRetryExtract => '重试提取';

  @override
  String get rssOriginCache => '已缓存';

  @override
  String get rssOriginFeedFull => '订阅全文';

  @override
  String get rssOriginReader => '阅读模式';

  @override
  String get rssOriginDeepReader => '深度提取';

  @override
  String get rssOriginSummary => '摘要';

  @override
  String get rssIncreaseFontSize => '增大';

  @override
  String get rssDecreaseFontSize => '减小';

  @override
  String get rssResetFontSize => '默认';

  @override
  String get rssImageLoadFailed => '图片加载失败';

  @override
  String get rssStatusConnecting => '正在连接…';

  @override
  String rssStatusDownloading(int percent) {
    return '正在更新 $percent%';
  }

  @override
  String rssStatusDownloadingTotal(int percent, String size) {
    return '$percent%（共 $size）';
  }

  @override
  String rssStatusDownloadingReceived(int percent, String size) {
    return '$percent%（已收 $size）';
  }

  @override
  String get rssStatusUpdating => '正在更新…';

  @override
  String get rssStatusParsing => '正在整理文章…';

  @override
  String get rssStatusUpdated => '更新完成';

  @override
  String get rssOpenInLibrary => '打开书库';

  @override
  String get rssUpdateLibraryCopy => '更新副本';

  @override
  String get rssLibraryCopyUpdated => '已更新书库副本';

  @override
  String get rssEditWarningTitle => '编辑来自 RSS 的文档？';

  @override
  String get rssEditWarningBody =>
      '该文件来自 RSS 订阅，保存修改后会删除对应的 RSS 索引，之后不再与原 RSS 同步更新。是否继续编辑？';

  @override
  String get imageCompression => '图片压缩';

  @override
  String get imageCompressionOriginal => '不压缩（原图）';

  @override
  String get imageCompressionOriginalDescription => '完整保留原始图片，占用空间较大';

  @override
  String get imageCompressionHigh => '高画质（90%）';

  @override
  String get imageCompressionHighDescription => '画质几乎无损，适度减小体积';

  @override
  String get imageCompressionBalanced => '均衡（75%）';

  @override
  String get imageCompressionBalancedDescription => '兼顾清晰度与空间占用（推荐）';

  @override
  String get imageCompressionCompact => '省空间（60%）';

  @override
  String get imageCompressionCompactDescription => '显著节省空间，适合大量图文收藏';

  @override
  String get networkPolicy => '网络协议';

  @override
  String get networkPolicyHeadline => '本地优先，透明联网';

  @override
  String get networkPolicySummary =>
      '墨阅不包含统计追踪、广告或云端账号服务。以下完整列出应用可能访问的在线接口与用途，除更新检查与你主动触发的订阅和外链操作外，不会在后台发起网络请求。';

  @override
  String get networkBuiltInSection => '应用内置接口';

  @override
  String get networkUserTriggeredSection => '用户内容与操作触发';

  @override
  String get networkUpdateCheckTitle => '应用版本更新检查';

  @override
  String get networkUpdateCheckTrigger => '启动或手动检查（Android）';

  @override
  String get networkUpdateCheckReason =>
      '读取最新版本元信息、更新内容与强制升级策略，用于启动推送新版本、手动检查及必要强制升级，不上传设备标识、账号信息或任何本地文档数据。';

  @override
  String get networkRssFeedTitle => 'RSS 订阅源拉取';

  @override
  String get networkRssFeedEndpoint => '用户主动添加的 RSS / Atom 订阅地址';

  @override
  String get networkRssFeedTrigger => '添加或刷新订阅';

  @override
  String get networkRssFeedReason => '下载对应站点的订阅 XML 以更新文章列表并缓存在本地，仅访问你添加的订阅地址。';

  @override
  String get networkFeedIconTitle => '订阅源站点图标';

  @override
  String get networkFeedIconEndpoint =>
      '订阅源图标地址、站点 /favicon.ico、/apple-touch-icon.png 及主页头部';

  @override
  String get networkFeedIconTrigger => '加载订阅图标';

  @override
  String get networkFeedIconReason => '获取订阅源对应的站点图标并缓存到本地，仅用于列表展示。';

  @override
  String get networkRssExtractTitle => 'RSS 全文与深度提取';

  @override
  String get networkRssExtractEndpoint => 'RSS 条目中的原文网页链接';

  @override
  String get networkRssExtractTrigger => '阅读或手动提取';

  @override
  String get networkRssExtractReason => '当订阅源仅提供摘要时，拉取原文页面并在本地解析正文，便于沉浸阅读。';

  @override
  String get networkRemoteImagesTitle => '远程图片加载与离线保存';

  @override
  String get networkRemoteImagesEndpoint =>
      'Markdown、HTML 或 RSS 正文中的 http(s):// 外链图片地址';

  @override
  String get networkRemoteImagesTrigger => '阅读外链图或离线存图';

  @override
  String get networkRemoteImagesReason =>
      '用于在阅读时显示远程插图，或在保存 RSS 文章到书库时下载图片到本地实现离线阅读。';

  @override
  String get networkRemoteMediaTitle => '远程音视频播放与封面提取';

  @override
  String get networkRemoteMediaEndpoint =>
      'Markdown、HTML 或 RSS 正文中引用的 http(s):// 音频与视频地址';

  @override
  String get networkRemoteMediaTrigger => '加载封面或点击播放';

  @override
  String get networkRemoteMediaReason =>
      '用于在阅读器内流式播放远程音视频并提取视频首帧封面；仅请求文档包含的媒体地址，后台播放仅调用系统媒体会话接口，不向第三方上传播放记录。';

  @override
  String get networkWebViewResourcesTitle => 'HTML 网页视图资源与本地环回服务';

  @override
  String get networkWebViewResourcesEndpoint =>
      'HTML 文档引用的外部样式与媒体资源，以及仅限本机的 http://127.0.0.1:<随机端口>/';

  @override
  String get networkWebViewResourcesTrigger => '以 WebView 模式打开 HTML';

  @override
  String get networkWebViewResourcesReason =>
      '仅当你在阅读器中启用 WebView 渲染 HTML 时，系统 WebView 会加载页面内声明的外链资源；本地文档内的音视频与样式则通过仅限本机访问的 127.0.0.1 环回端口提供，不向外网传输数据。';

  @override
  String get networkExternalLinksTitle => '外部链接跳转';

  @override
  String get networkExternalLinksEndpoint => '用户主动点击的文章外链、版本下载页、项目仓库及开源项目主页';

  @override
  String get networkExternalLinksTrigger => '点击外部链接';

  @override
  String get networkExternalLinksReason => '交由系统默认浏览器打开目标网页，墨阅本身不进行后台代理或访问追踪。';

  @override
  String get exportingShareImage => '正在导出图片…';

  @override
  String exportingShareImageProgress(int current, int total) {
    return '正在导出图片（$current/$total）…';
  }

  @override
  String get importingPackage => '正在读取文档包…';

  @override
  String get importInspecting => '正在解析文档包…';

  @override
  String get importExtracting => '正在解压文件';

  @override
  String get importDocuments => '正在处理文档';

  @override
  String get importResources => '正在处理资源';

  @override
  String get importSaving => '正在保存文档…';

  @override
  String get importMoving => '正在移入文件夹';

  @override
  String get importSlow => '导入耗时较长，请耐心等待';

  @override
  String get importStalled => '导入可能已停止响应';

  @override
  String get importCancelling => '正在取消导入…';

  @override
  String get importCancelled => '已取消导入';

  @override
  String get importTimedOut => '导入超时，已取消';

  @override
  String get importTimeoutStopping => '导入超时，正在取消…';

  @override
  String get importBusy => '已有文档包正在导入';

  @override
  String get hideKeyboard => '收起键盘';

  @override
  String get allUpdates => '全部更新';

  @override
  String get editRssSubscription => '编辑订阅源';

  @override
  String get refreshThisSource => '刷新此源';

  @override
  String get copySubscriptionAddress => '复制订阅地址';

  @override
  String get subscriptionAddressCopied => '已复制订阅地址';

  @override
  String get rssSourceActions => '订阅源操作';

  @override
  String get rssSectionToday => '今天';

  @override
  String get rssSectionYesterday => '昨天';

  @override
  String get rssSectionEarlier => '更早';

  @override
  String get rssRefreshFailedShort => '更新失败';

  @override
  String get rssEditAddressAction => '修改地址';

  @override
  String get rssPullToRefreshFeed => '下拉刷新此订阅源';

  @override
  String get viewMoreUpdates => '查看更多更新';

  @override
  String viewMoreMatchingArticles(int count) {
    return '查看全部 $count 篇匹配文章';
  }

  @override
  String get searchArticles => '搜索文章';

  @override
  String get importSucceeded => '成功导入';

  @override
  String importMultipleSucceeded(int count) {
    return '成功导入 $count 个';
  }

  @override
  String importPartiallySucceeded(int succeeded, int failed) {
    return '成功导入 $succeeded 个，失败 $failed 个';
  }

  @override
  String get importFailedPlain => '导入失败';

  @override
  String importingFilesProgress(int current, int total) {
    return '正在导入 ($current/$total)…';
  }

  @override
  String get guideSkip => '跳过';

  @override
  String get guidePrevious => '上一步';

  @override
  String get guideNext => '下一步';

  @override
  String get guideStartUsing => '完成';

  @override
  String get guideGotIt => '知道了';

  @override
  String get guideHomeCreateTitle => '新建与导入';

  @override
  String get guideHomeCreateBody => '右下角按钮支持轻点与长按，文件夹右上角同样适用。';

  @override
  String get guideHomeTapTag => '轻点';

  @override
  String get guideHomeTapDesc => '新建文稿、文件夹或批量导入';

  @override
  String get guideHomeLongPressTag => '长按';

  @override
  String get guideHomeLongPressDesc => '直接新建 Markdown 文稿';

  @override
  String get guideHomeSelectTitle => '长按选中与多选';

  @override
  String get guideHomeSelectBody => '长按文件或文件夹即可选中，继续点选可多选，按住不放可直接拖动。';

  @override
  String get guideHomeSelectSampleDoc => '本周阅读清单';

  @override
  String get guideHomeSelectHintLeft => '拖到屏幕底部可移动或删除';

  @override
  String get guideHomeDragTitle => '拖动整理';

  @override
  String get guideHomeDragBody => '拖到文件夹上松手即可移入，拖到条目之间可调整顺序。';

  @override
  String get guideHomeDragSampleFolder => '读书笔记';

  @override
  String get guideHomeDragDropBadge => '移入';

  @override
  String get guideHomeDragSampleBook => '瓦尔登湖';

  @override
  String get guideHomeDragDragging => '松手归档';

  @override
  String get guideEpubPrevTitle => '上一页';

  @override
  String get guideEpubPrevDesc => '轻点或右滑';

  @override
  String get guideEpubMenuTitle => '工具栏';

  @override
  String get guideEpubMenuDesc => '轻点中间呼出或收起';

  @override
  String get guideEpubNextTitle => '下一页';

  @override
  String get guideEpubNextDesc => '轻点或左滑';

  @override
  String get guideEpubFooterTip => '底部工具栏可切换目录、书签、排版与进度';

  @override
  String get guideEditorTopTitle => '顶部操作胶囊';

  @override
  String get guideEditorTopBody => '支持轻点或按住横向滑动，快速切换撤销、重做、更多、预览与完成。';

  @override
  String get guideEditorTopSlideTag => '按住滑动';

  @override
  String get guideEditorTopSlideDesc => '玻璃透镜随手指滑动切换按钮';

  @override
  String get guideEditorTopMoreTag => '更多';

  @override
  String get guideEditorTopMoreDesc => '查找替换、字数统计与编辑模式';

  @override
  String get guideEditorDockTitle => '横向滑动格式栏';

  @override
  String get guideEditorDockBody => '编辑正文时常驻键盘上方，左右滑动可插入标题、表格、代码块与公式。';

  @override
  String get guideEditorDockSwipeHint => '左右滑动';

  @override
  String get guideEditorDockListNote => '处于列表行时，工具栏上方会自动弹出缩进调节浮窗。';

  @override
  String get guideFolderRenameTitle => '点击标题重命名';

  @override
  String get guideFolderRenameBody => '点击顶部文件夹名称可随时修改，嵌套子文件夹同样适用。';

  @override
  String get leftHandedMode => '左手模式';

  @override
  String get leftHandedModeShort => '高频按钮靠左，放宽左侧翻页热区';

  @override
  String get leftHandedModeDescription =>
      '将底部主操作按钮移至左下角，顶栏搜索与常用操作收拢至左侧，放宽电子书左侧下一页点按热区，并同步调整悬浮播放器与图片灯箱，同时保留大标题与正文的左对齐秩序。';
}
