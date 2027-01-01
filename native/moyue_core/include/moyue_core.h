#pragma once

#include <stdint.h>
#include <stddef.h>

/* Windows 用 dllexport 导出接口，其他平台显式公开符号。 */
#if defined(_WIN32)
#define MOYUE_API __declspec(dllexport)
#else
#define MOYUE_API __attribute__((visibility("default")))
#endif

/* C++ 也使用 C 链接，Dart 可以按原始函数名查找符号。 */
#ifdef __cplusplus
extern "C"
{
#endif

/**
 * @brief 查询 Dart FFI 使用的核心库 ABI 版本。
 * @return 当前版本为 1。新增可选接口由 Dart 单独检查导出符号。
 */
MOYUE_API uint32_t moyue_core_abi_version(void);

/* FFI 状态码按声明顺序从 0 编号，必须与 Dart 端保持一致。 */
enum MoyueStatus
{
    MOYUE_OK,        // 操作成功
    MOYUE_INVALID,   // 参数无效或条目损坏
    MOYUE_TOO_LARGE, // 数据超出长度或容量限制
    MOYUE_IO_ERROR,  // 读写失败或导出任务无法继续
    MOYUE_NO_MEMORY  // 内存分配失败
};

/* 本地路径编码由 Dart FFI 和原生文件接口共同约定。 */
#ifdef _WIN32
typedef wchar_t MoyuePathChar;
#else
typedef char MoyuePathChar;
#endif

/**
 * @brief 顺序扫描 Markdown，所有位置均为 Dart UTF-16 码元偏移，区间左闭右开。
 * @param text 原文，无需结尾零字符。
 * @param length 原文码元数。
 * @param target 目标块长，传 0 时整篇保留一块。
 * @param chunks_only 编辑器传 1，只取块边界。
 * @param output 返回 uint32_t 索引，前四项是标题、资源、任务、引用定义表的起点。
 *               块表紧跟表头，每块四项，依次为起点、终点、首标题序号和标记。
 * @return 索引总项数，使用 moyue_markdown_free 释放。
 */
MOYUE_API size_t moyue_markdown_index(const void* text, uint32_t length, uint32_t target,
                                       int chunks_only, uint32_t** output);

/**
 * @brief 释放一次 Markdown 扫描返回的整张索引。
 * @param output moyue_markdown_index 返回的索引首地址。
 */
MOYUE_API void moyue_markdown_free(uint32_t* output);

/* TXT 的逻辑块只记录原文件位置，不保存正文。 */
typedef struct MoyueTxtBlock
{
    uint64_t offset;       /* 块在原文件内的字节偏移，不含文件头 BOM */
    uint32_t byte_length;  /* 原始字节长度，包含段尾的换行 */
    uint32_t char_count;   /* 换行统一为 LF 后的 UTF-16 码元数 */
} MoyueTxtBlock;

/**
 * @brief 生成连续滚动阅读所需的 TXT 块索引。
 * @param path 旧文档传入本地路径，导入时传空指针并使用 data。
 * @param data 导入中的原始文件字节。
 * @param size data 的字节数。
 * @param encoding 输入指定编码，输出识别后的实际编码和字节序。
 * @param blocks 返回的索引表，使用 moyue_txt_free 释放。
 * @return 块数量，读取失败返回 0。空文件也有一个空块。
 */
MOYUE_API size_t moyue_txt_index(const MoyuePathChar* path, const uint8_t* data,
                                size_t size, uint32_t* encoding, MoyueTxtBlock** blocks);

/**
 * @brief 从原文件读取一段连续的文本块。
 * @param path 本地文件路径。
 * @param offset 首块在文件中的偏移。
 * @param size 要读取的字节数。
 * @param output 由 Dart 分配的等长缓冲区。
 * @return 完整读取返回 MOYUE_OK，失败返回 MOYUE_IO_ERROR。
 */
MOYUE_API int moyue_txt_read(const MoyuePathChar* path, uint64_t offset,
                             size_t size, uint8_t* output);

/** @brief 释放 moyue_txt_index 分配的索引表。 */
MOYUE_API void moyue_txt_free(MoyueTxtBlock* blocks);

/**
 * @brief 计算内存数据的 SHA-256。
 * @param data   输入字节的起始地址。
 * @param size   输入长度，单位为字节。
 * @param digest 调用方提供的 32 字节输出缓冲区。
 */
MOYUE_API void moyue_sha256_bytes(const uint8_t* data, size_t size, uint8_t* digest);

/**
 * @brief 分块读取本地文件并计算 SHA-256。
 * @param path   以空字符结尾的本地文件路径。
 * @param digest 调用方提供的 32 字节输出缓冲区。
 * @return 成功返回 MOYUE_OK，打开或读取失败返回 MOYUE_IO_ERROR。
 */
MOYUE_API int moyue_sha256_file(const MoyuePathChar* path, uint8_t* digest);

/**
 * @brief 按 16 级灰度量化图像，扩散亮度误差并原地替换 RGB，保留透明度。
 * @param pixels 连续排列的 RGBA 字节，由调用方持有。
 * @param width  图像宽度，单位为像素。
 * @param height 图像高度，单位为像素。
 * @param ramp   按亮度排列的 16 个 0xRRGGBB 色值。
 * @param dark   保留参数（为保持 ABI 兼容而保留，始终忽略，图片不反色）。
 * @return 成功返回 MOYUE_OK，失败返回参数、尺寸或内存错误码。
 */
MOYUE_API int moyue_ink_quantize(uint8_t* pixels, uint32_t width, uint32_t height,
                                 const uint32_t* ramp, uint8_t dark);

/**
 * @brief 用 Lexbor 解析 UTF-8 文档，按 DOM 顺序输出节点与属性。
 * @param data 输入 HTML 或 XHTML，不要求以零结尾。
 * @param size 输入的字节数。
 * @param result 返回的节点数据，由 moyue_html_free 释放。
 * @return 节点数据的字节数，解析失败返回 0。
 */
MOYUE_API size_t moyue_html_parse(const uint8_t* data, size_t size, uint8_t** result);

/**
 * @brief 解析 RSS 正文，按阅读顺序返回标题、作者和内容块。
 * @param data     UTF-8 网页或正文片段。
 * @param size     输入字节数。
 * @param fragment 0 表示网页，1 表示已选定正文的片段。
 * @param result   连续结果缓冲区，调用方用 moyue_html_free 释放。
 * @return 成功返回缓冲区字节数，解析失败返回 0。
 */
MOYUE_API size_t moyue_rss_extract(const uint8_t* data, size_t size, uint8_t fragment,
                                  uint8_t** result);

/**
 * @brief 将普通长文编为可独立读取的 HTML 块，复杂文档返回完整节点流。
 * @param data UTF-8 正文。
 * @param size 输入字节数。
 * @param epub 保留旧版接口，非零时返回节点流。新章节使用 moyue_epub_prepare。
 * @param result 首字节 R 表示分块，其余沿用 moyue_html_parse 格式。
 * @return 结果字节数，调用方通过 moyue_html_free 释放结果。
 */
MOYUE_API size_t moyue_html_prepare(const uint8_t* data, size_t size, uint8_t epub,
                                    uint8_t** result);

/**
 * @brief 提取样式及外部样式引用，字段以零字节分隔。
 * @param data 原始 HTML 的 UTF-8 字节。
 * @param size 正文字节数。
 * @param result 由 moyue_html_free 释放的样式来源列表。
 * @return 结果字节数，没有样式时返回 0。
 */
MOYUE_API size_t moyue_html_styles(const uint8_t* data, size_t size, uint8_t** result);

/**
 * @brief 对已整理样式的长文进行分块，复杂布局返回原始节点流。
 * @param data 原始 HTML 的 UTF-8 字节。
 * @param size 正文字节数。
 * @param rules 选择器、属性名、属性值三元组，字段以零字节分隔。
 * @param length 规则表字节数。
 * @param result R 为正文片段，H 为带 body 的完整块，其他为节点流。
 * @return 结果字节数，调用方通过 moyue_html_free 释放结果。
 */
MOYUE_API size_t moyue_html_prepare_styled(const uint8_t* data, size_t size,
                                         const uint8_t* rules, size_t length, uint8_t** result);

/**
 * @brief 清洗 EPUB 正文，生成脚注、书签位置与分块数据。
 * @param data 解压后的 XHTML 原始字节。
 * @param size 输入字节数。
 * @param baseDir 章节在书内的目录，根目录传空字符串。
 * @param result 返回 P 格式章节数据，无正文时返回节点流，由 moyue_html_free 释放。
 * @return 输出字节数，解析失败返回 0。
 */
MOYUE_API size_t moyue_epub_prepare(const uint8_t* data, size_t size, const char* baseDir,
                                    uint8_t** result);

/**
 * @brief 释放解析结果。
 * @param result moyue_html_parse 返回的数据。
 */
MOYUE_API void moyue_html_free(uint8_t* result);

/* 只有 ZIP、EPUB 文件读取依赖 zlib。 */
#ifndef MOYUE_NO_ARCHIVE
/**
 * @brief 根据中央目录记录读取 EPUB 章节或资源，不写临时文件。
 * @param path 原书的本地路径。
 * @param offset ZIP 本地文件头在原书内的字节偏移。
 * @param method 压缩方式，0 为原文，8 为 DEFLATE。
 * @param compressed 压缩数据长度，不含文件头。
 * @param size 原文长度，也是 output 的容量。
 * @param crc 中央目录中的原文 CRC32。
 * @param output 由调用方分配和释放的原文缓冲区。
 * @return 成功返回 MOYUE_OK，失败返回文件或格式错误码。
 */
MOYUE_API int moyue_epub_read(const MoyuePathChar* path, uint32_t offset, uint32_t method,
                              uint32_t compressed, uint32_t size, uint32_t crc, uint8_t* output);

/**
 * @brief 读取并解析本地 EPUB 章节，解压后的 XHTML 只在本次调用中使用。
 * @param path 原书的本地路径。
 * @param offset 章节本地文件头的字节偏移。
 * @param method ZIP 压缩方式，0 为 STORE，8 为 DEFLATE。
 * @param compressed 压缩数据长度，不含文件头。
 * @param size XHTML 原文字节数。
 * @param crc 中央目录中的原文 CRC32。
 * @param baseDir 章节在书内的目录，用于解析相对路径。
 * @param result 章节分块或节点流，由调用方通过 moyue_html_free 释放。
 * @param resultSize 解析结果的字节数。
 * @return 成功返回 MOYUE_OK，读取或解析失败时返回相应错误码。
 */
MOYUE_API int moyue_epub_read_chapter(const MoyuePathChar* path, uint32_t offset, uint32_t method,
                                      uint32_t compressed, uint32_t size, uint32_t crc,
                                      const char* baseDir, uint8_t** result, size_t* resultSize);

/* EPUB 扫描的输入和结果按书脊顺序一一对应，布局与 Dart 的 _ScanEntry 一致。 */
typedef struct
{
    const uint8_t* data; // 去掉 ZIP 本地文件头的压缩数据
    uint8_t* title;      // 首个候选标题的原始 XHTML，由调用方用 moyue_html_free 释放
    uint32_t method;     // 0 为 STORE，8 为 DEFLATE
    uint32_t compressed; // 压缩字节数
    uint32_t size;       // 解压后的字节数
    uint32_t crc;        // 中央目录声明的 CRC32
    uint32_t needTitle;  // 目录中没有标题时为 1
    uint32_t titleSize;  // 标题的 UTF-8 字节数
    uint32_t chars;      // 正文按 UTF-16 码元统计的字数
} MoyueEpubScan;

/**
 * @brief 批量解压并统计 EPUB 章节，不构建正文 DOM。
 * @param entries 已清零结果字段的章节数组，返回后由调用方释放。
 * @param count 本批章节数。
 * @param threads 包含调用线程的线程上限，0 表示自动选择。
 * @return 成功返回 MOYUE_OK，失败返回条目或内存错误码。
 */
MOYUE_API int moyue_epub_scan(MoyueEpubScan* entries, uint32_t count, uint32_t threads);

// 每个 ZIP 条目对应一个上下文，Dart 只持有它的指针。
typedef struct MoyueEntry MoyueEntry;

/* 解压后的原文信息。字段顺序和宽度须与 Dart 的 _Digest 一致。 */
typedef struct
{
    uint64_t size;      // 实际写入的原文字节数
    uint32_t crc32;     // 原文 CRC32
    uint8_t sha256[32]; // 原文 SHA-256 的 32 个原始字节
} MoyueDigest;

/**
 * @brief 打开单个 ZIP 条目的暂存文件并初始化校验状态。
 * @param path          Dart 在暂存目录内生成的本地路径。
 * @param method        ZIP 方法编号，0 为 STORE，8 为 DEFLATE。
 * @param expected_size 中央目录声明的原文长度，单位为字节。
 * @return 成功返回条目指针，失败返回空指针。成功后必须调用一次 moyue_entry_close。
 */
MOYUE_API MoyueEntry* moyue_entry_open(const MoyuePathChar* path, uint32_t method,
                                       uint64_t expected_size);

/**
 * @brief 处理一块 ZIP 条目数据，必要时解压后写入暂存文件。
 * @param entry 当前条目的上下文。
 * @param data  不含 ZIP 文件头的输入块，返回后调用方可复用。
 * @param size  本次输入的字节数。
 * @return 成功返回 MOYUE_OK，失败返回解压、长度或写入错误码。
 */
MOYUE_API int moyue_entry_write(MoyueEntry* entry, const uint8_t* data, uint32_t size);

/**
 * @brief 结束条目写入并释放上下文，暂存文件由 Dart 统一清理。
 * @param entry  打开成功的条目，返回后指针失效。
 * @param result 接收原文长度和摘要，取消导入时传空指针。
 * @return 成功返回 MOYUE_OK，关闭失败或条目不完整时返回相应错误码。
 */
MOYUE_API int moyue_entry_close(MoyueEntry* entry, MoyueDigest* result);

/* 每个导出任务对应一个上下文，Dart 只持有指针。 */
typedef struct MoyueWriter MoyueWriter;

/**
 * @brief 创建一个 ZIP 导出任务，文件在执行任务时打开。
 * @param path  输出路径，调用方保留至任务执行结束。
 * @param limit 整个 ZIP 文件允许写入的最大字节数。
 * @return 成功返回任务指针，分配失败返回空指针。
 */
MOYUE_API MoyueWriter* moyue_writer_open(const MoyuePathChar* path, uint32_t limit);

/**
 * @brief 登记磁盘文件，执行任务时再读取文件内容。
 * @param writer 当前导出任务。
 * @param name   UTF-8 包内路径，保留至任务执行结束。
 * @param source 本地源文件路径，保留至任务执行结束。
 * @param size   源文件登记时的字节数。
 * @param method ZIP 方法编号，0 为 STORE，8 为 DEFLATE。
 * @return 登记成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
 */
MOYUE_API int moyue_writer_add_file(MoyueWriter* writer, const char* name,
                                    const MoyuePathChar* source, uint32_t size,
                                    uint32_t method);

/**
 * @brief 登记内存条目，调用方保留名称和数据至任务执行结束。
 * @param writer 当前导出任务。
 * @param name   UTF-8 包内路径。
 * @param data   原文缓冲区。
 * @param size   原文字节数。
 * @param method ZIP 方法编号，0 为 STORE，8 为 DEFLATE。
 * @return 登记成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
 */
MOYUE_API int moyue_writer_add_bytes(MoyueWriter* writer, const char* name,
                                     const uint8_t* data, uint32_t size,
                                     uint32_t method);

/**
 * @brief 按登记顺序生成 ZIP 文件，每个任务只执行一次。
 * @param writer  已登记完全部条目的导出任务。
 * @param threads 0 表示自动调度，1 至 4 指定线程上限，包含调用线程。
 * @return 成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
 */
MOYUE_API int moyue_writer_run(MoyueWriter* writer, uint32_t threads);

/**
 * @brief 释放导出任务及尚未写出的压缩结果。
 * @param writer 待释放的任务，源路径和原文仍归调用方所有。
 */
MOYUE_API void moyue_writer_close(MoyueWriter* writer);
#endif // MOYUE_NO_ARCHIVE

#ifdef __cplusplus
}
#endif
