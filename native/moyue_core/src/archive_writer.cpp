#include "moyue_core.h"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <exception>
#include <memory>
#include <new>
#include <thread>
#include <vector>
#include <zlib.h>

/* 匿名命名空间封装 ZIP 编码、分批和线程调度，外部只通过头文件中的 C 接口调用。 */
namespace
{
    constexpr uint32_t MiB = 1u << 20;          // 每 MiB 的字节数
    constexpr uint32_t batchLimit = 16 * MiB;   // 每批压缩结果最多占用 16 MiB
    constexpr uint16_t store = 0, deflated = 8; // ZIP 方法编号，直存和裸 DEFLATE
    using File = std::unique_ptr<FILE, decltype(&std::fclose)>; // 作用域结束时自动关闭文件

    /**
     * @brief 按二进制模式打开一个本地文件。
     * @param path   系统编码的文件路径。
     * @param access 读取传入 'r'，写入传入 'w'。
     * @return 自动关闭的文件句柄，打开失败时为空。
     */
    File openFile(const MoyuePathChar* path, MoyuePathChar access)
    {
        const MoyuePathChar mode[] = {access, 'b', 0};

        /* Windows 使用宽字符文件接口，其他平台使用 UTF-8 路径。 */
#ifdef _WIN32
        return File(_wfopen(path, mode), std::fclose);
#else
        return File(std::fopen(path, mode), std::fclose);
#endif
    }

    /* 单个导出条目。名称、源路径和内存输入由 Dart 保留至全部线程结束。 */
    struct Entry
    {
        const char* name;                    // 包内路径，UTF-8 编码
        const MoyuePathChar* path;           // 磁盘输入的本地路径
        const uint8_t* data;                 // 内存输入的原文字节
        uint32_t size;                       // 原文字节数
        uint16_t method;                     // ZIP 方法编号
        uint16_t nameLength;                 // 包内路径的 UTF-8 字节数
        uint32_t offset = 0;                 // 本地文件头相对 ZIP 起点的偏移
        uint32_t crc = 0;                    // 累计原文 CRC32
        uint32_t packed = 0;                 // 已产生的压缩字节数
        uint32_t capacity = 0;               // 并行压缩结果区的容量
        std::unique_ptr<uint8_t[]> result{}; // 并行压缩结果，顺序写入时为空
    };

    /* 按 ZIP 小端顺序逐字段构造文件头，避免结构体对齐引入填充字节。 */
    struct Header
    {
        uint8_t bytes[46]; // 最长的固定头是 46 字节的中央目录记录
        unsigned size = 0; // 已填写字节数

        /**
         * @brief 依次追加低字节和高字节。
         * @param n 要写入的 16 位无符号整数。
         */
        void u16(uint16_t n)
        {
            bytes[size++] = static_cast<uint8_t>(n);
            bytes[size++] = static_cast<uint8_t>(n >> 8);
        }

        /**
         * @brief 按低 16 位、高 16 位的顺序写入一个双字。
         * @param n 要写入的 32 位无符号整数。
         */
        void u32(uint32_t n)
        {
            u16(static_cast<uint16_t>(n));
            u16(static_cast<uint16_t>(n >> 16));
        }
    };

    /* ZIP 输出位置由调用线程独占，工作线程只写各自的压缩结果。 */
    struct Output
    {
        FILE* file;            // 当前 ZIP 输出文件
        uint32_t limit;        // 整个文件的字节数上限
        uint32_t position = 0; // 下次追加写入的偏移

        /**
         * @brief 向 ZIP 末尾追加一段数据并推进写入位置。
         * @param data 待写入的字节。
         * @param size 本次追加的字节数。
         * @return 成功返回 MOYUE_OK，超过上限或写入失败时返回对应错误码。
         */
        int write(const void* data, uint32_t size)
        {
            /* 输出上限同时计入文件头、名称、数据和中央目录。 */
            if (size > limit - position)
            {
                return MOYUE_TOO_LARGE;
            }

            /* 写入不完整时中止导出，避免后续目录使用错误的偏移量。 */
            if (std::fwrite(data, 1, size, file) != size)
            {
                return MOYUE_IO_ERROR;
            }
            position += size;
            return MOYUE_OK;
        }

