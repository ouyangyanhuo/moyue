# 墨阅 C++ 核心库

`native/moyue_core` 是墨阅的 C++17 原生核心库，通过 Dart FFI 承接以下计算与 I/O 密集模块：

- **ZIP / `.moyue` 流式解压与多线程导出**（`archive.cpp`、`archive_writer.cpp`，依赖 `zlib`）
- **文件与内存 SHA-256**（`hash.cpp`、`third_party/sha256/sha-256.c`）
- **墨模式 16 阶图像量化**（`ink_image.cpp`）
- **HTML / EPUB 原生解析、按偏移直读与章节分块**（`html.cpp`、`html_section.cpp`、`epub_section.cpp`、`epub.cpp`、`epub_scan.cpp`、`third_party/lexbor/`）
- **Markdown 分块、目录、任务与资源索引**（`markdown.cpp`）
- **大 TXT 分块索引与按段读取**（`txt.cpp`）

动态库按需加载，每个 isolate 独立缓存。纯内存 ZIP 编解码与 Web 平台沿用 Dart 实现。

## 解压流程

1. Dart 用 `PackageArchiveCodec.inspect` 检查整个目录，分配临时文件名。压缩包中的路径不会传给原生文件 API。
2. `lib/native/archive.dart` 打开条目，逐次读取最多 64 KiB 到原生缓冲区。C++ 使用 zlib 解压 DEFLATE，STORE 则直接使用输入。写入每块前检查长度，同步计算 CRC32 和 SHA-256。校验覆盖交给文件系统的数据，文件关闭失败也会中止导入。没有写后回读。
3. `moyue_entry_close` 释放上下文。正常结束时返回长度、CRC32 和 32 字节 SHA-256，Dart 核对中央目录和本地头，再交给原有导入事务。异常时传空结果指针，临时目录仍由 Dart 清理。

缺库、ABI 或符号不匹配时，STORE 和 DEFLATE 使用 Dart 回退。BZIP2 始终走 Dart。三种方法共用 archive 的限长解压，流式回退在文件写入时计算 CRC32 和 SHA-256。仅基准工具保留回读对照。原生解压报错后不会再解一次。

## 导出流程

1. `package_stream_io.dart` 在后台检查路径、重复名称、条目数、单文件和总大小，沿用原有媒体直存规则。磁盘文件只传路径和长度，`meta.json` 等内存条目复制到 FFI Arena。所有输入在工作线程退出后统一释放。
2. `archive_writer.cpp` 按原顺序把连续的 DEFLATE 条目分批。每批按 zlib `deflateBound` 预留的压缩结果合计最多 16 MiB。这个上限不含输入、线程缓冲区、zlib 状态和目录。单个条目独占一批或超过预算时，按 64 KiB 流式写入并回填本地头。STORE 直接复制。
3. 每个线程独立读取文件、计算 CRC32 和压缩。调用线程参与计算，等本批工作线程退出后按登记顺序写入，最后写中央目录。使用 ZIP32、UTF-8 文件名、裸 DEFLATE 级别 1。ZIP 条目日期固定为 1980-01-01，文档时间仍由 `meta.json` 保存。
4. Windows 测试中单独调用 zlib 也出现过成功返回但解压内容错误的情况。因此 Windows 在压缩线程内同步解码输出块，核对长度和 CRC32。校验失败、文件长度变化、读写错误或最终 ZIP 超限都会终止导出。外层清理整个临时目录。只有库、ABI 或写入符号不可用时才走 Dart 回退。

自动模式统计小于 16 MiB 的 DEFLATE 条目。按下表从上到下选择线程数，受硬件并发数、实际条目数和每批大小限制。最多创建三个额外线程，单个文件内部不拆流。少于 64 项且压缩上界之和低于 128 KiB 的小批次直接顺序执行。

| 首个满足的条件 | 线程上限，含调用线程 |
| --- | ---: |
| 合计超过 16 MiB | 4 |
| 合计超过 8 MiB 或至少 1024 项 | 3 |
| 合计超过 2 MiB | 2 |
| 其他 | 1 |

