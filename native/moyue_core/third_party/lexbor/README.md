# Lexbor 3.0.0

墨阅从 [Lexbor v3.0.0](https://github.com/lexbor/lexbor/releases/tag/v3.0.0) 的 `source/lexbor` 目录选取 HTML 解析所需的源文件和头文件。CMake 按本目录的 [编译清单](CMakeLists.txt) 离线编译。上游 POSIX 和 Windows 的 `memory.c` 内容相同，统一放在 `core/memory.c`。

[上游源码包](https://codeload.github.com/lexbor/lexbor/tar.gz/refs/tags/v3.0.0) 的 SHA-256 为 `eafaa79ef9871f0bbb1978eda8677d184f7ecdcaa203d7cd25b3f86e32c014c2`。更新时需重新核对两种平台的内存实现和编译依赖。

分块时使用 `html/serialize.c` 和 `html/serialize.h` 输出独立的 HTML 片段，保留标签、属性和实体转义。

版权声明和许可全文收录在 [bundled_projects.txt](../../../../assets/licenses/bundled_projects.txt) 的 Lexbor 条目中。