        /**
         * @brief 写入一个条目的固定头和紧随其后的 UTF-8 文件名。
         * @param e       条目元信息。
         * @param central 为真时写中央目录记录，否则写本地文件头。
         * @return 返回写入状态码。
         */
        int header(const Entry& e, bool central)
        {
            Header h;

            /* 中央目录比本地文件头多一个创建程序版本字段。 */
            if (central)
            {
                h.u32(0x02014b50); // 中央目录
                h.u16(20);         // 创建程序版本
            }
            else
            {
                h.u32(0x04034b50); // 本地文件头
            }
            h.u16(20);      // 解压所需版本 2.0
            h.u16(1 << 11); // UTF-8 文件名
            h.u16(e.method);
            h.u16(0);    // DOS 时间 00:00:00
            h.u16(0x21); // DOS 日期 1980-01-01，文档时间由 meta.json 保存
            h.u32(e.crc);
            h.u32(e.packed);
            h.u32(e.size);
            h.u16(e.nameLength);
            h.u16(0); // 无扩展字段
            /* 只有中央目录记录需要指向本地文件头。 */
            if (central)
            {
                h.u16(0); // 注释长度
                h.u16(0); // 起始磁盘
                h.u16(0); // 内部属性
                h.u32(0); // 外部属性
                h.u32(e.offset);
            }

            /* 固定头写入成功后才能追加变长文件名。 */
            if (int error = write(h.bytes, h.size))
            {
                return error;
            }
            return write(e.name, e.nameLength);
        }

        /**
         * @brief 流式写完原文后，回填本地文件头的 CRC32 和两个长度字段。
         * @param e 已知最终压缩长度和校验值的条目。
         * @return 成功返回 MOYUE_OK，定位或写入失败返回 MOYUE_IO_ERROR。
         */
        int patch(const Entry& e)
        {
            Header h;
            h.u32(e.crc);
            h.u32(e.packed);
            h.u32(e.size);

            /* CRC32 从本地头第 14 字节偏移处开始。回填后恢复到原写入位置。 */
            if (std::fseek(file, e.offset + 14, SEEK_SET) ||
                std::fwrite(h.bytes, 1, h.size, file) != h.size ||
                std::fseek(file, position, SEEK_SET))
            {
                return MOYUE_IO_ERROR;
            }
            return MOYUE_OK;
        }

        /**
         * @brief 追加中央目录及目录结束记录。
         * @param entries 按登记顺序排列的全部条目。
         * @return 返回目录写入状态码。
         */
        int finish(const std::vector<Entry>& entries)
        {
            const uint32_t start = position;

            /* 中央目录顺序与本地文件头顺序保持一致。 */
            for (const auto& e : entries)
            {
                /* 任一记录写入失败都不能生成完整的结束记录。 */
                if (int error = header(e, true))
                {
                    return error;
                }
            }

            /* 目录结束记录保存条目数、目录总长度和目录起始偏移。 */
            Header h;
            h.u32(0x06054b50);       // 中央目录结束标记
            h.u32(0);                // 不分卷
            h.u16(entries.size());   // 本卷条目数
            h.u16(entries.size());   // 总条目数
            h.u32(position - start); // 中央目录长度
            h.u32(start);            // 中央目录起始偏移
            h.u16(0);                // 无 ZIP 注释
            return write(h.bytes, h.size);
        }
    };

    /* 每个 DEFLATE 条目独占压缩状态，避免多个工作线程共享同一条流。 */
    struct Deflater
    {
        z_stream stream{}; // 当前条目的压缩状态
#ifdef _WIN32
        // Windows 压缩时同步解码并核对原文，避免写出损坏的压缩流。
        z_stream check{};           // 校验解码器
        uint8_t decoded[32 * 1024]; // 校验时复用的原文缓冲区
        uint32_t crc = 0;           // 还原后原文的累计 CRC32

