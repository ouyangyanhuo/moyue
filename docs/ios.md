# 墨阅 iOS 开发

Runner 面向 iOS / iPadOS 15 及以上版本。书库、阅读、编辑和订阅沿用 Flutter 页面。当前锁文件要求 Dart 3.14 或更高的兼容版本。开发环境使用 Flutter 3.50.4、Xcode 27.3 和 CocoaPods 1.17.0。

## 从源码运行

在 macOS 安装 Xcode 和 iOS 模拟器运行时，确保命令行可用 Flutter 和 CocoaPods。从仓库根目录执行以下命令。

```sh
flutter pub get --enforce-lockfile
flutter build ios --simulator --debug --no-pub
open ios/Runner.xcworkspace
```

在 Xcode 选择 Runner 和目标模拟器，使用 Run 启动，使用 Test 执行 RunnerTests。首次构建会下载 media_kit 的二进制依赖。保留 Swift Package Manager 和 CocoaPods。当前 `media_kit_video` 和 `media_kit_libs_ios_video` 需要 CocoaPods，`MoyueCore` 和 `libwebp` 也由它管理。使用 `.xcworkspace` 打开工程，避免漏掉 Pods。

## 真机自测和分发

**用自己的 iPhone 或 iPad 测试**时，可以在 Xcode 的 Settings → Apple Accounts 登录免费 Apple 账号。选择 Runner 目标，在 Signing & Capabilities 开启自动签名，选择 Personal Team。若 Bundle Identifier 不可用，改成自己唯一的标识。连接设备并信任这台 Mac，按设备提示开启开发者模式，然后选择设备运行。需要脱离调试器启动时，在 Edit Scheme → Run 中选 Release 构建。免费描述文件有效期为 7 天，到期后需要重新签名安装。更新时保持团队和 Bundle Identifier 一致，删除应用前先导出重要文档。

**准备未签名 IPA** 时，在仓库根目录依次执行以下命令。不要让真机和模拟器构建同时写入同一个构建目录。

```sh
flutter pub get --enforce-lockfile
flutter build ios --release --no-codesign --no-pub
python3 tool/package_ios.py
(cd build/ios/ipa && shasum -a 256 -c *.ipa.sha256)
```

脚本默认读取 `build/ios/iphoneos/Runner.app`，也接受自定义的真机构建路径。它会检查 iPhoneOS 平台、arm64 架构、Flutter AOT 资源、动态库依赖、执行权限和归档完整性。生成的 `build/ios/ipa/Moyue-<版本>-<构建号>-ios-unsigned.ipa` 和 `.ipa.sha256` 可用于后续签名及文件校验。签名会改变文件哈希。

未签名 IPA 无法在普通 iPhone 或 iPad 上直接运行。使用侧载工具时，仍需用有效的开发签名和描述文件重新签名。**TestFlight** 需要有 Apple Developer Program 资格的团队，将签名构建上传到 App Store Connect 并邀请测试者。受邀测试者无需购买开发者会员。详见 [Apple 会员资格对比](https://developer.apple.com/support/compare-memberships/) 和 [TestFlight](https://developer.apple.com/testflight/)。

## iOS 行为

- 书库位于沙盒的 `Library/Application Support/Moyue`。从系统「文件」打开时，应用协调读取授权文件，暂存副本再导入书库。编辑、删除书库副本不应影响原文件。
- 独立 MD、HTML、HTM 文件上限为 8 MiB，TXT 为 40 MiB，EPUB 为 80 MiB。ZIP 和 `.moyue` 压缩包上限为 128 MiB。普通 ZIP 可以包含受支持的 Markdown、HTML 和资源文件，`.moyue` 要求根目录包含符合 [v2 格式](moyue-format-v2.md) 的 `meta.json`。
- 界面字号应用后立即生效。墨模式保存后可在重启前撤回。要应用新模式，请从应用切换器中向上轻扫关闭墨阅再打开。清空缓存只清理可重建的阅读排版、代码解析和封面预览缓存。
- 在应用内可调起系统分享面板。系统「打开方式」和应用内文件选择器都支持导入。本工程没有单独的 iOS 分享扩展，也不会请求 Android 的 APK 更新。

## 验收

- 在 iPhone 和 iPad 上检查书库、订阅、设置和横竖屏布局。新建 Markdown，编辑后返回并重新打开，检查内容保存和键盘遮挡。
- 从「文件」选择墨阅打开文档，分别测试完全退出和已在运行的情况。再通过「阅读」页的「+」批量选择文件。确认导入后源文件仍存在、再次编辑不改写原件。测试超限和无法读取的文件，确认没有残留文档。
- 切换墨模式检查图片，测试章节跳转、重启恢复位置和 iPad 分享弹窗。测试 iCloud 文件时还需检查下载中、取消和不可读的情况。
- 使用 `flutter analyze`、`flutter test` 检查共享代码。使用 `flutter test test/ios_platform_test.dart test/incoming_file_service_test.dart` 定向检查设置和文件接收。RunnerTests 在模拟器中检查原生阅读库加载、文件副本和大小限制、WebP 编码尺寸与透明度。未签名构建只能验证编译和链接，真机安装与启动需要另行验收。
