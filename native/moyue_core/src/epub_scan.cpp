#include "moyue_core.h"
#include "archive_reader.h"
#include "parallel_entries.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <string_view>

/* 导入只需要正文长度和缺失的标题，以下函数直接扫描 UTF-8 原文。 */
namespace
{
    using View = std::string_view;

    /**
     * @brief 忽略 ASCII 大小写比较标签名，不对整章创建小写副本。
     * @param tag 当前标签名。
     * @param name 小写标签名。
     * @return 名称完全一致时返回 true。
     */
    bool matches(View tag, View name)
    {
        /* 长度不同的标签不必逐字节比较。 */
        if (tag.size() != name.size())
        {
            return false;
        }
        /* 只折叠标签名中的英文字母。 */
        for (size_t i = 0; i < name.size(); ++i)
        {
            /* 小写字母与对应大写字母相差 0x20，标题中的数字直接比较。 */
            char ch = tag[i];
            if (ch >= 'A' && ch <= 'Z')
            {
                ch += 'a' - 'A';
            }
            if (ch != name[i])
            {
                return false;
            }
        }
        return true;
    }

    /**
     * @brief 跳过标签属性，找到真正的右尖括号。
     * @param html 整章原文。
     * @param pos 标签名后的偏移。
     * @return 右尖括号位置，未闭合时返回 View::npos。
     */
    size_t tagEnd(View html, size_t pos)
    {
        /* 引号中的大于号属于属性值。 */
        while (pos < html.size() && html[pos] != '>')
        {
            if (html[pos] == '"' || html[pos] == '\'')
            {
                pos = html.find(html[pos], pos + 1);
                /* 属性没有结束引号时停止本章扫描。 */
                if (pos == View::npos)
                {
                    return pos;
                }
            }
            ++pos;
        }
        /* 标签缺失右尖括号。 */
        if (pos == html.size())
        {
            return View::npos;
        }
        return pos;
    }

    /**
     * @brief 跳过脚本和样式内容，其中的比较符、伪标签都不属于正文。
     * @param html 章节原文。
     * @param pos 开始标签之后的偏移。
     * @param name 要查找的结束标签名。
     * @return 结束标签后的偏移，未闭合时返回文末。
     */
    size_t skipBlock(View html, size_t pos, View name)
    {
        /* 只匹配完整的结束标签，避免把 script 等前缀相同的名字当作结束。 */
        while ((pos = html.find("</", pos)) != View::npos)
        {
            pos += 2;
            const size_t after = pos + name.size();
            if (after < html.size() && (html[after] == '>' || html[after] <= ' ') &&
                matches(html.substr(pos, name.size()), name))
            {
                const auto end = html.find('>', after);
                /* 仅在结束标签闭合时继续读取后续正文。 */
                if (end != View::npos)
                {
                    return end + 1;
                }
                break;
            }
        }
        return html.size();
    }

    /**
     * @brief 只复制第一个标题，下一章可直接复用解压缓冲区。
     * @param entry 本章结果。
     * @param text 标题中的原始 XHTML，嵌套格式和长度限制交给 Dart 统一处理。
     * @return 成功返回 MOYUE_OK，标题分配失败返回 MOYUE_NO_MEMORY。
     */
    int saveTitle(MoyueEpubScan& entry, View text)
    {
        /* 空标题沿用默认章名。 */
        if (text.empty())
        {
            return MOYUE_OK;
        }
        entry.title = static_cast<uint8_t*>(std::malloc(text.size()));
        /* 标题申请失败时向调用方报告，已经生成的标题由 Dart 统一释放。 */
        if (!entry.title)
        {
            return MOYUE_NO_MEMORY;
        }
        entry.titleSize = text.size();
        std::memcpy(entry.title, text.data(), text.size());
        return MOYUE_OK;
    }