        /**
         * @brief 在 Windows 上同步解码刚产生的压缩块，核对原文长度和 CRC32。
         * @param data 本次输出的压缩字节。
         * @param size 本次输出长度。
         * @param last 压缩器是否已经写完结束标记。
         * @param e    提供原文长度和累计 CRC32 的条目。
         * @return 解码和校验成功返回 MOYUE_OK，失败返回相应错误码。
         */
        int verify(Bytef* data, unsigned size, bool last, const Entry& e)
        {
            /* 收到第一块压缩数据时才初始化裸流解码器。 */
            if (!check.state && inflateInit2(&check, -MAX_WBITS) != Z_OK)
            {
                return MOYUE_IO_ERROR;
            }
            check.next_in = data;
            check.avail_in = size;

            /* 最后一块即使耗尽输入，也要把解码器中的剩余原文取完。 */
            while (check.avail_in || last)
            {
                check.next_out = decoded;
                check.avail_out = sizeof(decoded);
                const int rc = inflate(&check, Z_NO_FLUSH);

                /* 无法继续解码且未到达结束标记，压缩结果无效。 */
                if (rc != Z_OK && rc != Z_STREAM_END)
                {
                    return MOYUE_INVALID;
                }
                crc = crc32(crc, decoded, sizeof(decoded) - check.avail_out);

                /* 只有流结束时才能比较整个条目的长度和校验值。 */
                if (rc == Z_STREAM_END)
                {
                    /* 尾随字节、还原长度错误或 CRC32 不符都会导致导出失败。 */
                    if (check.avail_in || check.total_out != e.size || crc != e.crc)
                    {
                        return MOYUE_INVALID;
                    }
                    break;
                }
            }
            return MOYUE_OK;
        }
#endif

        /**
         * @brief 为 ZIP 初始化速度优先的裸 DEFLATE 压缩流。
         * @return zlib 初始化成功返回 true。
         */
        bool init()
        {
            return deflateInit2(&stream, Z_BEST_SPEED, Z_DEFLATED, -MAX_WBITS, 8,
                                Z_DEFAULT_STRATEGY) == Z_OK;
        }

        /**
         * @brief 压缩一块原文，并把输出写入文件或条目自己的结果区。
         * @param e    接收累计压缩长度的条目。
         * @param out  流式输出目标，并行压缩时为空。
         * @param data 当前原文块。
         * @param size 原文块字节数。
         * @param last 是否已读完原文，空文件也要结束压缩流。
         * @return 成功返回 MOYUE_OK，失败返回压缩、校验或写入错误码。
         */
        int compress(Entry& e, Output* out, const uint8_t* data, uint32_t size, bool last)
        {
            uint8_t buffer[64 * 1024];
            auto& z = stream;
            z.next_in = const_cast<Bytef*>(data);
            z.avail_in = size;

            int flush = Z_NO_FLUSH;
            /* 最后一块要写出流结束标记，空文件也执行一次。 */
            if (last)
            {
                flush = Z_FINISH;
            }

            /* 输出空间可能多次填满，最后一块持续压缩至 Z_STREAM_END。 */
            do
            {
                /* 流式写入复用栈缓冲区，并行任务则直接填充条目结果区。 */
                if (out)
                {
                    z.next_out = buffer;
                    z.avail_out = sizeof(buffer);
                }
                else
                {
                    z.next_out = e.result.get() + e.packed;
                    z.avail_out = std::min<uint32_t>(sizeof(buffer), e.capacity - e.packed);
                }
                const auto available = z.avail_out;
                const int rc = deflate(&z, flush);

                /* 只有正常推进和流结束两种状态可继续处理输出。 */
                if (rc != Z_OK && rc != Z_STREAM_END)
                {
                    return MOYUE_IO_ERROR;
                }
                const auto written = available - z.avail_out;
#ifdef _WIN32
                /* 仅在 Windows 上校验本轮新增的压缩字节。 */
                if (int error = verify(z.next_out - written, written, rc == Z_STREAM_END, e))
                {
                    return error;
                }
#endif
                /* 并行任务已写入结果区，只有流式任务需要立即落盘。 */
                if (out && written)
                {
                    /* 写盘失败时不再累加本轮长度。 */
                    if (int error = out->write(buffer, written))
                    {
                        return error;
                    }
                }
                e.packed += written;

                /* 结束标记已写出，不能继续向 zlib 提交输入。 */
                if (rc == Z_STREAM_END)
                {
                    break;
                }
            } while (last || z.avail_in);
            return MOYUE_OK;
        }

        /**
         * @brief 释放当前条目已初始化的压缩器和校验解码器。
         */
        ~Deflater()
        {
#ifdef _WIN32
            /* 尚未接收压缩字节时，校验解码器尚未创建。 */
            if (check.state)
            {
                inflateEnd(&check);
            }
#endif
            /* STORE 条目不分配压缩流。 */
            if (stream.state)
            {
                deflateEnd(&stream);
            }
        }
    };

