#include "moyue_core.h"
#include "archive_reader.h"
#include "sha-256.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <new>
#include <zlib.h>

/* 单个 ZIP 条目的写入状态。多次调用 write 共用解压器和增量校验状态。 */
struct MoyueEntry
{
    FILE* file = nullptr;       // 导入时写入的暂存文件
    uint8_t* output = nullptr;  // 阅读时直接填充的原文缓冲区
    uint64_t expected;         // 声明的原文字节数
    MoyueDigest digest{};      // 已经写入的长度及校验结果
    Sha_256 sha;               // 跨数据块累积的 SHA-256 状态
    z_stream stream{};         // 裸 DEFLATE 解压器，STORE 不初始化
    bool finished = false;     // 仅在 DEFLATE 流到达 Z_STREAM_END 时置位。
    uint8_t buffer[64 * 1024]; // 每轮最多输出 64 KiB 原文

    /**
     * @brief 将原文写到内存或文件，两者均校验 CRC32，只有导入需要 SHA-256。
     * @param data STORE 原文或 DEFLATE 解压后的数据。
     * @param size 本次写入的字节数。
     * @return 成功返回 MOYUE_OK，超长或写入失败时返回相应错误码。
     */
    int emit(const uint8_t* data, uint32_t size)
    {
        /* 先核对声明长度，避免超出部分落盘。 */
        if (digest.size + size > expected)
        {
            return MOYUE_TOO_LARGE;
        }

        /* 阅读器直接取得原文，导入器则写入暂存文件并更新摘要。 */
        if (output)
        {
            std::memcpy(output + digest.size, data, size);
        }
        else
        {
            /* 文件写入失败时停止导入，不记录未落盘的摘要。 */
            if (std::fwrite(data, 1, size, file) != size)
            {
                return MOYUE_IO_ERROR;
            }
            sha_256_write(&sha, data, size);
        }

        digest.size += size;
        digest.crc32 = crc32(digest.crc32, data, size);
        return MOYUE_OK;
    }
};

/**
 * @brief 打开单个 ZIP 条目的暂存文件并初始化校验状态。
 * @param path          Dart 在暂存目录内生成的本地路径。
 * @param method        ZIP 方法编号，0 为 STORE，8 为 DEFLATE。
 * @param expected_size 中央目录声明的原文长度，单位为字节。
 * @return 成功返回条目指针，失败返回空指针。成功后必须调用一次 moyue_entry_close。
 */
MoyueEntry* moyue_entry_open(const MoyuePathChar* path, uint32_t method, uint64_t expected_size)
{
    // 用 malloc 分配内存，再原地构造，避免引入 C++ 运行库的分配器。
    // 当前成员均可平凡析构，文件和 zlib 状态在 close 中显式释放。
    void* memory = std::malloc(sizeof(MoyueEntry));

    /* 上下文分配失败时尚未打开文件。 */
    if (!memory)
    {
        return nullptr;
    }
    auto* entry = new (memory) MoyueEntry;

    entry->expected = expected_size;

    /* Windows 使用宽字符路径，其他平台使用 UTF-8 路径。 */
#ifdef _WIN32
    entry->file = _wfopen(path, L"wb");
#else
    entry->file = std::fopen(path, "wb");
#endif
    /* 打开暂存文件失败时释放刚分配的上下文。 */
    if (!entry->file)
    {
        std::free(entry);
        return nullptr;
    }

    // ZIP 内的 DEFLATE 数据没有 zlib 封装头和校验尾，负窗口位数选用裸流模式。
    if (method == 8 && inflateInit2(&entry->stream, -MAX_WBITS) != Z_OK)
    {
        std::fclose(entry->file);
        std::free(entry);
        return nullptr;
    }

    // 初始化时绑定结果缓冲区，sha_256_close 会直接把摘要写到这里。
    sha_256_init(&entry->sha, entry->digest.sha256);
    return entry;
}

/**
 * @brief 处理一块 ZIP 条目数据，必要时解压后写入暂存文件。
 * @param entry 当前条目的上下文。
 * @param data  不含 ZIP 文件头的输入块，返回后调用方可复用。
 * @param size  本次输入的字节数。
 * @return 成功返回 MOYUE_OK，失败返回解压、长度或写入错误码。
 */
