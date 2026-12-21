# Lexbor 3.0.0

墨阅使用 Lexbor 的 HTML5 解析器。归档中只有编译所需的源码模块，没有预编译库。构建时由 CMake 在构建目录内解压。

上游使用 [Lexbor v3.0.0](https://github.com/lexbor/lexbor/releases/tag/v3.0.0)。许可证与版权声明保存在同目录的 LICENSE 和 NOTICE 中。

从[上游源码归档](https://codeload.github.com/lexbor/lexbor/tar.gz/refs/tags/v3.0.0)重新提取模块时，先核对归档 SHA-256 为 `eafaa79ef9871f0bbb1978eda8677d184f7ecdcaa203d7cd25b3f86e32c014c2`，再执行以下命令。

```sh
tar -xzf lexbor-3.0.0.tar.gz
tar -czf lexbor-html-3.0.0.tar.gz -C lexbor-3.0.0/source lexbor/core lexbor/dom lexbor/html lexbor/tag lexbor/ns lexbor/ports
```

这些模块保留了原始目录和源码，平台相关代码由 CMake 按目标系统选择。