    /**
     * @brief 分块读取单个条目的原文，同时累加 CRC32 并写出或压缩数据。
     * @param e   待编码的条目。
     * @param out 顺序写入时指向 ZIP 文件，并行压缩时为空。
     * @return 成功返回 MOYUE_OK，失败返回相应错误码。
     */
    int encode(Entry& e, Output* out)
    {
        File file(nullptr, std::fclose);

        /* 磁盘条目需要打开源文件，内存条目直接使用调用方的缓冲区。 */
        if (e.path)
        {
            file = openFile(e.path, 'r');

            /* 源文件无法打开时中止当前条目。 */
            if (!file)
            {
                return MOYUE_IO_ERROR;
            }
        }
        Deflater encoder;

        /* 仅 DEFLATE 条目需要压缩器。 */
        if (e.method == deflated && !encoder.init())
        {
            return MOYUE_IO_ERROR;
        }

        /* 并行任务按预先计算的压缩上限分配独立结果区。 */
        if (!out)
        {
            e.result.reset(new (std::nothrow) uint8_t[e.capacity]);

            /* 分配失败时通知调用线程终止本批次。 */
            if (!e.result)
            {
                return MOYUE_IO_ERROR;
            }
        }

        uint8_t input[64 * 1024];
        uint32_t read = 0;

        /* 按登记的原文长度分块读取。空文件也进入一次，以便结束空压缩流。 */
        do
        {
            const uint32_t n = std::min<uint32_t>(sizeof(input), e.size - read);
            const uint8_t* data = input;

            /* 磁盘输入读入缓冲区，非空内存输入按偏移直接取址。 */
            if (file)
            {
                /* 不足登记长度时可能发生了截断或读盘错误。 */
                if (std::fread(input, 1, n, file.get()) != n)
                {
                    return MOYUE_IO_ERROR;
                }
            }
            else if (n)
            {
                data = e.data + read;
            }
            read += n;
            e.crc = crc32(e.crc, data, n);

            /* STORE 直接写原文，DEFLATE 由压缩器决定何时输出。 */
            if (e.method == store)
            {
                /* 直接写入成功后，压缩长度与已写入的原文长度一致。 */
                if (int error = out->write(data, n))
                {
                    return error;
                }
                e.packed += n;
            }
            else
            {
                /* 最后一块同时结束压缩流，任何错误都交由上层终止导出。 */
                if (int error = encoder.compress(e, out, data, n, read == e.size))
                {
                    return error;
                }
            }
        } while (read < e.size);

        // 源文件长度可能在登记后改变，不允许静默截断。
        if (file && (std::fgetc(file.get()) != EOF || std::ferror(file.get())))
        {
            return MOYUE_IO_ERROR;
        }
        return MOYUE_OK;
    }

    /**
     * @brief 根据可并行条目的数量和总字节数选择线程上限。
     * @param entries   全部待导出条目。
     * @param requested 调用方指定的线程数，0 表示自动选择。
     * @return 含调用线程在内的线程数，范围为 1 至 4。
     */
    unsigned concurrency(const std::vector<Entry>& entries, unsigned requested)
    {
        unsigned count = 0;
        uint64_t total = 0;

        /* 只统计能够进入并行批次的 DEFLATE 条目。 */
        for (const auto& e : entries)
        {
            /* 直存文件和达到单批容量上限的文件走顺序写入。 */
            if (e.method != deflated || e.size >= batchLimit)
            {
                continue;
            }
            total += e.size;
            ++count;
        }

        /* 未指定线程数时，同时考虑总数据量和大量小文件的初始化开销。 */
        if (!requested)
        {
            /* 从最高档开始匹配。小文件达到 1024 个时也可使用三线程。 */
            if (total > 16 * MiB)
            {
                requested = 4;
            }
            else if (total > 8 * MiB || count >= 1024)
            {
                requested = 3;
            }
            else if (total > 2 * MiB)
            {
                requested = 2;
            }
            else
            {
                requested = 1;
            }
        }

        /* 同时受硬件、任务数量和四线程上限约束，至少保留调用线程。 */
        return std::max(1u, std::min({requested, 4u, count, std::thread::hardware_concurrency()}));
    }

