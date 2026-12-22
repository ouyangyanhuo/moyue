#include "moyue_core.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

/* 仅在 TXT 模块中使用的编码识别与分块函数。 */
namespace
{
    constexpr size_t bufferSize = 64 * 1024;  /* 每次从原文件读取 64 KiB */
    constexpr int targetChars = 2400;         /* 达到目标后在换行处切块 */
    constexpr int maxChars = 4096;            /* 超长单行的切块上限 */

    /* 编号与 Dart 的 TxtEncodingOption.all 一致，末项用于区分 UTF-16 字节序。 */
    enum Encoding
    {
        Auto,       /* 无 BOM 时先验证 UTF-8，再尝试 GBK */
        Utf8,
        Gbk,
        Utf16,      /* 输入表示 UTF-16，识别后表示小端序 */
        ShiftJis,
        Latin1,
        Utf16BE     /* UTF-16 大端序 */
    };

    /** @brief 按本机路径编码打开文件，二进制模式保留 CRLF 的字节位置。 */
    FILE* openText(const MoyuePathChar* path)
    {
#ifdef _WIN32
        return _wfopen(path, L"rb");
#else
        return std::fopen(path, "rb");
#endif
    }

    /**
     * @brief 识别文件头，手动指定的编码优先于自动识别。
     * @param data 原始文件的首段字节。
     * @param size 首段字节数。
     * @param encoding 输入指定编码，输出识别结果。
     * @return 首个正文字节的偏移。
     */
    size_t skipBom(const uint8_t* data, size_t size, uint32_t& encoding)
    {
        /* UTF-8 的 BOM 占三个字节。 */
        if ((encoding == Auto || encoding == Utf8) && size >= 3 &&
            std::memcmp(data, "\xef\xbb\xbf", 3) == 0)
        {
            encoding = Utf8;
            return 3;
        }

        /* UTF-16 的后续块没有 BOM，索引需要保留首块的字节序。 */
        if ((encoding == Auto || encoding == Utf16) && size >= 2)
        {
            /* FF FE 为小端序，FE FF 为大端序。 */
            if (data[0] == 0xff && data[1] == 0xfe)
            {
                encoding = Utf16;
                return 2;
            }
            if (data[0] == 0xfe && data[1] == 0xff)
            {
                encoding = Utf16BE;
                return 2;
            }
        }
        /* 无 BOM 的 UTF-16 与 Dart 解码器一样采用大端序。 */
        if (encoding == Utf16)
        {
            encoding = Utf16BE;
        }
        return 0;
    }

    /** @brief 校验一个 UTF-8 字符，返回字节数。非法或残缺序列返回 0。 */
    size_t utf8Width(const uint8_t* p, size_t remaining)
    {
        /* ASCII 字符无需检查续字节。 */
        if (p[0] < 0x80)
        {
            return 1;
        }
        /* 排除续字节、过长编码、代理区及超出 U+10FFFF 的码点。 */
        if (p[0] < 0xc2 || p[0] > 0xf4 || remaining < 2 ||
            (p[0] == 0xe0 && p[1] < 0xa0) || (p[0] == 0xed && p[1] >= 0xa0) ||
            (p[0] == 0xf0 && p[1] < 0x90) || (p[0] == 0xf4 && p[1] >= 0x90))
        {
            return 0;
        }
        const size_t width = 2 + (p[0] >= 0xe0) + (p[0] >= 0xf0);
        /* 每个后续字节都必须以二进制 10 开头。 */
        for (size_t i = 1; i < width; ++i)
        {
            if (i >= remaining || (p[i] & 0xc0) != 0x80)
            {
                return 0;
            }
        }
        return width;
    }

    /** @brief 读取一个 UTF-16 码元，不要求原始字节按两字节对齐。 */
    uint16_t codeUnit(const uint8_t* p, uint32_t encoding)
    {
        /* 大端序的高字节在前，小端序的低字节在前。 */
        if (encoding == Utf16BE)
        {
            return (p[0] << 8) | p[1];
        }
        return p[0] | (p[1] << 8);
    }