## 文件 SHA-256 与图片去重

`MoyueHash` 统一返回 64 位小写十六进制摘要。旧数据库、CAS 路径和包格式保持不变。

- 内存数据通过 `moyue_sha256_bytes` 计算。FFI 只复制传入的字节视图。达到 256 KiB 时在后台 isolate 中计算，已经在后台执行的解包和保存操作直接使用同步接口。
- 导出时优先复用已有摘要。需要补算时，`moyue_sha256_file` 只接收本地路径和输出缓冲区，顺序读取 64 KiB 数据块。打开或读取失败会中止操作。Windows 路径使用 UTF-16，其他平台使用 UTF-8。
- ZIP 内的原图沿用解包摘要。相同源摘要、扩展名和压缩设置的图片在一次导入中只处理一次。缓存只保存最终路径、摘要、大小、MIME 和压缩质量，每条逻辑引用仍独立入库。原图直接使用暂存文件，转码后按最终字节生成新地址。
- `.moyue` 中实际存在的资源必须与 `blobs` 声明的摘要一致。已优化或本地已存在的图片最多读取 256 字节识别类型。写入失败时只清理本次新增的文件。
- 原生库或哈希符号不可用时沿用 Dart 的 `crypto`。原生读盘失败不重试。Web 仅使用内存接口。以后接入 iOS 时需将 `hash.cpp` 与 `sha-256.c` 编入目标并接入符号加载。

## 墨模式图片

阅读器、图片预览与长图导出共用 `InkImageProcessor.process`。Flutter 串行解码、缩放和回读首帧 RGBA，常驻后台 isolate 通过 `lib/native/src/ink_image_ffi.dart` 调用一次 `moyue_ink_quantize`，最后在主 isolate 重建图片。

- 像素计算只有 `native/moyue_core/src/ink_image.cpp` 一份实现。调用方提供连续的 RGBA 缓冲区及主题中的 16 个 RGB 色值。C++ 原地写回 RGB，保留 Alpha。FFI 在释放原生内存前把结果复制进 `TransferableTypedData`。
- 亮度、S 曲线和误差扩散运算用双精度；为避免深色模式下图片反色，统一使用正向 16 阶主题灰度，接口中的 `dark` 参数仅作为 ABI 兼容占位保留并始终忽略。两行滚动缓冲区保存单精度，每次更新后按原算法舍入。宽度为 2048 时两行合计 16 KiB，不含 RGBA 数据。Floyd–Steinberg 按从左到右、从上到下的顺序处理，禁止浮点乘加融合。
- 库或符号不可用时返回明确错误。阅读器显示占位，灯箱显示加载失败，长图导出中断并释放已载入图片。没有 Dart 像素算法回退。
- 原生接口采用 C ABI 和标准 C++17，不依赖 zlib 或平台图形 API。以后接入 iOS 需要把实现和版本查询编入 Xcode 目标，保留导出符号，设置相同浮点选项并补充 Dart 加载逻辑。

## HTML / EPUB 原生解析与章节分块

使用 `flutter test tool/reader_benchmark.dart -r expanded` 并传入下方的动态库参数。可附加 `--dart-define=EPUB_SAMPLE=<本地 EPUB 路径>` 测量指定书籍的索引耗时。基准预热一次，取七次中位数，计时不含 Flutter 排版和绘制。

