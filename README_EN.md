<p align="center">
  <img src="assets/branding/launcher_icon.webp" alt="Moyue App Icon" width="104">
</p>

<h1 align="center">墨阅 - Moyue</h1>

<p align="center">Read Markdown, HTML, TXT, EPUB, and RSS on mobile, organize local documents, and jot down notes.</p>

<p align="center">
  <a href="https://github.com/ouyangyanhuo/moyue/releases/latest"><img src="https://img.shields.io/github/v/release/ouyangyanhuo/moyue?label=Release" alt="Latest Release"></a>
  <a href="https://github.com/ouyangyanhuo/moyue/actions/workflows/build_apk.yml"><img src="https://github.com/ouyangyanhuo/moyue/actions/workflows/build_apk.yml/badge.svg" alt="Android APK Build Status"></a>
  <img src="https://img.shields.io/badge/Android-7.0%2B-3DDC84?logo=android&amp;logoColor=white" alt="Android 7.0+">
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&amp;logoColor=white" alt="Flutter">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-blue" alt="AGPL-3.0 License"></a>
</p>

<p align="center">
  <a href="https://github.com/ouyangyanhuo/moyue/releases/latest"><strong>Download Android APK</strong></a> |
  <a href="#screenshots">Screenshots</a> |
  <a href="#quick-start">Quick Start</a> |
  <a href="#architecture">Architecture</a> |
  <a href="#local-development">Local Development</a> |
  <a href="https://github.com/ouyangyanhuo/moyue/issues">Report Issue</a> |
  <a href="README.md">简体中文</a>
</p>

Moyue focuses on paper-like typography, paired with Material 3 and Liquid Glass controls. Markdown, HTML, TXT, and EPUB are rendered with native Flutter widgets by default, with large documents and books loaded in chunks on demand and reading positions preserved. For HTML files relying on complex styles or scripts, you can enable the system WebView in Settings.

## Features

| Feature | What You Can Do |
| --- | --- |
| Document Reader | Jump via table of contents, inspect EPUB footnotes, adjust font size, turn pages with paper/overlay animations or drag the progress bar, resume last reading position, toggle Markdown task checkboxes, zoom images with pinch lightbox gestures, view LaTeX formulas and syntax-highlighted code blocks, and play inline audio/video with background playback and edge-docked floating mini players. |
| Local Library | Organize documents and e-books in nested folders, batch-import files with cancellable package import progress, long-press `+` to quickly create Markdown, preview long titles by horizontal scrolling, drag-and-drop to reorder or move with toast feedback, search by keyword, multi-select to share, and export folders as `.moyue` packages. |
| Document Editor | Switch between live Markdown and source modes, or edit TXT files with character encoding switching; includes a floating formatting bar (headings, list indentation, table row/column add and delete) and auto-save. |
| RSS / Atom | Subscribe to HTTPS feeds and read articles in-app. Attempt full-text web extraction when feeds only provide summaries. Cached feeds and article bodies are available offline. |
| Appearance & Ergonomics | Switch between Light, Dark, and reading color schemes, choose paper textures (Dowling, Cotton, Xuan) with adjustable intensity, enable Left-Handed Mode for one-handed ergonomics, or turn on Ink Mode with reduced motion and native 16-level grayscale images. UI supports Simplified Chinese and English. |
| Transparent Networking & Updates | Built-in Network Policy page documents every online endpoint and trigger; Android builds check for updates on launch, display release notes, and support both dismissible and required updates. |

## Screenshots

### Paper Mode

| Local Library | Markdown Reader | Markdown Editor | RSS Feeds |
| :---: | :---: | :---: | :---: |
| <a href="docs/screenshots/library.png"><img src="docs/screenshots/library.png" alt="Folders and documents in Local Library" width="180"></a> | <a href="docs/screenshots/reader.png"><img src="docs/screenshots/reader.png" alt="Headings, blockquotes, and lists in Markdown Reader" width="180"></a> | <a href="docs/screenshots/editor.png"><img src="docs/screenshots/editor.png" alt="Markdown Editor body and formatting toolbar" width="180"></a> | <a href="docs/screenshots/rss.png"><img src="docs/screenshots/rss.png" alt="Latest articles and feeds in RSS" width="180"></a> |

