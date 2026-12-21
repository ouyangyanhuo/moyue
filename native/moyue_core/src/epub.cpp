#include "moyue_core.h"
#include "archive_reader.h"

#include <climits>

/* ZIP 本地头的字段均按小端存放，辅助函数仅在本文件使用。 */
namespace
{
    /**
     * @brief 读取 ZIP 头中一个小端 16 位字段。
     * @param p 字段首字节。
     * @return 字段的无符号数值。
     */
    uint16_t read16(const uint8_t* p)
    {
        return p[0] | (p[1] << 8);
    }

    /**
     * @brief 跳过本地文件头、文件名和扩展字段，定位到压缩数据。
     * @param file EPUB 文件。
     * @param offset 中央目录记录的本地头偏移。
     * @param method 中央目录声明的压缩方式。
     * @return 文件头与索引匹配且定位成功时返回 true。
     */
    bool seekEntry(FILE* file, uint32_t offset, uint32_t method)
    {
        uint8_t header[30];

        /* 先读取固定长度的本地头。墨阅支持的 EPUB 大小在 fseek 范围内。 */
        if (offset > INT_MAX || std::fseek(file, offset, SEEK_SET) != 0 ||
            std::fread(header, 1, sizeof(header), file) != sizeof(header))
        {
            return false;
        }

        /* 核对签名、加密标志和压缩方式，避免将错误的偏移当成正文。 */
        if (read16(header) != 0x4b50 || read16(header + 2) != 0x0403 ||
            (read16(header + 6) & 1) || read16(header + 8) != method)
        {
            return false;
        }
        const int nameLength = read16(header + 26);
        const int extraLength = read16(header + 28);
        return std::fseek(file, nameLength + extraLength, SEEK_CUR) == 0;
    }
} // 结束 ZIP 头解析辅助函数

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
int moyue_epub_read(const MoyuePathChar* path, uint32_t offset, uint32_t method,
                    uint32_t compressed, uint32_t size, uint32_t crc, uint8_t* output)
{
    /* EPUB 阅读路径支持 STORE 和 DEFLATE。 */
    if (method != 0 && method != 8)
    {
        return MOYUE_INVALID;
    }

    /* Windows 采用宽字符路径，其他平台直接使用 UTF-8。 */
#ifdef _WIN32
    FILE* file = _wfopen(path, L"rb");
#else
    FILE* file = std::fopen(path, "rb");
#endif
    if (!file)
    {
        return MOYUE_IO_ERROR;
    }

    /* 仅访问目标条目，文件句柄在本次读取完成后关闭。 */
    int status = MOYUE_INVALID;
    if (seekEntry(file, offset, method))
    {
        status = readArchiveEntry(file, method, compressed, size, crc, output);
    }
    std::fclose(file);
    return status;
}
