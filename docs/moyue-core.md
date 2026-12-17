# 墨阅 C++ 核心库

流式导入 ZIP 和 .moyue 时，后台 isolate 通过 Dart FFI 调用 C++ 处理 STORE 和 DEFLATE 条目。动态库按需加载，每个 isolate 独立缓存。导出、内存导入和 EPUB 阅读不受影响。

## 解压流程

1. Dart 用 `PackageArchiveCodec.inspect` 检查整个目录，分配临时文件名。压缩包中的路径不会传给原生文件 API。
2. `lib/native/archive.dart` 打开条目，逐次读取最多 64 KiB 到原生缓冲区。C++ 使用 zlib 解压 DEFLATE，STORE 则直接使用输入。写入每块前检查长度，同步计算 CRC32 和 SHA-256。校验覆盖交给文件系统的数据，文件关闭失败也会中止导入。没有写后回读。
3. `moyue_entry_close` 释放上下文。正常结束时返回长度、CRC32 和 32 字节 SHA-256，Dart 核对中央目录和本地头，再交给原有导入事务。异常时传空结果指针，临时目录仍由 Dart 清理。

缺库、ABI 或符号不匹配时，STORE 和 DEFLATE 使用 Dart 回退。BZIP2 始终走 Dart。三种方法共用 archive 的限长解压，流式回退在文件写入时计算 CRC32 和 SHA-256。仅基准工具保留回读对照。原生解压报错后不会再解一次。

## 构建

- Android 使用 Flutter 指定的 NDK 和 Android SDK CMake 3.22.1。正常运行 `flutter build apk` 即可，Gradle 负责按 ABI 编译和打包。缺少 CMake 时可在 Android Studio 的 SDK Manager 中安装对应版本。
- Windows 和 Linux 使用 CMake 查找 zlib，未找到开发库时仅构建 ABI 查询接口。可用 `-DZLIB_ROOT=...` 指定安装目录。Windows 建议使用静态 zlib，动态链接时需同时部署 zlib DLL。Android 直接链接 NDK 提供的 zlib。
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

不传测试路径时仍可测试 Dart 回退。发布工作流在 Linux 上验证真实 FFI 调用，并检查分包和通用 APK 的动态库。

将上述测试文件替换为 `tool/archive_benchmark.dart` 可以比较 A（解压后回读）、B（Dart 写入时校验）与 C（C++ 写入时校验）。基准按 ABC、BCA、CAB 轮换，核对每个条目的长度、CRC 和摘要，输出三轮中位耗时。大小指未压缩内容，计时包含目录检查和临时文件写入，不包含造包、清理和数据库事务。

SHA-256 使用 [amosnier/sha-2](https://github.com/amosnier/sha-2) 的 C 实现，许可见 `native/moyue_core/third_party/sha256/LICENSE.md`。引入的 sha-256.c 和 sha-256.h 对应 Git blob 分别为 `51c491633571a2623bd3b2962a23d5ca44b56a02` 和 `18368e4d114499d0e9881b9a75df7aadc640dc8d`。

### 首次基准结果

在 Windows x64 上使用 Flutter 3.47.0 的测试进程与 MinGW Release 动态库，得到以下中位耗时（毫秒）。输入为合成数据，Dart 运行在测试环境中。手机端 Release 性能仍需单独测量。

| 解压后内容 | A 回读 | B Dart 单次写入 | C 原生 |
| --- | ---: | ---: | ---: |
| 1 MiB 文本 | 26 | 22 | 11 |
| 32 MiB DEFLATE | 543 | 412 | 215 |
| 64 MiB STORE | 995 | 979 | 388 |
| 64 MiB 文本和 64 MiB STORE | 2090 | 1911 | 942 |
| 4096 个 128 字节文件 | 5608 | 2604 | 990 |

## 扩展约定

对外接口在 `native/moyue_core/include/moyue_core.h` 声明，Dart 绑定在 `lib/native/src/core_ffi.dart`。保持版本查询函数签名稳定。破坏兼容性时同步递增 C++ 版本返回值和 Dart 的 `supportedAbi`。新增可选函数须检查符号是否存在。

耗时调用放在后台 isolate 或原生工作线程。跨边界使用 C 类型，明确缓冲区长度、所有权和释放方式，避免 C++ 异常跨越 FFI。
