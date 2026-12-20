#include "moyue_core.h"
#include "sha-256.h"

#include <cstdio>

/**
 * @brief 计算内存中原始字节的 SHA-256。
 * @param data   输入数据，调用期间由 Dart 持有。
 * @param size   数据字节数，允许空文件。
 * @param digest 调用方提供的 32 字节摘要缓冲区。
 * @return 无，结果直接写入 digest。
 */
void moyue_sha256_bytes(const uint8_t* data, size_t size, uint8_t* digest)
{
    calc_sha_256(digest, data, size);
}

/**
 * @brief 顺序读取磁盘文件并计算 SHA-256，内存占用与文件大小无关。
 * @param path   本地文件路径，Windows 使用 UTF-16，其他平台使用 UTF-8。
 * @param digest 调用方提供的 32 字节摘要缓冲区。
 * @return 完整读取返回 MOYUE_OK，打开或读取失败返回 MOYUE_IO_ERROR。
 */
int moyue_sha256_file(const MoyuePathChar* path, uint8_t* digest)
{
    /* 以二进制模式读取，保留原始换行符和编码。 */
#ifdef _WIN32
    FILE* file = _wfopen(path, L"rb");
#else
    FILE* file = std::fopen(path, "rb");
#endif

    /* 文件不存在或没有读取权限时，无法生成摘要。 */
    if (!file)
    {
        return MOYUE_IO_ERROR;
    }

    Sha_256 state;              // 当前文件的增量哈希状态
    uint8_t buffer[64 * 1024];  // 复用 64 KiB 读取缓冲区
    sha_256_init(&state, digest);

    /* 最后一块可能不足 64 KiB，只累加实际读到的字节。 */
    while (size_t count = std::fread(buffer, 1, sizeof(buffer), file))
    {
        sha_256_write(&state, buffer, count);
    }

    /* 读取中断时不能把部分内容的摘要当作 CAS 文件名。 */
    const int error = std::ferror(file);
    std::fclose(file);
    if (error)
    {
        return MOYUE_IO_ERROR;
    }

    sha_256_close(&state);
    return MOYUE_OK;
}