### Ink Mode

| Local Library | Markdown Reader | Markdown Editor | RSS Feeds |
| :---: | :---: | :---: | :---: |
| <a href="docs/screenshots/ink-library.png"><img src="docs/screenshots/ink-library.png" alt="Local Library in Ink Mode" width="180"></a> | <a href="docs/screenshots/ink-reader.png"><img src="docs/screenshots/ink-reader.png" alt="Markdown Reader typography in Ink Mode" width="180"></a> | <a href="docs/screenshots/ink-editor.png"><img src="docs/screenshots/ink-editor.png" alt="Markdown Editor and formatting toolbar in Ink Mode" width="180"></a> | <a href="docs/screenshots/ink-rss.png"><img src="docs/screenshots/ink-rss.png" alt="RSS articles and feeds in Ink Mode" width="180"></a> |

## Download & Installation

The Android build requires **Android 7.0 (API 24) or higher**. Most phones should choose `arm64-v8a`; if unsure of your device architecture, choose `universal`. [View GitHub Releases](https://github.com/ouyangyanhuo/moyue/releases)

| APK Suffix | Target Devices |
| --- | --- |
| `-arm64-v8a.apk` | Mainstream 64-bit ARM phones |
| `-armeabi-v7a.apk` | Older 32-bit ARM devices |
| `-x86_64.apk` | x86_64 emulators or devices |
| `-universal.apk` | Universal package containing all ABIs (larger file size) |

Checksums for all APKs are provided in `SHA256SUMS.txt` attached to each release.

## Quick Start

1. **Import & Read**: Tap `+` → "Import File or Package" on the Read tab. On Android, you can also open or share files directly into Moyue from your file manager.
2. **Write & Share**: Tap `+` → "New Markdown" on the Read tab. Documents can be shared as original files; Markdown can also be shared as plain text or a long PNG image.
3. **Subscribe to Feeds**: Tap `+` on the Feeds tab, enter the HTTPS URL of an RSS 2.0 or Atom feed, and tap any article to read in-app.

### Supported Formats

| Extension | Purpose |
| --- | --- |
| `.md` | Read and edit Markdown. |
| `.txt` | Read and edit plain text documents, with character encoding switching and chunked on-demand loading for large files. |
| `.epub` | Import and read EPUB e-books directly on-device, with metadata, TOC navigation, footnote popups, and cross-chapter bookmarks. |
| `.html`, `.htm` | Read HTML. |
| `.moyue`, `.zip` | Import Moyue document packages containing multiple documents and relative-path media assets (images, audio, video). |

`.moyue` is a ZIP archive containing `meta.json` at the root (v2 format with a deduplicated `blobs/` pool and `STORE` mode for media). See [Moyue Document Package Format v2](docs/moyue-format-v2.md) for packaging rules, metadata examples, and import validation.

## Where C++ Is Used

Moyue includes a lightweight native C++ core library called via Dart FFI for compute- and I/O-intensive workloads:

- **Streaming ZIP / `.moyue` import & multi-threaded export**: Powered by `zlib`. On import, a background Dart isolate stream-extracts `STORE` and `DEFLATE` entries to staging files while computing size limits, CRC32, and SHA-256 in a single pass (no post-write re-read). On export, entries are compressed in parallel batches (auto-scaled up to 4 threads) and written in original order with header backfill. Archive directory validation and staging filenames remain strictly controlled by Dart.
- **Native HTML / EPUB parsing & chapter chunking**: Integrates offline-compiled Lexbor 3.0.0 to parse UTF-8 HTML/XHTML, prepare chunked sections for long HTML, read EPUB entries directly by central-directory offset without temp files, and clean EPUB chapters via `moyue_epub_prepare` to emit footnotes, bookmark anchors, and chunked cache payloads in one pass.
- **Large TXT chunk indexing & range reads**: Builds byte-offset and UTF-16 code-unit indexes for continuous scrolling so large text files are read on demand without holding the entire file in memory.
- **SHA-256 hashing & Ink Mode image quantization**: Native SHA-256 (`amosnier/sha-2`) powers image deduplication and `.moyue` manifest digest verification; Ink Mode 16-level forward grayscale quantization with Floyd–Steinberg error diffusion runs natively in C++.
- **Fallback boundaries**: ZIP import/export (including `BZIP2`), SHA-256, HTML/EPUB parsing, and TXT chunking transparently fall back to Dart on platforms without a bundled native library (such as Web, iOS, or macOS) or ABI mismatch. Ink Mode image quantization has no Dart pixel fallback and surfaces a clear placeholder/error when the native library is unavailable.

See [Moyue C++ Core Library](docs/moyue-core.md) (in Chinese) for build steps, API conventions, verification, and benchmark details.

## Platforms & Data

| Platform | Support Status |
| --- | --- |
| Android | Primary development and release platform, with system file import, sharing, and startup update checks. |
| iOS, macOS, Windows, Linux | Project scaffolding is included in the repository; platform support is experimental. |
| Web | Experimental build. Document contents and attachments are stored in memory and lost on page refresh. |

On Android, documents, feed caches, and reading preferences are stored locally on-device with no analytics, ads, or cloud accounts. The built-in Network Policy page documents every online request, including update checks, RSS feeds and article extraction, remote images/audio/video, HTML WebView assets, and external links.

## Architecture

For developers, Moyue follows a layered **Flutter UI + Dart Services & Storage + Native Bridge (C++ FFI / Android Kotlin)** architecture:

```mermaid
flowchart TB
    subgraph UI["Presentation - Flutter UI"]
        App["App Shell & Navigation (lib/app/)"]
        Features["Feature Pages (lib/features/) - Library / Reader / Editor / RSS / Settings"]
        Widgets["Shared Widgets & Motion (lib/widgets/ / lib/core/) - Liquid Glass / Paper & Ink / Left-Handed / Floating Media"]
        App --> Features
        Features --> Widgets
    end

    subgraph Domain["Services - Dart Business Logic (lib/services/)"]
        PkgSvc["Package Codec & Streaming I/O (package_stream / package_archive_codec)"]
        ReaderSvc["Reading & Parsing - EPUB / TXT / HTML Preprocess & Chunk Cache / Local WebView Server / Long PNG Stitcher"]
        RssSvc["RSS Feed Refresh / Cache / Full-Text Extraction"]
        MediaBridge["Cross-Platform Media Abstraction (media3_player / media_kit)"]
        SysBridge["System Integration - Share Import / IME Events / Image Compression / Dynamic Color / Update Check"]
    end

    subgraph Storage["Persistence - Local Storage & Index"]
        SQLite[("SQLite Index (MoyueIndexDatabase) - Folders / Documents / Resources / Books / Chapter Cache / Feeds")]
        FS[("Local Filesystem (StorageBackend / PackageFileStore) - Document Bodies & Deduplicated Blobs")]
    end

    subgraph Native["Native & Platform Layer"]
        CppCore["C++ Core (native/moyue_core) - zlib ZIP I/O & EPUB Direct Read / Lexbor HTML & EPUB Sections / TXT Index / SHA-256 / Ink Quantize"]
        DartFallback["Dart Fallback (archive / html / crypto) - BZIP2 / Platforms Without Native Lib"]
        AndroidKt["Android Kotlin - Media3/ExoPlayer & Foreground Session / Keyboard Observer / WebP / Intents"]
        DesktopMedia["Desktop & iOS Media - media_kit (Experimental)"]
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

    PkgSvc -- "Background Isolate / Dart FFI (lib/native/)" --> CppCore
    ReaderSvc -- "Dart FFI (lib/native/)" --> CppCore
    Widgets -- "Background Isolate / Dart FFI" --> CppCore
    PkgSvc -. "BZIP2 / Fallback" .-> DartFallback
    ReaderSvc -. "Fallback" .-> DartFallback
    MediaBridge -- "MethodChannel / EventChannel (Android)" --> AndroidKt
    SysBridge -- "MethodChannel (Android)" --> AndroidKt
    MediaBridge -. "Non-Android" .-> DesktopMedia
```

- **Flutter UI & Core**: `lib/app/`, `lib/features/`, `lib/widgets/`, and `lib/core/` handle typography, Liquid Glass controls, Paper/Ink themes, Left-Handed Mode layouts, and chunked viewport rendering.
- **Dart Services & Persistence**: `lib/services/` coordinates business logic, storing metadata indexes (folders, documents, books, chapter caches, feeds) in SQLite (`MoyueIndexDatabase`) and document contents/assets in a content-addressed `blobs/` pool on disk.
- **C++ FFI Core**: `lib/native/` binds the shared library built from `native/moyue_core/`, handling streaming `.zip`/`.moyue` import and multi-threaded export, SHA-256 hashing, native 16-level Ink Mode image quantization, Lexbor HTML/EPUB parsing and chapter preprocessing, and large TXT chunk indexing.
- **Android Platform Bridge**: `android/app/src/main/kotlin/` exposes Media3/ExoPlayer playback with foreground media sessions, frame-synced IME keyboard animations, native WebP image compression, incoming file intents, and Material You dynamic color via platform channels.

## Local Development

### Prerequisites

- Flutter stable with Dart 3.13 or newer matching `^3.13.0` (Flutter 3.47.0 ships with Dart 3.13.0). See [`pubspec.yaml`](pubspec.yaml) for SDK constraints.
- Android development requires JDK 21 (matching CI), Android SDK, the Android NDK specified by Flutter, CMake 3.22.1 (Gradle automatically compiles `native/moyue_core` per ABI during `flutter build apk`), and an Android device or emulator. See [Moyue C++ Core Library](docs/moyue-core.md) for details.

### Run

```bash
git clone https://github.com/ouyangyanhuo/moyue.git
cd moyue
flutter doctor
flutter pub get
flutter devices
flutter run -d <device-id>
```

Replace `<device-id>` with the Android device ID listed by `flutter devices`.

### Check & Build

```bash
flutter analyze
flutter test
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols/split
```

APKs are output to `build/app/outputs/flutter-apk/`. Release signing can be configured locally via `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and `KEY_PASSWORD`. Without a complete configuration, Gradle uses debug signing.

Android release builds highlight the common languages listed in the [app build configuration](android/app/build.gradle.kts). Other code blocks remain readable and copyable as plain text.

The command above and `python build_flutter.py apk --split-per-abi` both obfuscate Dart code and save symbols separately. Back up `build/symbols/` by version and build number before rebuilding or cleaning. CI stores symbols for split and universal APKs under `split/` and `universal/` in the `dart-symbols-*` workflow artifact. To decode a crash, use symbols from the same build, APK type and ABI, for example `flutter symbolize -i stack.txt -d build/symbols/split/app.android-arm64.symbols`.

Pushing a `v*` tag or manually triggering GitHub Actions runs the release workflow, which verifies the version in the About page, builds split-ABI and universal APKs, and generates SHA-256 checksums. [View Release Workflow](.github/workflows/build_apk.yml)

### Code Layout

| Path | Contents |
| --- | --- |
| [`lib/app/`](lib/app/) | App entry UI, navigation, and theme integration |
| [`lib/features/`](lib/features/) | Library, reader, editor, RSS, and settings pages |
| [`lib/services/`](lib/services/) | SQLite index, streaming package codec, reading progress, feeds, and content extraction |
| [`lib/core/`](lib/core/) · [`lib/widgets/`](lib/widgets/) | Display preferences, themes, and shared widgets |
| [`lib/native/`](lib/native/) · [`native/moyue_core/`](native/moyue_core/) | C++ core library source, CMake build config, and Dart FFI bindings |
| [`android/app/src/main/kotlin/`](android/app/src/main/kotlin/) | Android native bridge (Media3 playback service, keyboard observer, image compression, intents) |
| [`docs/`](docs/) · [`test/`](test/) | Format specs, C++ core docs, and unit/widget tests |

## Feedback & Contributing

Issues and feature suggestions are welcome via [GitHub Issues](https://github.com/ouyangyanhuo/moyue/issues) (bilingual Chinese/English templates are provided). When reporting a bug, please include the app version, device model, OS version, and reproduction steps. For layout or feed parsing issues, sharing a minimal public example is appreciated.

## License

Moyue is developed by **Magneto** and open-sourced under the **GNU Affero General Public License v3.0 (AGPL-3.0)**, version 3 only (SPDX: `AGPL-3.0-only`). See [LICENSE](LICENSE) for full terms.
