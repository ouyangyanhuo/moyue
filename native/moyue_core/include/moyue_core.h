#pragma once

#include <stdint.h>
#include <stddef.h>

#if defined(_WIN32)
#define MOYUE_API __declspec(dllexport)
#else
#define MOYUE_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Dart 加载动态库时检查此版本。只有旧接口不再兼容时才递增。
MOYUE_API uint32_t moyue_core_abi_version(void);

enum MoyueStatus { MOYUE_OK, MOYUE_INVALID, MOYUE_TOO_LARGE, MOYUE_IO_ERROR, MOYUE_NO_MEMORY };

/* 本地路径编码由 Dart FFI 和原生文件接口共同约定。 */
#ifdef _WIN32
typedef wchar_t MoyuePathChar;
#else
typedef char MoyuePathChar;
#endif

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

// pixels 是连续的 width × height × 4 字节 RGBA，ramp 为 16 个 0xRRGGBB 色值。
// 原地替换 RGB，保留 Alpha。两个缓冲区都归调用方所有，只在本次调用内使用。
MOYUE_API int moyue_ink_quantize(uint8_t* pixels, uint32_t width, uint32_t height,
                                 const uint32_t* ramp, uint8_t dark);

#ifndef MOYUE_NO_ARCHIVE
// 每个 ZIP 条目对应一个上下文，Dart 只持有它的指针。
typedef struct MoyueEntry MoyueEntry;

// 字段顺序和宽度须与 lib/native/archive.dart 中的 _Digest 一致。
// 长度和两种校验值均针对解压后的内容，SHA-256 返回原始字节。
typedef struct {
  uint64_t size;
  uint32_t crc32;
  uint8_t sha256[32];
} MoyueDigest;

// path 由 Dart 在暂存目录中生成。method 取 0（STORE）或 8（DEFLATE）。
// 打开失败返回空指针。打开成功后，即使中途写入失败也要调用一次 close。
MOYUE_API MoyueEntry* moyue_entry_open(const MoyuePathChar* path, uint32_t method,
                                      uint64_t expected_size);

// 输入为条目的原始数据块，不含 ZIP 文件头。返回后 Dart 即可复用输入缓冲区。
MOYUE_API int moyue_entry_write(MoyueEntry* entry, const uint8_t* data, uint32_t size);

// 正常结束时写入 result，中途取消时传空指针。两种情况都会释放上下文，
// 暂存文件的清理由 Dart 统一负责。
MOYUE_API int moyue_entry_close(MoyueEntry* entry, MoyueDigest* result);

// 每次导出创建一个上下文。所有字符串和内存输入由调用方保留至 run 返回。
// name 为 UTF-8 包内路径，source 为磁盘路径。size 用于分批及检测源文件变化。
typedef struct MoyueWriter MoyueWriter;
MOYUE_API MoyueWriter* moyue_writer_open(const MoyuePathChar* path, uint32_t limit);
MOYUE_API int moyue_writer_add_file(MoyueWriter* writer, const char* name,
                                    const MoyuePathChar* source, uint32_t size,
                                    uint32_t method);
MOYUE_API int moyue_writer_add_bytes(MoyueWriter* writer, const char* name,
                                     const uint8_t* data, uint32_t size,
                                     uint32_t method);
// 登记完毕后仅执行一次。0 自动调度，1～4 指定压缩线程上限（含调用线程）。
MOYUE_API int moyue_writer_run(MoyueWriter* writer, uint32_t threads);
MOYUE_API void moyue_writer_close(MoyueWriter* writer);
#endif

#ifdef __cplusplus
}
#endif