    /**
     * @brief 找出下一个完整字符的边界，CRLF 作为一个换行处理。
     * @param p 当前字符的首字节。
     * @param left 本次缓冲区内剩余的字节数。
     * @param encoding 实际编码，Auto 表示正在验证无 BOM 的 UTF-8。
     * @param newline 当前字符是否为换行。
     * @param units 该字符在 Dart 字符串内占用的码元数。
     * @return 前进的字节数，自动识别遇到无效 UTF-8 时返回 0。
     */
    size_t nextChar(const uint8_t* p, size_t left, uint32_t encoding,
                    bool& newline, uint32_t& units)
    {
        units = 1;
        newline = false;
        /* UTF-16 必须按码元判断换行，不能直接搜索单个字节。 */
        if (encoding == Utf16 || encoding == Utf16BE)
        {
            /* 残留单字节交给 Dart 以替换字符解码。 */
            if (left < 2)
            {
                return 1;
            }
            const auto current = codeUnit(p, encoding);
            newline = current == '\r' || current == '\n';
            /* 有两个完整码元时，检查 CRLF 和代理对。 */
            if (left >= 4)
            {
                const auto next = codeUnit(p + 2, encoding);
                if (current == '\r' && next == '\n')
                {
                    return 4;
                }
                /* 高低代理对必须处于同一块。 */
                if (current >= 0xd800 && current <= 0xdbff &&
                    next >= 0xdc00 && next <= 0xdfff)
                {
                    units = 2;
                    return 4;
                }
            }
            return 2;
        }

        /* 其余编码的换行符均为单字节 ASCII。 */
        newline = p[0] == '\r' || p[0] == '\n';
        if (p[0] == '\r' && left >= 2 && p[1] == '\n')
        {
            return 2;
        }
        /* 四字节 UTF-8 对应 Dart 字符串中的两个码元。 */
        if (encoding == Auto || encoding == Utf8)
        {
            const size_t width = utf8Width(p, left);
            if (width == 4)
            {
                units = 2;
            }
            /* 显式 UTF-8 使用宽松解码，非法字节不改变整本书的编码。 */
            if (!width && encoding == Utf8)
            {
                return 1;
            }
            return width;
        }

        /* GBK 与 Shift-JIS 的双字节字符不能在中间断开。 */
        if (left >= 2 && encoding == Gbk && p[0] >= 0x81 && p[0] <= 0xfe &&
            p[1] >= 0x40 && p[1] <= 0xfe && p[1] != 0x7f)
        {
            return 2;
        }
        /* Shift-JIS 的半角片假名是单字节，跳过这段首字节范围。 */
        if (left >= 2 && encoding == ShiftJis &&
            ((p[0] >= 0x81 && p[0] <= 0x9f) || (p[0] >= 0xe0 && p[0] <= 0xfc)) &&
            p[1] >= 0x40 && p[1] <= 0xfc && p[1] != 0x7f)
        {
            return 2;
        }
        return 1;
    }

    /**
     * @brief 顺序扫描文件或导入缓冲区，索引中只保留位置和长度。
     * @param file 旧书的文件句柄，导入时为空。
     * @param data 导入缓冲区首地址。
     * @param size 导入缓冲区字节数。
     * @param encoding 输入指定编码，输出已识别的编码。
     * @param blocks 按文件顺序追加的分块结果。
     * @return 扫描完成、文件读取失败或自动识别需要改用 GBK。
     */
    int scan(FILE* file, const uint8_t* data, size_t size, uint32_t& encoding,
             std::vector<MoyueTxtBlock>& blocks)
    {
        uint8_t buffer[bufferSize];
        /* 旧书只读一段，导入时直接处理已有的内存。 */
        if (file)
        {
            data = buffer;
            size = std::fread(buffer, 1, bufferSize, file);
        }
        size_t i = skipBom(data, size, encoding);
        uint64_t base = 0;  /* 缓冲区首字节在原文件中的位置 */
        MoyueTxtBlock block{i, 0, 0};

        /* 文件模式仅把末尾不足四字节的内容带到下一轮。 */
        while (true)
        {
            const bool more = file && size == bufferSize;
            /* 留足四个字节，避免在缓冲区边缘截断字符或 CRLF。 */
            while (i < size && (!more || size - i >= 4))
            {
                bool newline;
                uint32_t units;
                const size_t width = nextChar(data + i, size - i, encoding, newline, units);
                /* 无 BOM 的 UTF-8 校验失败，交给外层按 GBK 重新扫描。 */
                if (!width)
                {
                    return MOYUE_INVALID;
                }
                /* 代理对放不下时，让下一个块从完整字符开始。 */
                if (block.char_count + units > maxChars)
                {
                    blocks.push_back(block);
                    block = {base + i, 0, 0};
                }
                i += width;
                block.byte_length += static_cast<uint32_t>(width);
                block.char_count += units;
                /* 优先在行末分块，超长行达到上限时直接切开。 */
                if ((newline && block.char_count >= targetChars) || block.char_count == maxChars)
                {
                    blocks.push_back(block);
                    block = {base + i, 0, 0};
                }
            }
            /* 已处理完内存或文件尾，剩余字符归入最后一块。 */
            if (!more)
            {
                break;
            }
            base += i;
            const size_t tail = size - i;
            std::memmove(buffer, buffer + i, tail);
            size = tail + std::fread(buffer + tail, 1, bufferSize - tail, file);
            i = 0;
        }
        /* 空文档保留一个空块，恰好在边界结束时不追加多余块。 */
        if (block.byte_length || blocks.empty())
        {
            blocks.push_back(block);
        }
        /* 短读可能由 I/O 错误引起，此时不能保存不完整的索引。 */
        if (file && std::ferror(file))
        {
            return MOYUE_IO_ERROR;
        }
        return MOYUE_OK;
    }
} // TXT 编码与分块

