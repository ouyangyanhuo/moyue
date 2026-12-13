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
  <a href="#local-development">Local Development</a> |
  <a href="https://github.com/ouyangyanhuo/moyue/issues">Report Issue</a> |
  <a href="README.md">简体中文</a>
</p>

Moyue focuses on paper-like typography, paired with Material 3 and Liquid Glass controls. Markdown and HTML are rendered with native Flutter widgets by default, with long Markdown documents loaded in chunks and reading positions preserved. For HTML files relying on complex styles or scripts, you can enable the system WebView in Settings.

## Features

| Feature | What You Can Do |
| --- | --- |
| Document Reader | Jump via table of contents, inspect EPUB footnotes, adjust font size, turn pages with paper/overlay animations or drag the progress bar, resume last reading position, and view LaTeX formulas, syntax-highlighted code blocks, zoomable lightbox images, and inline audio/video. |
| Local Library | Organize documents and e-books in nested folders, preview long titles by horizontal scrolling, drag-and-drop to reorder or move items, search by keyword, multi-select to share, and export folders as `.moyue` packages. |
| Document Editor | Switch between live Markdown and source modes, or edit TXT files with character encoding switching; includes a floating formatting bar (headings, list indentation, table row/column operations) and auto-save. |
| RSS / Atom | Subscribe to HTTPS feeds and read articles in-app. Attempt full-text web extraction when feeds only provide summaries. Cached feeds and article bodies are available offline. |
| Reading Appearance | Switch between Light, Dark, and reading color schemes, choose paper textures (Dowling, Cotton, Xuan) with adjustable intensity, or enable Ink Mode with reduced motion and grayscale images. UI supports Simplified Chinese and English. |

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
| `.txt` | Read and edit plain text documents, with character encoding switching and paged/scroll reading modes. |
| `.epub` | Import and read EPUB e-books directly on-device, with metadata, TOC navigation, footnote popups, and cross-chapter bookmarks. |
| `.html`, `.htm` | Read HTML. |
| `.moyue`, `.zip` | Import Moyue document packages containing multiple documents and relative-path media assets (images, audio, video). |

`.moyue` is a ZIP archive containing `meta.json` at the root (v2 format with a deduplicated `blobs/` pool and `STORE` mode for media). See [Moyue Document Package Format v2](docs/moyue-format-v2.md) for packaging rules, metadata examples, and import validation.

## Platforms & Data

| Platform | Support Status |
| --- | --- |
| Android | Primary development and release platform, with system file import and sharing. |
| iOS, macOS, Windows, Linux | Project scaffolding is included in the repository; platform support is experimental. |
| Web | Experimental build. Document contents and attachments are stored in memory and lost on page refresh. |

On Android, documents, feed caches, and reading preferences are stored locally on-device, and external files are imported via the system picker or share sheet. Refreshing feeds, extracting article full text, and loading remote images will access the corresponding websites.

## Local Development

### Prerequisites

- Flutter stable with Dart 3.13 or newer matching `^3.13.0` (Flutter 3.47.0 ships with Dart 3.13.0). See [`pubspec.yaml`](pubspec.yaml) for SDK constraints.
- Android development requires JDK 21 (matching CI), Android SDK, and an Android device or emulator. Gradle reads Android SDK configuration from the Flutter SDK.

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
flutter build apk --release --split-per-abi
```

APKs are output to `build/app/outputs/flutter-apk/`. Release signing can be configured locally via `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and `KEY_PASSWORD`. Without a complete configuration, Gradle uses debug signing.

Pushing a `v*` tag or manually triggering GitHub Actions runs the release workflow, which verifies the version in the About page, builds split-ABI and universal APKs, and generates SHA-256 checksums. [View Release Workflow](.github/workflows/build_apk.yml)

### Code Layout

| Path | Contents |
| --- | --- |
| [`lib/app/`](lib/app/) | App entry UI, navigation, and theme integration |
| [`lib/features/`](lib/features/) | Library, reader, editor, RSS, and settings pages |
| [`lib/services/`](lib/services/) | SQLite index, document packages, reading progress, feeds, and content extraction |
| [`lib/core/`](lib/core/) · [`lib/widgets/`](lib/widgets/) | Display preferences, themes, and shared widgets |
| [`test/`](test/) | Tests for rendering, storage, editing, and feeds |

## Feedback & Contributing

Issues and feature suggestions are welcome via [GitHub Issues](https://github.com/ouyangyanhuo/moyue/issues) (bilingual Chinese/English templates are provided). When reporting a bug, please include the app version, device model, OS version, and reproduction steps. For layout or feed parsing issues, sharing a minimal public example is appreciated.

## License

Moyue is developed by **Magneto** and open-sourced under the **GNU Affero General Public License v3.0 (AGPL-3.0)**, version 3 only (SPDX: `AGPL-3.0-only`). See [LICENSE](LICENSE) for full terms.
