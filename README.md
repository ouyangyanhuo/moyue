<p align="center">
  <img src="assets/branding/launcher_icon.webp" alt="墨阅应用图标" width="104">
</p>

<h1 align="center">墨阅 - Moyue</h1>

<p align="center">在手机上阅读 Markdown、HTML、TXT、EPUB 和 RSS，整理本地文档，也随手写几段。</p>

<p align="center">
  <a href="https://github.com/ouyangyanhuo/moyue/releases/latest"><img src="https://img.shields.io/github/v/release/ouyangyanhuo/moyue?label=Release" alt="最新发布版本"></a>
  <a href="https://github.com/ouyangyanhuo/moyue/actions/workflows/build_apk.yml"><img src="https://github.com/ouyangyanhuo/moyue/actions/workflows/build_apk.yml/badge.svg" alt="Android APK 构建状态"></a>
  <img src="https://img.shields.io/badge/Android-7.0%2B-3DDC84?logo=android&amp;logoColor=white" alt="Android 7.0 及以上">
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&amp;logoColor=white" alt="Flutter">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-blue" alt="AGPL-3.0 许可证"></a>
</p>

<p align="center">
  <a href="https://mkfc.cc"><strong>官网</strong></a> |
  <a href="https://github.com/ouyangyanhuo/moyue/releases/latest"><strong>下载 Android APK</strong></a> |
  <a href="#界面截图">界面截图</a> |
  <a href="#快速上手">快速上手</a> |
  <a href="#架构概览">架构概览</a> |
  <a href="#本地开发">本地开发</a> |
  <a href="https://github.com/ouyangyanhuo/moyue/issues">反馈问题</a> |
  <a href="README_EN.md">English</a>
</p>

墨阅以纸面排版为主，搭配 Material 3 和 Liquid Glass 控件，自适应手机、折叠屏与平板宽屏布局。Markdown、HTML、TXT 与 EPUB 默认使用 Flutter 原生组件按块按需渲染，并记住上次阅读位置；复杂脚本网页可在设置中切到系统 WebView。

## 功能

| 功能 | 说明 |
| --- | --- |
| 文档阅读 | 支持目录跳转、EPUB 脚注弹层、书签、LaTeX 公式、代码高亮、待办勾选、图片灯箱缩放，以及支持后台播放与贴边浮窗的内联音视频；长文档与大书籍按可见块按需加载。 |
| 本地书库 | 多级文件夹管理，支持列表与网格视图、长按拖拽排序与归类、单手悬浮多选、关键词搜索、批量导入，以及导出为 `.moyue` 文档包。 |
| 文档编辑 | 支持 Markdown 实时预览与源码双模式、悬浮格式栏与自动保存；宽屏下提供双栏分屏同步滚动，同时支持 TXT 编辑与编码切换。 |
| RSS / Atom | 支持 HTTPS 订阅、原生 Lexbor 正文提取、离线缓存阅读，以及将文章连同图片存入本地书库。 |
| 外观与适配 | 支持浅色、夜间与阅读配色、道林/棉浆/宣纸纸纹、液态玻璃透度与液态融合，以及原生 16 阶墨模式；提供左手单手模式与横屏竖向 Dock、双栏设置等宽屏布局，界面支持中英双语。 |
| 透明与更新 | 内置「网络协议」页面公开全部联网触发时机；Android 端支持启动检查更新与更新日志展示。 |

## 界面截图