    /**
     * @brief 并行压缩一批连续条目，所有线程结束后由调用线程按序写出。
     * @param batch   本批首个条目的地址。
     * @param count   批次条目数。
     * @param threads 包含调用线程在内的线程上限。
     * @return 全部完成返回 MOYUE_OK，失败返回工作线程报告的错误码。
     */
    int parallel(Entry* batch, size_t count, unsigned threads)
    {
        std::atomic<size_t> next{0};      // 下一个待领取的条目索引
        std::atomic<int> error{MOYUE_OK}; // 线程间共享的错误码

        /**
         * @brief 领取尚未处理的条目，每个结果区只由领取该条目的线程写入。
         */
        auto worker = [&]
        {
            /* 任一线程报告错误后，其他线程停止领取新任务。 */
            while (!error.load())
            {
                const auto i = next.fetch_add(1, std::memory_order_relaxed);

                /* 索引达到条目数时，本批任务已全部分配。 */
                if (i >= count)
                {
                    return;
                }

                /* 编码失败时发布错误码，让其他线程结束循环。 */
                if (int status = encode(batch[i], nullptr))
                {
                    error = status;
                }
            }
        };
        std::thread workers[3];

        /* 启动线程可能失败。保留已启动的线程，统一在后面等待其退出。 */
        try
        {
            /* 调用线程也执行 worker，因此最多再启动三个工作线程。 */
            for (unsigned i = 1; i < threads && i < count; ++i)
            {
                workers[i - 1] = std::thread(worker);
            }
        }
        catch (const std::exception&)
        {
            error = MOYUE_IO_ERROR;
        }
        worker();

        /* 等待实际启动的线程，确保读取结果或释放批次前不再有并发写入。 */
        for (auto& t : workers)
        {
            /* 线程数不足四个或启动失败时，部分槽位为空。 */
            if (t.joinable())
            {
                t.join();
            }
        }
        return error.load();
    }
} // 匿名命名空间结束

/* 一次 ZIP 导出的完整状态，包含输出目标和按写入顺序登记的条目。 */
struct MoyueWriter
{
    const MoyuePathChar* target; // 输出文件的本地路径
    uint32_t limit;              // ZIP 最大字节数
    std::vector<Entry> entries;  // 按登记顺序保存的条目

    /**
     * @brief 登记一个磁盘或内存条目，此时不读取原文。
     * @param name   UTF-8 包内路径。
     * @param path   磁盘路径，内存条目为空。
     * @param data   内存原文，磁盘条目为空。
     * @param size   登记时的原文字节数。
     * @param method ZIP 存储或压缩方法。
     * @return 成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
     */
    int add(const char* name, const MoyuePathChar* path, const uint8_t* data, uint32_t size,
            uint32_t method)
    {
        const auto length = std::strlen(name);

        /* 普通 ZIP 的名称长度和条目数各占 16 位，条目数还需避开 ZIP64 标记。 */
        if (length > UINT16_MAX || entries.size() >= UINT16_MAX - 1)
        {
            return MOYUE_TOO_LARGE;
        }

        /* 只处理 STORE 和 DEFLATE 两种方法。 */
        if (method != store && method != deflated)
        {
            return MOYUE_INVALID;
        }

        /* 把容器扩容失败转成状态码，避免 C++ 异常跨越 FFI 边界。 */
        try
        {
            entries.push_back({name, path, data, size, static_cast<uint16_t>(method),
                               static_cast<uint16_t>(length)});
            return MOYUE_OK;
        }
        catch (const std::bad_alloc&)
        {
            return MOYUE_IO_ERROR;
        }
    }