int moyue_entry_write(MoyueEntry* entry, const uint8_t* data, uint32_t size)
{
    auto& stream = entry->stream;

    // STORE 没有初始化解压器，输入就是原文。
    if (!stream.state)
    {
        return entry->emit(data, size);
    }

    /* 同一条目的结束标记之后不再接受输入。 */
    if (entry->finished)
    {
        return MOYUE_INVALID;
    }

    stream.next_in = const_cast<Bytef*>(data);
    stream.avail_in = size;

    /* 一块压缩数据可能产生多块原文，循环直到输入用尽且输出缓冲区未填满。 */
    do
    {
        stream.next_out = entry->buffer;
        stream.avail_out = sizeof(entry->buffer);
        const int status = inflate(&stream, Z_NO_FLUSH);

        // 输出刚好填满时，即使输入已用完也要再调一次，排出待输出的数据。
        // 此时 Z_BUF_ERROR 表示本轮无法继续，等下一块输入即可。
        if (status == Z_BUF_ERROR && !stream.avail_in)
        {
            break;
        }

        /* 排除等待新输入的情况后，仅正常推进和流结束有效。 */
        if (status != Z_OK && status != Z_STREAM_END)
        {
            return MOYUE_INVALID;
        }

        const auto produced = sizeof(entry->buffer) - stream.avail_out;
        const int error = entry->emit(entry->buffer, produced);

        /* 原文超长或写盘失败时立即把错误交给调用方。 */
        if (error)
        {
            return error;
        }

        /* 遇到结束标记后记录完成状态，供关闭时检查。 */
        if (status == Z_STREAM_END)
        {
            entry->finished = true;

            /* Dart 已按条目切分输入，流结束后不应再有多余的压缩数据。 */
            if (stream.avail_in)
            {
                return MOYUE_INVALID;
            }
            return MOYUE_OK;
        }
    } while (stream.avail_in || !stream.avail_out);
    return MOYUE_OK;
}

/**
 * @brief 对已定位的条目分块解压，复用导入时的长度检查和 CRC32 计算。
 * @param file 已定位到数据起点的文件，由调用方关闭。
 * @param data 导入时直接使用内存中的压缩数据，文件读取时传空指针。
 * @param method ZIP 压缩方式。
 * @param compressed 剩余压缩字节数。
 * @param size 预期原文长度。
 * @param crc 预期 CRC32。
 * @param output 原文缓冲区。
 * @return 成功返回 MOYUE_OK，读取或校验失败时返回对应错误码。
 */
int readArchiveEntry(FILE* file, const uint8_t* data, uint32_t method,
                     uint32_t compressed, uint32_t size, uint32_t crc, uint8_t* output)
{
    MoyueEntry entry;
    entry.output = output;
    entry.expected = size;

    /* ZIP 使用无封装头的 DEFLATE 流。 */
    if (method == 8 && inflateInit2(&entry.stream, -MAX_WBITS) != Z_OK)
    {
        return MOYUE_NO_MEMORY;
    }

    int status = MOYUE_OK;
    /* 导入时已持有完整压缩数据，无需再分块读取。 */
    if (data)
    {
        status = moyue_entry_write(&entry, data, compressed);
    }
    else
    {
        uint8_t block[32 * 1024];

        /* 最后一块只读取本条目的剩余数据，不能越过条目边界。 */
        while (compressed && status == MOYUE_OK)
        {
            const auto count = std::min<size_t>(compressed, sizeof(block));
            if (std::fread(block, 1, count, file) != count)
            {
                status = MOYUE_IO_ERROR;
                break;
            }
            status = moyue_entry_write(&entry, block, count);
            compressed -= count;
        }
    }

    /* 截断的流即使恰好输出指定长度，也不能作为完整章节返回。 */
    if (method == 8)
    {
        inflateEnd(&entry.stream);
        if (!entry.finished && status == MOYUE_OK)
        {
            return MOYUE_INVALID;
        }
    }
    if (status != MOYUE_OK)
    {
        return status;
    }

    /* 只有长度和校验值同时匹配，输出缓冲区才可交给 Dart。 */
    if (entry.digest.size != size || entry.digest.crc32 != crc)
    {
        return MOYUE_INVALID;
    }
    return MOYUE_OK;
}

/**
 * @brief 结束条目写入并释放上下文，暂存文件由 Dart 统一清理。
 * @param entry  打开成功的条目，返回后指针失效。
 * @param result 接收原文长度和摘要，取消导入时传空指针。
 * @return 成功返回 MOYUE_OK，关闭失败或条目不完整时返回相应错误码。
 */
int moyue_entry_close(MoyueEntry* entry, MoyueDigest* result)
{
    // STORE 只需核对长度。DEFLATE 还必须读到流结束标记，以识别截断的条目。
    const bool complete = !entry->stream.state || entry->finished;

    /* 只有 DEFLATE 条目分配了解压器。 */
    if (entry->stream.state)
    {
        inflateEnd(&entry->stream);
    }

    int status = MOYUE_OK;
    /* fclose 会刷出剩余数据。关闭成功后才返回摘要，交给 Dart 核对 ZIP 头。 */
    if (std::fclose(entry->file) != 0)
    {
        status = MOYUE_IO_ERROR;
    }
    else if (result)
    {
        /* 取消时不请求结果。正常结束时，原文长度和流状态必须同时匹配。 */
        if (complete && entry->digest.size == entry->expected)
        {
            sha_256_close(&entry->sha);
            *result = entry->digest;
        }
        else
        {
            status = MOYUE_INVALID;
        }
    }
    std::free(entry);
    return status;
}