/** @brief 构建 TXT 索引，自动识别遵循 BOM、严格 UTF-8、GBK 的顺序。 */
size_t moyue_txt_index(const MoyuePathChar* path, const uint8_t* data, size_t size,
                       uint32_t* encoding, MoyueTxtBlock** blocks)
{
    FILE* file = nullptr;
    /* 导入直接扫描已有字节，旧书补索引才打开原文件。 */
    if (path)
    {
        file = openText(path);
        if (!file)
        {
            return 0;
        }
    }

    std::vector<MoyueTxtBlock> index;
    int status = scan(file, data, size, *encoding, index);
    /* 只有无 BOM 的自动检测失败才需要重扫。 */
    if (status == MOYUE_INVALID)
    {
        /* 文件需要回到开头，内存扫描直接复用起始地址。 */
        if (file)
        {
            std::rewind(file);
        }
        *encoding = Gbk;
        index.clear();
        status = scan(file, data, size, *encoding, index);
    }
    /* 索引不持有文件句柄，扫描结束立即关闭。 */
    if (file)
    {
        std::fclose(file);
    }
    /* 扫描失败时不返回部分结果。 */
    if (status != MOYUE_OK)
    {
        return 0;
    }
    /* 自动检测通过整份文件的 UTF-8 校验。 */
    if (*encoding == Auto)
    {
        *encoding = Utf8;
    }

    /* FFI 返回连续数组，Dart 拷贝后立即释放。 */
    const size_t bytes = index.size() * sizeof(MoyueTxtBlock);
    *blocks = static_cast<MoyueTxtBlock*>(std::malloc(bytes));
    /* 分配失败时沿用索引接口的零返回值。 */
    if (!*blocks)
    {
        return 0;
    }
    std::memcpy(*blocks, index.data(), bytes);
    return index.size();
}

/** @brief 读取指定范围，完整返回或报告文件错误。 */
int moyue_txt_read(const MoyuePathChar* path, uint64_t offset, size_t size, uint8_t* output)
{
    FILE* file = openText(path);
    /* 文件已被移走时让阅读器提示重试。 */
    if (!file)
    {
        return MOYUE_IO_ERROR;
    }

    /* 使用 64 位偏移，避免在 Windows 和 32 位 Android 上截断位置。 */
#ifdef _WIN32
    const auto seek = _fseeki64(file, offset, SEEK_SET);
#else
    const auto seek = fseeko(file, static_cast<off_t>(offset), SEEK_SET);
#endif
    const bool ok = seek == 0 && std::fread(output, 1, size, file) == size;
    std::fclose(file);
    /* 必须读满请求范围，否则块内的字节边界已不可信。 */
    if (!ok)
    {
        return MOYUE_IO_ERROR;
    }
    return MOYUE_OK;
}

/** @brief 释放一次索引调用返回的块数组。 */
void moyue_txt_free(MoyueTxtBlock* blocks)
{
    std::free(blocks);
}