完整四态（纸/墨与浅/夜）交互对比可在 [官网](https://mkfc.cc) 查看。

### 纸模式

| 本地书库 | 阅读 | 编辑 | RSS 订阅 |
| :---: | :---: | :---: | :---: |
| <a href="docs/screenshots/library-paper-light.webp"><img src="docs/screenshots/library-paper-light.webp" alt="纸模式下的本地书库" width="180"></a> | <a href="docs/screenshots/reader-paper-light.webp"><img src="docs/screenshots/reader-paper-light.webp" alt="纸模式下的阅读排版、内联音视频与液态玻璃工具栏" width="180"></a> | <a href="docs/screenshots/editor-paper-light.webp"><img src="docs/screenshots/editor-paper-light.webp" alt="纸模式下的 Markdown 编辑器" width="180"></a> | <a href="docs/screenshots/rss-paper-light.webp"><img src="docs/screenshots/rss-paper-light.webp" alt="纸模式下的 RSS 订阅页" width="180"></a> |

### 墨模式

| 本地书库 | 阅读 | 编辑 | RSS 订阅 |
| :---: | :---: | :---: | :---: |
| <a href="docs/screenshots/library-ink-light.webp"><img src="docs/screenshots/library-ink-light.webp" alt="墨模式下的本地书库与 16 阶灰度封面" width="180"></a> | <a href="docs/screenshots/reader-ink-light.webp"><img src="docs/screenshots/reader-ink-light.webp" alt="墨模式下的衬线阅读排版" width="180"></a> | <a href="docs/screenshots/editor-ink-light.webp"><img src="docs/screenshots/editor-ink-light.webp" alt="墨模式下的 Markdown 编辑器" width="180"></a> | <a href="docs/screenshots/rss-ink-light.webp"><img src="docs/screenshots/rss-ink-light.webp" alt="墨模式下的 RSS 订阅页" width="180"></a> |

## 下载与安装

Android 版要求 **Android 7.0（API 24）及以上**。大多数手机选择 `arm64-v8a`，不确定设备架构时可选 `universal`。[查看 GitHub Releases](https://github.com/ouyangyanhuo/moyue/releases)

| APK 文件名后缀 | 适用设备 |
| --- | --- |
| `-arm64-v8a.apk` | 主流 64 位 ARM 手机 |
| `-armeabi-v7a.apk` | 较旧的 32 位 ARM 设备 |
| `-x86_64.apk` | x86_64 模拟器或设备 |
| `-universal.apk` | 通用包，包含全部架构，体积较大 |

发布附件中的 `SHA256SUMS.txt` 提供各 APK 的校验值。

## 快速上手

1. **导入与阅读**：在「阅读」页点「+」→「导入文件或文档包」。在 Android 上，也可以从文件管理器通过「打开方式」或「分享」将文件交给墨阅。
2. **写作与分享**：在「阅读」页点「+」→「新建 Markdown」。文档可分享为原文件，Markdown 还可分享为纯文本或 PNG 长图。
3. **订阅更新**：在「订阅」页点「+」，填入 RSS 2.0 或 Atom 源的 HTTPS 地址，点击文章即可在应用内打开。

### 文件格式

| 扩展名 | 用途 |
| --- | --- |
| `.md` | 阅读与编辑 Markdown。 |
| `.txt` | 阅读与编辑纯文本文档，支持字符编码切换与大文件按块按需加载。 |
| `.epub` | 导入并本地直读 EPUB 电子书，支持书籍元数据、目录跳转、脚注弹层与跨章节书签。 |
| `.html`、`.htm` | 阅读 HTML。 |
| `.moyue`、`.zip` | 导入符合墨阅格式的文档包，可包含多篇文档及相对路径引用的图片、音视频等资源。 |

`.moyue` 是根目录包含 `meta.json` 的 ZIP 归档（v2 格式，内置 `blobs/` 去重池与媒体 STORE 直存）。打包规则、元数据示例及导入校验见 [墨阅文档包格式 v2](docs/moyue-format-v2.md)。

## C++ 用于哪些流程

墨阅内置了轻量级原生 C++ 核心库，通过 Dart FFI 承接计算与 I/O 密集的底层流程：

- **ZIP / `.moyue` 流式导入与多线程导出**：基于 `zlib`，导入时在后台 Isolate 对 `STORE` 和 `DEFLATE` 条目单趟流式解压写盘并同步完成长度检查、CRC32 与 SHA-256 校验（无写后回读）；导出时按原序分批多线程并行压缩（最多 4 线程自动调度）并回填条目头。目录安全校验与临时文件命名仍由 Dart 严格控制。
- **HTML / EPUB 原生解析、批量扫描与章节直读**：离线编译集成 Lexbor 3.0.0，解析 UTF-8 HTML/XHTML，支持双向分块长 HTML 渲染与 RSS 正文提取；EPUB 导入通过 `moyue_epub_scan` 批量扫描字数与章节标题，阅读时通过 `moyue_epub_read_chapter` 按偏移一次完成无临时文件直读、校验、解压与清洗分块，输出脚注、书签位置与 `epub:4` 缓存数据。
- **Markdown 结构索引（`moyue_markdown_index`）**：顺序扫描 UTF-16 正文生成分块边界、标题、待办任务、引用定义与图片/媒体资源索引，支撑阅读器按可见块截取渲染、目录跳转、任务勾选复用、长图分享、长文即时编辑快速分块，以及文档移动和打包导出时的完整资源识别。
- **大 TXT 分块索引与按段读取**：为连续滚动阅读生成字节偏移与 UTF-16 码元索引，阅读时按视口范围直接读取原文件块，避免大文本整篇常驻内存。
- **SHA-256 摘要与墨模式图像量化**：内置原生 SHA-256（基于 `amosnier/sha-2`）用于图片去重缓存与 `.moyue` 清单校验；墨模式图片的 16 阶正向灰度与 Floyd–Steinberg 误差扩散由 C++ 原生执行。
- **回退策略**：ZIP 导入导出（含 `BZIP2`）、SHA-256、HTML/EPUB 解析、Markdown 结构索引与 TXT 分块在无原生库平台（如 Web、macOS）或版本不匹配时自动回退到 Dart 实现；墨模式图像量化仅保留原生实现，缺库时返回明确错误并显示占位或失败提示。

更多原生构建、测试、接口约定与基准数据详见 [墨阅 C++ 核心库](docs/moyue-core.md)。

## 平台与数据

| 平台 | 支持情况 |
| --- | --- |
| Android | 主要开发和发布平台，提供系统文件导入、分享与启动更新检查。 |
| iOS / iPadOS 15+ | 可从源码构建，支持从「文件」打开并导入副本。详见 [iOS 开发](docs/ios.md)。 |
| macOS、Windows、Linux | 仓库包含对应工程，平台支持处于实验阶段。 |
| Web | 实验性构建。文档正文和附件使用内存存储，刷新页面后会丢失。 |

Android 上，文档、订阅缓存和阅读偏好保存在本机，不包含统计追踪、广告或云端账号服务。应用内置「网络协议」页面，完整透明地列出了更新检查、RSS 订阅与正文提取、远程图片/音视频加载、HTML WebView 资源及外部链接跳转等所有联网行为。

## 架构概览

面向开发者，墨阅采用「**Flutter 表现层 + Dart 业务与存储层 + 原生能力层（C++ FFI / Android Kotlin）**」的分层架构：

```mermaid
flowchart TB
    subgraph UI["表现层 - Flutter UI"]
        App["应用入口与响应式导航 (lib/app/) - 竖屏分体 Dock / 横屏竖向 Dock"]
        Features["业务页面 (lib/features/) - 书库 / 阅读器 / 分屏编辑器 / RSS / 双栏设置"]
        Widgets["通用组件与动效 (lib/widgets/ / lib/core/) - prism_ui Liquid Glass / 纸纹 / 墨模式 / 左手镜像 / 宽屏浮层与抽屉"]
        App --> Features
        Features --> Widgets
    end

    subgraph Domain["业务与服务层 - Dart Services (lib/services/)"]
        PkgSvc["文档包编解码与流式导入导出 (package_stream / package_archive_codec)"]
        ReaderSvc["阅读与解析引擎 - Markdown 结构索引 / EPUB 直读与批量扫描 / HTML 双向分块 / TXT 分块 / PNG 长图拼接"]
        RssSvc["RSS 订阅刷新 / 缓存 / Lexbor 正文提取 / 存入书库"]
        MediaBridge["跨平台音视频抽象 (media3_player / media_kit)"]
        SysBridge["系统交互服务 - 分享导入 / 键盘事件 / 图片压缩 / 动态取色 / 更新检查"]
    end

    subgraph Storage["持久化层 - Local Storage & Index"]
        SQLite[("SQLite 索引库 (MoyueIndexDatabase) - 目录 / 文档 / 资源 / 书籍 / 章节缓存 / RSS 索引")]
        FS[("本地文件系统 (StorageBackend / PackageFileStore) - 正文与 blobs 去重池")]
    end

    subgraph Native["原生与平台层 - Native & Platform"]
        CppCore["C++ 核心库 (native/moyue_core) - zlib ZIP 读写 / Lexbor HTML 与 EPUB 扫描直读 / Markdown 索引 / TXT 索引 / SHA-256 / 墨模式量化"]
        DartFallback["Dart 回退 (archive / html / crypto) - BZIP2 / 无原生库平台"]
        AndroidKt["Android Kotlin - Media3/ExoPlayer 音视频与后台会话 / 键盘监听 / WebP 压缩 / Intent 接收"]
        DesktopMedia["桌面与 iOS 媒体后端 - media_kit (实验性)"]
    end

    Features --> PkgSvc
    Features --> ReaderSvc
    Features --> RssSvc
    Widgets --> MediaBridge
    Features --> SysBridge

    PkgSvc --> SQLite
    PkgSvc --> FS
    ReaderSvc --> SQLite
    ReaderSvc --> FS
    RssSvc --> SQLite
    RssSvc --> FS

    PkgSvc -- "后台 Isolate / Dart FFI (lib/native/)" --> CppCore
    ReaderSvc -- "Dart FFI (lib/native/)" --> CppCore
    Widgets -- "后台 Isolate / Dart FFI" --> CppCore
    PkgSvc -. "BZIP2 / 缺库自动回退" .-> DartFallback
    ReaderSvc -. "缺库自动回退" .-> DartFallback
    MediaBridge -- "MethodChannel / EventChannel (Android)" --> AndroidKt
    SysBridge -- "MethodChannel (Android)" --> AndroidKt
    MediaBridge -. "非 Android 平台" .-> DesktopMedia
```

- **Flutter UI 与核心层**：`lib/app/`、`lib/features/`、`lib/widgets/`、`lib/core/` 负责界面排版、基于 `prism_ui` 的 Liquid Glass 交互、纸纹与墨模式主题、左手镜像与平板宽屏响应式布局，以及分块视口渲染。
- **Dart 服务与数据层**：`lib/services/` 汇总业务逻辑，通过 SQLite（`MoyueIndexDatabase`）维护文档、书籍、章节缓存与 RSS 元数据索引，正文与附件通过 `blobs/` 内容寻址去重池存储在本地文件系统。
- **C++ FFI 原生核心**：`lib/native/` 绑定 `native/moyue_core/` 编译出的共享库，承接 `.zip`/`.moyue` 流式导入导出、SHA-256 校验、墨模式 16 阶图像量化、Lexbor HTML/EPUB 扫描与章节直读、Markdown 结构索引，以及大 TXT 分块索引读取。
- **Android 平台原生桥接**：`android/app/src/main/kotlin/` 通过 `MethodChannel` / `EventChannel` 提供 Media3/ExoPlayer 音视频及后台前台服务播放、IME 键盘逐帧动画监听、原生 WebP 压缩、系统分享接入与动态主题取色。

## 本地开发

### 环境

- Flutter stable，使用随 SDK 提供的 Dart 3.13 或满足 `^3.13.0` 的更新版本。Flutter 3.47.0 随附 Dart 3.13.0。SDK 约束见 [`pubspec.yaml`](pubspec.yaml)。
- Android 开发需要 JDK 21（与 CI 一致）、Android SDK、Flutter 对应版本的 Android NDK 与 CMake 3.22.1（Gradle 构建 APK 时会自动按 ABI 编译 `native/moyue_core`），以及 Android 真机或模拟器。详情见 [墨阅 C++ 核心库](docs/moyue-core.md)。

### 运行

```bash
git clone https://github.com/ouyangyanhuo/moyue.git
cd moyue
flutter doctor
flutter pub get
flutter devices
flutter run -d <device-id>
```

将 `<device-id>` 替换为 `flutter devices` 列出的设备 ID。

### 检查与构建

```bash
flutter analyze
flutter test
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols/split
```

APK 输出到 `build/app/outputs/flutter-apk/`。本地可通过 `KEYSTORE_PATH`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD` 配置发布签名。缺少完整配置时，Gradle 使用调试签名。

Android 发布版保留常用代码高亮语言，未收录的语言按纯文本显示，仍可复制。语言清单位于 [应用构建配置](android/app/build.gradle.kts)。

上面的命令和 `python build_flutter.py apk --split-per-abi` 都会混淆 Dart 代码并分离符号。请按版本和构建号备份 `build/symbols/`，重新构建或清理会覆盖或删除这些文件。CI 将分架构包和通用包的符号分别放在 `dart-symbols-*` 构建产物的 `split/` 和 `universal/` 中。排查崩溃时，使用同一次构建、同一种包和架构对应的符号，例如 `flutter symbolize -i stack.txt -d build/symbols/split/app.android-arm64.symbols`。

推送 `v*` 标签或手动运行 GitHub Actions 会触发发布工作流。工作流校验「关于」页版本号，构建分架构和通用 APK，并生成 SHA-256 校验文件。[查看发布工作流](.github/workflows/build_apk.yml)

### 代码入口

| 路径 | 内容 |
| --- | --- |
| [`lib/app/`](lib/app/) | 应用入口界面、导航和主题接入 |
| [`lib/features/`](lib/features/) | 书库、阅读器、编辑器、RSS 和设置页面 |
| [`lib/services/`](lib/services/) | SQLite 索引、文档包流式编解码、阅读进度、订阅与正文提取 |
| [`lib/core/`](lib/core/) · [`lib/widgets/`](lib/widgets/) | 显示偏好、主题及共用组件 |
| [`lib/native/`](lib/native/) · [`native/moyue_core/`](native/moyue_core/) | C++ 核心库源码、CMake 构建配置与 Dart FFI 绑定 |
| [`android/app/src/main/kotlin/`](android/app/src/main/kotlin/) | Android 原生桥接（Media3 播放服务、键盘监听、图片压缩、文件接入） |
| [`docs/`](docs/) · [`test/`](test/) | 格式规范、C++ 核心库文档与单元/组件测试 |

## 反馈与贡献

欢迎通过 [GitHub Issues](https://github.com/ouyangyanhuo/moyue/issues) 报告问题或提出功能建议（已提供中英双语 Issue 模板）。报告问题时，请按模板附上应用版本、设备型号、系统版本和复现步骤。涉及排版或订阅解析时，可附上能够公开分享的最小示例。

## 许可

墨阅由 **Magneto** 开发，采用 **GNU Affero General Public License v3.0（AGPL-3.0）** 开源，仅适用第 3 版（SPDX：`AGPL-3.0-only`）。完整条款见 [LICENSE](LICENSE)。