    /**
     * @brief 逐字节统计正文，仅保留首个候选标题的原始片段。
     * @param html 本章原文，标题位置和标签名均引用这段内存。
     * @param entry 写入 UTF-16 字数及可选的标题，实体沿用导入时的原文计数。
     * @return 成功返回 MOYUE_OK，标题分配失败返回 MOYUE_NO_MEMORY。
     */
    int scan(View html, MoyueEpubScan& entry)
    {
        size_t pos = 0;
        size_t heading = View::npos; // 标题开始标签后的偏移
        View title;                  // 首个完整标题，扫描结束后才复制
        bool inBody = false;

        /* UTF-8 BOM 不属于正文。 */
        if (html.substr(0, 3) == "\xef\xbb\xbf")
        {
            pos = 3;
        }

        /* 每次消费一个文本字节、一个标签或一整段注释。 */
        while (pos < html.size())
        {
            const uint8_t ch = html[pos];
            /* 普通文本按 Dart 字符串的长度规则统计。 */
            if (ch != '<')
            {
                /* 跳过 UTF-8 续字节、ASCII 空白和全角空格，四字节字符占两个码元。 */
                if (ch > 0x20 && (ch & 0xc0) != 0x80 &&
                    !(ch == 0xe3 && html.substr(pos, 3) == "\xe3\x80\x80"))
                {
                    entry.chars += 1 + (ch >= 0xf0);
                }
                ++pos;
                continue;
            }

            /* 注释中的标签和文字均不参与统计。 */
            if (html.substr(pos, 4) == "<!--")
            {
                const size_t end = html.find("-->", pos + 4);
                /* 未闭合的注释延续到文末。 */
                if (end == View::npos)
                {
                    break;
                }
                pos = end + 3;
                continue;
            }

            const bool close = pos + 1 < html.size() && html[pos + 1] == '/';
            const size_t start = pos + 1 + close;
            size_t next = start;
            /* 标签名止于空白、斜杠或右尖括号。 */
            while (next < html.size() && html[next] > ' ' && html[next] != '/' && html[next] != '>')
            {
                ++next;
            }
            const View tag = html.substr(start, next - start);
            const size_t end = tagEnd(html, next);
            /* 未闭合的标签后面没有可确定的正文。 */
            if (end == View::npos)
            {
                break;
            }

            /* 脚本和样式的整段内容都不计入正文，自闭合标签无需跳过后续文本。 */
            if (!close && html[end - 1] != '/' && matches(tag, "script"))
            {
                pos = skipBlock(html, end + 1, "script");
                continue;
            }
            /* 样式块中的字符串也可能包含标签。 */
            if (!close && html[end - 1] != '/' && matches(tag, "style"))
            {
                pos = skipBlock(html, end + 1, "style");
                continue;
            }
            /* 正文起止标签决定统计区间。 */
            if (matches(tag, "body"))
            {
                /* 正文结束后不再统计页尾数据。 */
                if (close)
                {
                    break;
                }
                /* 第一次进入 body 时丢弃头部计数，无 body 的片段保留全文。 */
                if (!inBody)
                {
                    entry.chars = 0;
                    inBody = true;
                }
            }
            /* 目录有标题时不提取。嵌套格式和长度限制交给 Dart 统一处理。 */
            else if (entry.needTitle && !title.data() &&
                     (matches(tag, "title") || matches(tag, "h1") ||
                      matches(tag, "h2") || matches(tag, "h3")))
            {
                /* 记录开始标签之后的首字节。 */
                if (!close && heading == View::npos)
                {
                    heading = end + 1;
                }
                /* 结束标签划定标题范围，后续标题不再处理。 */
                if (close && heading != View::npos)
                {
                    title = html.substr(heading, pos - heading);
                }
            }
            pos = end + 1;
        }
        return saveTitle(entry, title);
    }

    /* 每个线程只保留一份解压缓冲区，批次结束后自动释放。 */
    struct Buffer
    {
        std::unique_ptr<uint8_t[]> bytes; // 当前章节的 XHTML
        uint32_t capacity = 0;            // 已分配的字节数
    };
} // 结束 EPUB 扫描辅助函数

/**
 * @brief 按书脊顺序返回统计结果，线程之间不共享解压缓冲区。
 * @param entries 已清零结果字段的章节数组。
 * @param count 本批章节数。
 * @param threads 线程上限，0 表示小批次串行、大批次最多四线程。
 * @return 成功返回 MOYUE_OK，失败返回对应的解压或扫描错误码。
 */
int moyue_epub_scan(MoyueEpubScan* entries, uint32_t count, uint32_t threads)
{
    /* 短章节合计不足 256 KiB 时直接在调用线程处理。 */
    if (!threads)
    {
        uint64_t total = 0;
        /* 用原文总长度估算本批扫描量。 */
        for (uint32_t i = 0; i < count; ++i)
        {
            total += entries[i].size;
        }
        threads = 1;
        /* 达到阈值后按 CPU 并发能力分配，最多使用四个线程。 */
        if (total >= 256 * 1024)
        {
            threads = std::min(4u, std::thread::hardware_concurrency());
        }
    }

    Buffer buffers[4];
    /**
     * @brief 解压并扫描一个条目，结果写回原索引。
     * @param index 本批章节下标。
     * @param slot 当前线程的缓冲区编号。
     * @return 解压或扫描状态码。
     */
    auto process = [&](size_t index, unsigned slot) -> int
    {
        auto& entry = entries[index];
        auto& buffer = buffers[slot];
        /* 只有遇到更长的章节才扩容，空章节也保留一个有效地址。 */
        const uint32_t size = std::max(1u, entry.size);
        if (size > buffer.capacity)
        {
            buffer.bytes.reset(new (std::nothrow) uint8_t[size]);
            /* 无法分配本章原文时终止该批扫描。 */
            if (!buffer.bytes)
            {
                return MOYUE_NO_MEMORY;
            }
            buffer.capacity = size;
        }
        auto* data = buffer.bytes.get();
        /* 解压器同时检查长度和 CRC，损坏章节不参与统计。 */
        const int status = readArchiveEntry(nullptr, entry.data, entry.method, entry.compressed,
                                            entry.size, entry.crc, data);
        if (status != MOYUE_OK)
        {
            return status;
        }
        return scan(View(reinterpret_cast<const char*>(data), entry.size), entry);
    };
    return parallelEntries(count, threads, process);
}