    /**
     * @brief 按内存预算组织压缩批次，顺序写出所有条目和中央目录。
     * @param requested 指定的线程上限，0 表示自动选择。
     * @return 文件完整关闭后返回 MOYUE_OK，失败返回相应错误码。
     */
    int run(unsigned requested)
    {
        auto file = openFile(target, 'w');

        /* 无法创建输出文件时，还没有启动工作线程。 */
        if (!file)
        {
            return MOYUE_IO_ERROR;
        }
        Output out{file.get(), limit};
        const unsigned threads = concurrency(entries, requested);
        Deflater bound;

        /* 并行时用相同的压缩参数计算每个结果区的最大长度。 */
        if (threads > 1 && !bound.init())
        {
            return MOYUE_IO_ERROR;
        }
        size_t i = 0;

        /* 每轮处理一个连续批次，或单独写一个不能分批的条目。 */
        while (i < entries.size())
        {
            size_t end = i;
            uint32_t remaining = batchLimit;

            /* 只合并连续的 DEFLATE 条目，遇到 STORE 就结束本批。 */
            while (threads > 1 && end < entries.size() && entries[end].method == deflated)
            {
                auto& e = entries[end];

                /* 原文已超过剩余预算时，直接留给下一轮处理。 */
                if (e.size > remaining)
                {
                    break;
                }
                const auto capacity = deflateBound(&bound.stream, e.size);

                /* 即使原文能放下，压缩上限也可能因流头和分块开销而超出预算。 */
                if (capacity > remaining)
                {
                    break;
                }
                e.capacity = capacity;
                remaining -= capacity;
                ++end;
            }
            const bool tiny = end - i < 64 && batchLimit - remaining < 128 * 1024;

            /* 至少两个条目才可并行。自动调度时跳过过小的批次。 */
            if (end - i >= 2 && (requested || !tiny))
            {
                /* 整个批次成功后才按登记顺序写入 ZIP。 */
                if (int error = parallel(entries.data() + i, end - i, threads))
                {
                    return error;
                }
            }

            /* 未组成批次时 end 等于 i，仍需写出当前的单个条目。 */
            do
            {
                auto& e = entries[i++];
                e.offset = out.position;

                /* 记录本地头的位置，供中央目录引用和流式写入回填。 */
                if (int error = out.header(e, false))
                {
                    return error;
                }

                /* 并行结果已知最终长度，顺序输出后即可释放缓冲区。 */
                if (e.result)
                {
                    /* 写入压缩结果失败时停止生成后续条目。 */
                    if (int error = out.write(e.result.get(), e.packed))
                    {
                        return error;
                    }
                    e.result.reset();
                }
                else
                {
                    /* 顺序编码先写数据，成功后才有完整的 CRC32 和长度。 */
                    if (int error = encode(e, &out))
                    {
                        return error;
                    }

                    /* 回填失败时本地头无效，不能继续生成中央目录。 */
                    if (int error = out.patch(e))
                    {
                        return error;
                    }
                }
            } while (i < end);
        }

        /* 全部条目写完后才能计算中央目录的偏移和长度。 */
        if (int error = out.finish(entries))
        {
            return error;
        }

        /* 显式关闭并检查缓冲区刷盘结果，release 避免重复关闭。 */
        if (std::fclose(file.release()))
        {
            return MOYUE_IO_ERROR;
        }
        return MOYUE_OK;
    }
};

/**
 * @brief 创建一个 ZIP 导出任务，文件在执行任务时打开。
 * @param path  输出路径，调用方保留至任务执行结束。
 * @param limit 整个 ZIP 文件允许写入的最大字节数。
 * @return 成功返回任务指针，分配失败返回空指针。
 */
MoyueWriter* moyue_writer_open(const MoyuePathChar* path, uint32_t limit)
{
    return new (std::nothrow) MoyueWriter{path, limit, {}};
}

/**
 * @brief 登记磁盘文件，执行任务时再读取文件内容。
 * @param writer 当前导出任务。
 * @param name   UTF-8 包内路径，保留至任务执行结束。
 * @param source 本地源文件路径，保留至任务执行结束。
 * @param size   源文件登记时的字节数。
 * @param method ZIP 方法编号，0 为 STORE，8 为 DEFLATE。
 * @return 登记成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
 */
int moyue_writer_add_file(MoyueWriter* writer, const char* name, const MoyuePathChar* source,
                          uint32_t size, uint32_t method)
{
    return writer->add(name, source, nullptr, size, method);
}

/**
 * @brief 登记内存条目，调用方保留名称和数据至任务执行结束。
 * @param writer 当前导出任务。
 * @param name   UTF-8 包内路径。
 * @param data   原文缓冲区。
 * @param size   原文字节数。
 * @param method ZIP 方法编号，0 为 STORE，8 为 DEFLATE。
 * @return 登记成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
 */
int moyue_writer_add_bytes(MoyueWriter* writer, const char* name, const uint8_t* data,
                           uint32_t size, uint32_t method)
{
    return writer->add(name, nullptr, data, size, method);
}

/**
 * @brief 按登记顺序生成 ZIP 文件，每个任务只执行一次。
 * @param writer  已登记完全部条目的导出任务。
 * @param threads 0 表示自动调度，1 至 4 指定线程上限，包含调用线程。
 * @return 成功返回 MOYUE_OK，失败返回对应的 MoyueStatus。
 */
int moyue_writer_run(MoyueWriter* writer, uint32_t threads)
{
    return writer->run(threads);
}

/**
 * @brief 释放导出任务及尚未写出的压缩结果。
 * @param writer 待释放的任务，源路径和原文仍归调用方所有。
 */
void moyue_writer_close(MoyueWriter* writer)
{
    delete writer;
}