HTML 与 EPUB 解析集成离线逐文件编译的 [Lexbor v3.0.0](https://github.com/lexbor/lexbor/releases/tag/v3.0.0)（源码位于 `native/moyue_core/third_party/lexbor/`，完整许可收录在 `assets/licenses/bundled_projects.txt`），由 `lib/native/html.dart` 与 `lib/native/epub.dart` 绑定：

- **通用 HTML 解析（`moyue_html_parse`）**：解析 UTF-8 HTML / XHTML，按 DOM 顺序编码输出节点与属性字节流，调用方通过 `moyue_html_free` 释放。
- **长 HTML 分块预准备（`moyue_html_prepare`）**：普通长正文编为以首字节 `R` 标识的独立 HTML 分块供视口按需读取；依赖复杂排版的文档沿用同一次解析返回的完整节点流。
- **EPUB 导入扫描**（`moyue_epub_scan`）由 Dart 读取中央目录、书目和目录标题，按书脊顺序传入 STORE 或 DEFLATE 数据。每批最多 256 章，压缩与原文长度合计以 8 MiB 为预算，超出预算的单章单独处理。C++ 校验长度和 CRC32，按 UTF-16 码元统计正文，跳过标签、脚本、样式、注释、ASCII 空白和全角空格。实体按源码长度统计。缺少目录标题时返回首个标题片段。导入任务在批次之间处理取消。
- **本地章节直读**（`moyue_epub_read_chapter`）在阅读 isolate 中一次调用完成按偏移读取、校验、解压和 Lexbor 解析。Dart 只接收章节分块或节点流，继续使用 `epub:4` 缓存。插图等资源仍按字节读取。
- **EPUB 按偏移直读（`moyue_epub_read`，依赖 `zlib`）**：依据中央目录记录的本地头偏移、压缩方式（`STORE` / `DEFLATE`）、长度与 CRC32 直接从原书读取章节或资源字节，不产生临时文件。
- **EPUB 章节清洗与分块（`moyue_epub_prepare`）**：接收解压后的 XHTML 原始字节与章节书内目录 `baseDir`，一次性完成正文清洗，提取脚注、书签位置与图片路径并输出 `P` 格式分块数据（供持久化章节缓存 `epub:4` 原生字节直写与按需解码）；无正文时回退返回节点流。
- **自动回退**：原生库或符号不可用时自动回退至 Dart 的 `html` / `archive` 实现。

## Markdown 结构索引

`moyue_markdown_index` 顺序读取 UTF-16 原文，返回连续的 `uint32_t` 索引。前四项依次指向标题、资源、任务、引用定义，块表紧随表头。每块 16 字节，保存起点、终点、首标题序号和引用标记。范围都是左闭右开，直接对应 Dart 的 `substring`。FFI 复制结果后调用 `moyue_markdown_free`。

- 阅读器对不足 1800 个码元的正文保留单块，长文的目标块长为 480。缓存按原文与索引估算大小，最多保留四篇、合计 4 MiB。视口请求分块时才截取正文，跨块引用定义按需附加。
- 目录按标题区间解析行内格式。任务框保留勾选字符的绝对偏移，等长替换直接复用索引。长图分享读取图片链接，文档移动和导出额外收集媒体、封面及附件。路径校验和实际读取仍由 Dart 处理。
- 即时编辑器从 16000 个码元起只请求分块边界，目标块长为 3200。Web 和缺少该接口的旧库沿用 Dart 路径。索引不写入数据库。
- 使用 `flutter test tool/markdown_benchmark.dart -r expanded` 并传入下方的动态库参数。基准预热四次，取九次中位数，涵盖 UTF-16 传输、原生扫描和结果复制，不含 Flutter 排版和绘制。

## TXT 分块索引与按段读取

大体积 TXT 文档的连续滚动阅读由 `native/moyue_core/src/txt.cpp` 与 `lib/native/txt.dart` 提供索引与按需读取：

- **构建块索引（`moyue_txt_index`）**：导入阶段直接读取内存字节，旧书或延迟建索引阶段读取本地文件路径，识别编码与字节序，输出仅包含原文件字节偏移（不含 BOM）、原始字节长度与 LF 归一化 UTF-16 码元数的 `MoyueTxtBlock` 索引表，由 `moyue_txt_free` 释放。
- **按段读取（`moyue_txt_read`）**：阅读视口滚动时按偏移与长度从原文件直接读取连续文本块，无需把整篇大文本一次性载入内存。
- **自动回退**：原生库或符号不可用时回退至 Dart 侧解析。

## 构建

- Android 使用 Flutter 指定的 NDK 和 Android SDK CMake 3.22.1。正常运行 `flutter build apk` 即可，Gradle 负责按 ABI 编译和打包。缺少 CMake 时可在 Android Studio 的 SDK Manager 中安装对应版本。
- Windows 和 Linux 使用 CMake 查找 zlib，未找到开发库时定义 `MOYUE_NO_ARCHIVE`，仍构建 ABI 查询、SHA-256、墨模式图像量化、Lexbor HTML/EPUB 解析与 TXT 分块索引接口（仅 `archive.cpp`、`archive_writer.cpp`、`epub.cpp` 与 `epub_scan.cpp` 依赖 zlib 和 Threads）。可用 `-DZLIB_ROOT=...` 指定安装目录。Windows 建议使用静态 zlib，动态链接时需同时部署 zlib DLL。Android 直接链接 NDK 提供的 zlib。
- Web、iOS、macOS 暂时返回不可用。库缺失、找不到版本符号或版本不兼容时，`isAvailable` 也返回 `false`。

## 验证

在项目根目录执行以下命令。需要 CMake 和宿主机 C++17 编译器。

```sh
cmake -S native/moyue_core -B build/core-host -DCMAKE_BUILD_TYPE=Release
cmake --build build/core-host --config Release
```

Linux 下运行

```sh
flutter test test/moyue_core_test.dart test/native_hash_test.dart test/document_package_validation_test.dart test/archive_writer_test.dart test/image_compression_and_cas_test.dart test/ink_mode_test.dart test/ink_image_native_test.dart test/native_html_parser_test.dart test/native_epub_test.dart test/native_txt_test.dart test/native_markdown_test.dart --dart-define=MOYUE_CORE_TEST_LIBRARY="$PWD/build/core-host/libmoyue_core.so"
```

Windows PowerShell 下运行

```powershell
$dll = Get-ChildItem build/core-host -Recurse -Filter moyue_core.dll | Select-Object -First 1
if (!$dll) { throw "找不到 moyue_core.dll" }
flutter test test/moyue_core_test.dart test/native_hash_test.dart test/document_package_validation_test.dart test/archive_writer_test.dart test/image_compression_and_cas_test.dart test/ink_mode_test.dart test/ink_image_native_test.dart test/native_html_parser_test.dart test/native_epub_test.dart test/native_txt_test.dart test/native_markdown_test.dart "--dart-define=MOYUE_CORE_TEST_LIBRARY=$($dll.FullName)"
```

不传测试路径且宿主机没有原生库时，测试 ZIP 的 Dart 回退和墨模式图片的不可用处理。指定测试库时，缺少哈希或墨模式符号会使测试失败。发布工作流在 Linux 上验证真实 FFI 调用，并检查分包和通用 APK 的动态库。

### 哈希与 CAS 基准

将上述测试命令的文件列表替换为 `tool/hash_benchmark.dart`，保留动态库参数。输出中的 `native=true` 表示已加载原生哈希接口。

Windows x64、MinGW Release 动态库、Flutter 测试宿主上的三轮中位数如下。文件测试包含打开文件的时间，原生文件接口还包含后台调度时间。重复读取可能命中系统文件缓存。

| 输入 | Dart 内存 | 原生内存 | Dart 文件流 | 原生文件 |
| --- | ---: | ---: | ---: | ---: |
| 64 KiB | 0.82 ms | 0.36 ms | 1.97 ms | 0.82 ms |
| 1 MiB | 12.61 ms | 6.03 ms | 15.56 ms | 6.08 ms |
| 64 MiB | 803.61 ms | 373.85 ms | 942.73 ms | 358.16 ms |

导入基准使用 100 个 120 KiB 的 STORE 条目、磁盘存储和 SQLite，压缩器固定生成 4 KiB 测试数据。下表记录改动前后的同一组测试。计时包含暂存、哈希、文件写入和入库，无法代表手机上真实 WebP 编码的耗时。

| 不同内容数 | 旧压缩次数 | 新压缩次数 | 两版最终文件数 | 旧耗时 | 新耗时 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 100 | 100 | 100 | 100 | 727 ms | 702 ms |
| 20 | 100 | 20 | 20 | 423 ms | 332 ms |
| 1 | 100 | 1 | 1 | 337 ms | 249 ms |

### 解包基准

将上述测试文件替换为 `tool/archive_benchmark.dart` 可以比较 A（解压后回读）、B（Dart 写入时校验）与 C（C++ 写入时校验）。基准按 ABC、BCA、CAB 轮换，核对每个条目的长度、CRC 和摘要，输出三轮中位耗时。大小指未压缩内容，计时包含目录检查和临时文件写入，不包含造包、清理和数据库事务。

SHA-256 使用 [amosnier/sha-2](https://github.com/amosnier/sha-2) 的 C 实现，许可见 `native/moyue_core/third_party/sha256/LICENSE.md`。引入的 sha-256.c 和 sha-256.h 对应 Git blob 分别为 `51c491633571a2623bd3b2962a23d5ca44b56a02` 和 `18368e4d114499d0e9881b9a75df7aadc640dc8d`。

### 墨模式图片基准

在 Windows PowerShell 中沿用前面的 `$dll`。运行基准时传入新编译的库即可。

```powershell
flutter test tool/ink_image_benchmark.dart -r expanded "--dart-define=MOYUE_CORE_TEST_LIBRARY=$($dll.FullName)"
```

下表记录迁移前后的 Windows x64 实测值，使用 Flutter 测试进程和 MinGW Release 动态库。两轮测试都限定在本机逻辑处理器 16–31，应用没有设置处理器亲和性。使用同一固定种子的合成 RGBA 图片，明暗交替，每组预热一次，单图测 7 次，连续组测 20 次。数值为毫秒，取排序后中间位置的样本。

| 图片尺寸 | Dart 算法 | C++ 调用 | 进出原生缓冲区复制 | Dart 全流程 | C++ 全流程 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 256 × 256 | 5.57 | 1.37 | 0.12 | 9.01 | 4.40 |
| 1024 × 1024 | 93.86 | 25.04 | 1.34 | 118.54 | 56.98 |
| 1280 × 1280 | 152.32 | 37.21 | 2.25 | 203.93 | 84.23 |
| 2048 × 2048 | 377.66 | 101.95 | 5.91 | 487.21 | 214.87 |
| 连续 20 张 1024 × 1024，每张 | 93.96 | 25.94 | 1.47 | 123.97 | 56.17 |

全流程从传入已编码 PNG 到返回 `ui.Image`，包括解码、回读、调度、转换和图片重建，不含生成输入 PNG 和页面绘制。复制列单独测量向原生内存写入及将结果装入 `TransferableTypedData`，不含内存分配和跨 isolate 调度。连续组在每张处理结束时采样，C++ 版进程 RSS 的起始、最高采样值和结束值分别为 176、188、167 MiB。该数值包含 Flutter 测试框架，可能漏掉瞬时峰值。手机端尚未实测。

迁移时对 9 种尺寸的明暗模式共 18 组原始 RGBA 数据逐字节比较，全部一致。仓库保留小图的标准色阶序列和透明度测试，旧版计时数据仅作历史参考。

### 导入基准结果

在 Windows x64 上使用 Flutter 3.47.0 的测试进程与 MinGW Release 动态库，得到以下中位耗时（毫秒）。输入为合成数据，Dart 运行在测试环境中。手机端 Release 性能仍需单独测量。

| 解压后内容 | A 回读 | B Dart 单次写入 | C 原生 |
| --- | ---: | ---: | ---: |
| 1 MiB 文本 | 26 | 22 | 11 |
| 32 MiB DEFLATE | 543 | 412 | 215 |
| 64 MiB STORE | 995 | 979 | 388 |
| 64 MiB 文本和 64 MiB STORE | 2090 | 1911 | 942 |
| 4096 个 128 字节文件 | 5608 | 2604 | 990 |

### 导出基准

沿用前面的构建方式和动态库路径，测试文件改成 `tool/archive_export_benchmark.dart`。例如在 PowerShell 中执行

```powershell
flutter test tool/archive_export_benchmark.dart -r expanded "--dart-define=MOYUE_CORE_TEST_LIBRARY=$($dll.FullName)"
```

每组用同一批磁盘文件并附加一份内存中的 `meta.json`。三轮轮换六种配置，记录中位毫秒和输出字节数。计时从导出预检到关闭 ZIP 文件，排除造数据、分享、CAS 检查和回读。每次计时后由 Dart 解压并逐项核对顺序、CRC32 与原文，校验失败将使测试失败。

下表使用 Windows x64、Flutter 3.47.0 测试进程和 MinGW Release 动态库。为隔离本机 zlib 偶发校验失败的问题，六组测试进程均限定在 i9-14900HX 的逻辑处理器 16–31。应用不设置处理器亲和性。数据包含 Windows 压缩线程内的校验开销，手机端尚未实测。

| 合成输入 | Dart | C++ 1 | 2 | 3 | 4 | 自动 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 单个 1 MiB | 14.0 | 15.9 | 14.8 | 16.1 | 16.3 | 14.2 |
| 单个 32 MiB | 311.8 | 456.1 | 455.7 | 460.0 | 458.8 | 452.4 |
| 32 × 1 MiB | 330.7 | 469.3 | 244.2 | 163.7 | 133.0 | 133.5 |
| 128 × 512 KiB | 720.2 | 940.8 | 485.7 | 340.8 | 252.0 | 253.8 |
| 64 MiB STORE | 105.0 | 114.0 | 117.4 | 117.8 | 112.8 | 117.2 |
| 64 × 1 MiB 加 64 MiB STORE | 760.6 | 1050.1 | 588.5 | 432.8 | 363.4 | 357.6 |
| 4095 × 128 字节加元数据 | 2178.1 | 1159.1 | 863.1 | 816.8 | 854.4 | 829.5 |
| 16 × 1 MiB 高熵数据 | 430.2 | 439.0 | 246.8 | 171.1 | 142.1 | 139.5 |

以 128 × 512 KiB 为例，自动模式吞吐量约 252 MiB/s，Dart 约 89 MiB/s。四线程相对 C++ 单线程加速 3.73 倍，并行效率约 93%。Dart 和自动模式的 ZIP 大小分别占输入的 33.38% 和 33.43%。单个大文件和纯 STORE 不受益于条目并行。

本次另用 Windows `GetProcessTimes` 和每 5 ms 一次的 `ProcessInfo.currentRss` 采样。128 × 512 KiB 时 Dart 与自动模式的进程 CPU 时间中位数为 703 和 844 ms，进程 RSS 峰值中位数为 187 和 176 MiB。混合包分别为 781 和 953 ms、317 和 304 MiB。进程内存含测试框架和前一轮校验留存的堆空间，采样也可能漏掉瞬时峰值。多线程减少了等待时间，消耗的 CPU 时间可能增加。

## 扩展约定

对外接口在 `native/moyue_core/include/moyue_core.h` 声明。Dart 侧由 `lib/native/src/core_ffi.dart` 加载动态库，`archive.dart`、`archive_writer.dart`、`hash.dart`、`html.dart`、`epub.dart`、`txt.dart` 与 `src/ink_image_ffi.dart` 分别绑定对应模块。保持版本查询函数签名稳定。破坏兼容性时同步递增 C++ 版本返回值和 Dart 的 `supportedAbi`。新增可选函数须检查符号是否存在。

耗时调用放在后台 isolate 或原生工作线程。跨边界使用 C 类型，明确缓冲区长度、所有权和释放方式，避免 C++ 异常跨越 FFI。
