# 墨阅 C++ 核心库

第一阶段只提供 ABI 版本查询。打开文档、解压、校验和渲染仍走原有 Dart 实现。首次读取 `MoyueCore.isAvailable` 时才加载动态库，每个 isolate 独立缓存结果。应用启动时无需初始化。

## 构建

- Android 使用 Flutter 指定的 NDK 和 Android SDK CMake 3.22.1。正常运行 `flutter build apk` 即可，Gradle 负责按 ABI 编译和打包。缺少 CMake 时可在 Android Studio 的 SDK Manager 中安装对应版本。
- Windows 和 Linux 通过桌面项目的 CMake 安装规则打包，分别放在可执行文件旁的 `moyue_core.dll` 和 `lib/libmoyue_core.so`。
- Web、iOS、macOS 暂时返回不可用。库缺失、找不到版本符号或版本不兼容时，`isAvailable` 也返回 `false`。

## 验证

在项目根目录执行以下命令。需要 CMake 和宿主机 C++17 编译器。

```sh
cmake -S native/moyue_core -B build/core-host -DCMAKE_BUILD_TYPE=Release
cmake --build build/core-host --config Release
```

Linux 下运行

```sh
flutter test test/moyue_core_test.dart --dart-define=MOYUE_CORE_TEST_LIBRARY="$PWD/build/core-host/libmoyue_core.so"
```

Windows PowerShell 下运行

```powershell
$dll = Get-ChildItem build/core-host -Recurse -Filter moyue_core.dll | Select-Object -First 1
if (!$dll) { throw "找不到 moyue_core.dll" }
flutter test test/moyue_core_test.dart "--dart-define=MOYUE_CORE_TEST_LIBRARY=$($dll.FullName)"
```

不传测试路径时只检查缺库行为。发布工作流另行检查分包和通用 APK 是否包含对应架构的动态库。

## 扩展约定

对外接口在 `native/moyue_core/include/moyue_core.h` 声明，Dart 绑定在 `lib/native/src/core_ffi.dart`。保持版本查询函数签名稳定。破坏兼容性时同步递增 C++ 版本返回值和 Dart 的 `supportedAbi`。新增可选函数须检查符号是否存在。

耗时调用放在后台 isolate 或原生工作线程。跨边界使用 C 类型，明确缓冲区长度、所有权和释放方式，避免 C++ 异常跨越 FFI。
