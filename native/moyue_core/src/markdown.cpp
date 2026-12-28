#include "moyue_core.h"

#include <algorithm>
#include <string_view>
#include <vector>

/* 扫描状态只在本次调用中使用，不持有 Dart 原文。 */
namespace
{
using Text = std::u16string_view;
using Table = std::vector<uint32_t>;

/* 资源类型顺序与 Dart MarkdownLinkKind 一致。后两种记录引用名，允许先用后定义。 */
enum LinkKind : uint32_t
{
    Image, Link, HtmlImage, HtmlAsset, ImageRef, LinkRef
};

/* 每张表只记录原文位置，不复制正文和资源字符串。 */
struct Index
{
    Table chunks;       /* 起点、终点、之前的标题数、是否含方括号 */
    Table headings;     /* 标题正文起点、终点、级别 */
    Table links;        /* 目标起点、终点、资源类型 */
    Table tasks;        /* 任务框中空格或 x 的位置 */
    Table definitions;  /* 定义行起点、终点、目标起点、终点 */
};

/** @brief 跳过行内空白。 */
size_t skipSpace(Text line, size_t pos = 0)
{
    while (pos < line.size() && (line[pos] == ' ' || line[pos] == '\t'))
    {
        ++pos;
    }
    return pos;
}

/** @brief 统计行首连续相同标记的长度，供围栏、标题与行内代码共用。 */
size_t run(Text text)
{
    size_t count = 0;
    while (count < text.size() && text[count] == text.front())
    {
        ++count;
    }
    return count;
}

/** @brief HTML 标签和属性名只比较 ASCII，忽略大小写。 */
bool sameName(Text name, Text lower)
{
    if (name.size() != lower.size()) return false;
    for (size_t i = 0; i < name.size(); ++i)
    {
        if ((name[i] | 32) != lower[i]) return false;
    }
    return true;
}

/**
 * @brief 提取内嵌 HTML 媒体、封面和附件，跳过引号内的空格。
 * @param tag 不含尖括号的标签内容。
 * @param base 标签内容在原文中的位置。
 * @param links 写入资源区间。
 */
void htmlLinks(Text tag, uint32_t base, Table& links)
{
    const auto name = tag.substr(0, tag.find_first_of(u" \t\r\n/"));
    const bool image = sameName(name, u"img");
    const bool video = sameName(name, u"video");
    const bool anchor = sameName(name, u"a");
    if (!image && !video && !anchor && !sameName(name, u"source") &&
        !sameName(name, u"audio") && !sameName(name, u"link") && !sameName(name, u"script"))
    {
        return;
    }

    /* 逐个读取属性，避免把 data-src 当成 src。 */
    size_t pos = name.size();
    while (pos < tag.size())
    {
        const auto start = tag.find_first_not_of(u" \t\r\n/", pos);
        if (start == Text::npos) break;
        const auto end = tag.find_first_of(u"= \t\r\n", start);
        if (end == Text::npos) break;
        const auto attr = tag.substr(start, end - start);
        pos = skipSpace(tag, end);
        if (pos == tag.size() || tag[pos] != '=') continue;
        pos = skipSpace(tag, pos + 1);
        if (pos == tag.size()) break;

        const auto quote = tag[pos];
        size_t value = pos;
        if (quote == '"' || quote == '\'')
        {
            ++value;
            pos = tag.find(quote, value);
        }
        else
        {
            pos = tag.find_first_of(u" \t\r\n", value);
        }
        pos = std::min(pos, tag.size());
        const uint32_t valueEnd = base + pos;
        if (pos < tag.size()) ++pos;
        LinkKind kind = HtmlAsset;
        if ((image && sameName(attr, u"src")) || (video && sameName(attr, u"poster")))
        {
            kind = HtmlImage;
        }
        else if (anchor && sameName(attr, u"href"))
        {
            kind = Link;
        }
        else if (image || (!sameName(attr, u"src") && !sameName(attr, u"href")))
        {
            continue;
        }
        links.insert(links.end(), {base + uint32_t(value), valueEnd, kind});
    }
}

/** @brief 从 url(...) 中取出样式附件，忽略两侧的引号与空格。 */
void cssLinks(Text line, uint32_t base, Table& links)
{
    size_t pos = 0;
    while ((pos = line.find('(', pos)) != Text::npos)
    {
        ++pos;
        if (pos < 4 || !sameName(line.substr(pos - 4, 3), u"url")) continue;
        auto start = skipSpace(line, pos);
        pos = line.find(')', start);
        if (pos == Text::npos) break;
        auto end = pos++;
        while (end > start && (line[end - 1] == ' ' || line[end - 1] == '\t')) --end;
        if (end > start + 1 && (line[start] == '"' || line[start] == '\'') && line[end - 1] == line[start])
        {
            ++start;
            --end;
        }
        if (end > start) links.insert(links.end(), {base + uint32_t(start), base + uint32_t(end), HtmlAsset});
    }
}

/** @brief 读取链接目标，支持尖括号、转义和路径中的成对括号，标题不计入路径。 */
Text destination(Text text)
{
    text.remove_prefix(skipSpace(text));
    if (text.empty()) return {};
    if (text.front() == '<')
    {
        const auto end = text.find('>');
        if (end == Text::npos) return {};
        return text.substr(1, end - 1);
    }
    int depth = 0;
    for (size_t i = 0; i < text.size(); ++i)
    {
        const auto c = text[i];
        if (c == '\\' && i + 1 < text.size()) ++i;
        else if (c == '(') ++depth;
        else if (c == ')')
        {
            if (depth == 0) return text.substr(0, i);
            --depth;
        }
        else if (c == ' ' || c == '\t') return text.substr(0, i);
    }
    return text;
}

/**
 * @brief 扫描一行中的图片和链接。方括号栈允许图片外再包一层链接。
 * @param line 已去掉引用和列表标记的内容。
 * @param source 整篇原文，跨行标签或链接目标可继续读取下一行。
 * @param index 接收定义及资源区间。
 */
void scanLinks(Text line, Text source, Index& index)
{
    const uint32_t base = line.data() - source.data();
    std::vector<size_t> opens;
    for (size_t i = 0; i < line.size(); ++i)
    {
        const auto c = line[i];
        /* 跳过转义字符及成对的行内代码标记。 */
        if (c == '\\')
        {
            ++i;
            continue;
        }
        if (c == '`')
        {
            const auto width = run(line.substr(i));
            const auto end = line.find(line.substr(i, width), i + width);
            if (end != Text::npos) i = end + width - 1;
            else i += width - 1;
            continue;
        }
        if (c == '<')
        {
            /* 视频与图片属性可分行书写。遇到下一个标签时停止，避免吞掉后续内容。 */
            const uint32_t start = base + i + 1;
            const auto end = source.find_first_of(u"<>", start);
            if (end == Text::npos || source[end] != '>') continue;
            const auto tag = source.substr(start, end - start);
            cssLinks(tag, start, index.links);
            if (tag.substr(0, 7) == u"http://" || tag.substr(0, 8) == u"https://")
            {
                index.links.insert(index.links.end(), {start, uint32_t(end), Link});
            }
            else
            {
                htmlLinks(tag, start, index.links);
            }
            i = end - base;
            continue;
        }
        /* 独立样式也可能写在 style 标签的下一行，行内代码已在上方跳过。 */
        if (c == '(' && i >= 3 && sameName(line.substr(i - 3, 3), u"url"))
        {
            const auto end = line.find(')', i + 1);
            if (end == Text::npos) continue;
            cssLinks(line.substr(i - 3, end - i + 4), base + i - 3, index.links);
            i = end;
            continue;
        }
        if (c == '[') opens.push_back(i);
        if (c != ']' || opens.empty()) continue;

        const auto open = opens.back();
        opens.pop_back();
        const bool image = open > 0 && line[open - 1] == '!';
        auto label = line.substr(open + 1, i - open - 1);
        const auto rest = line.substr(i + 1);
        const bool definition = open == 0 && !rest.empty() && rest.front() == ':';
        LinkKind kind = LinkRef;
        if (image) kind = ImageRef;

        /* 定义与行内链接都允许把目标写在下一行。 */
        if (definition || (!rest.empty() && rest.front() == '('))
        {
            auto value = rest.substr(1);
            if (skipSpace(value) == value.size())
            {
                const auto newline = source.find('\n', base + i + 2);
                if (newline == Text::npos) continue;
                const auto next = source.substr(newline + 1);
                value = next.substr(0, next.find_first_of(u"\r\n"));
            }
            const auto url = destination(value);
            if (url.empty()) continue;
            if (definition)
            {
                const uint32_t start = url.data() - source.data();
                const uint32_t end = value.data() + value.size() - source.data();
                index.definitions.insert(index.definitions.end(),
                    {base, end, start, start + uint32_t(url.size())});
                return;
            }
            label = url;
            i = label.data() - line.data() + label.size() - 1;
            kind = Link;
            if (image) kind = Image;
        }
        else if (!rest.empty() && rest.front() == '[')
        {
            const auto end = rest.find(']');
            if (end == Text::npos) continue;
            if (end > 1) label = rest.substr(1, end - 1);
            i += end + 1;
        }
        if (label.empty()) continue;
        const uint32_t start = base + (label.data() - line.data());
        index.links.insert(index.links.end(), {start, start + uint32_t(label.size()), kind});
    }
}

/* 一个语义块结束后立即并入当前分块，只保留尚未提交的起止位置。 */
struct Blocks
{
    Index& index;
    uint32_t target;        /* 阅读器默认 480，编辑器默认 3200 */
    uint32_t start = 0;
    uint32_t end = 0;
    uint32_t firstHeading = 0;
    bool heading = false;
    bool brackets = false;
    bool multiple = false;

    /** @brief 保持原分组规则，标题前达到 55% 即可分块，普通段落最多放宽至 135%。 */
    void flush()
    {
        if (end == start || !target) return;
        auto& chunks = index.chunks;
        bool split = chunks.empty();
        if (!split)
        {
            const auto head = chunks[chunks.size() - 4];
            const auto length = chunks[chunks.size() - 3] - head;
            split = length >= target ||
                    (heading && length >= (target * 55 + 50) / 100) ||
                    (multiple && end - head > (target * 135 + 50) / 100);
        }
        if (split)
        {
            chunks.insert(chunks.end(), {start, end, firstHeading, uint32_t(brackets)});
        }
        else
        {
            chunks[chunks.size() - 3] = end;
            chunks.back() |= brackets;
        }
        multiple = !split;
        start = end;
        brackets = false;
    }

    /** @brief 空行不独立成块，首行决定是否优先在标题前分段。 */
    void line(uint32_t begin, uint32_t stop, bool atx = false)
    {
        if (start == end)
        {
            start = begin;
            firstHeading = index.headings.size() / 3;
            heading = atx;
        }
        end = stop;
    }
};

/** @brief 返回无序或有序列表标记及后续空白的长度。 */
size_t listPrefix(Text text)
{
    size_t i = 0;
    while (i < text.size() && i < 9 && text[i] >= '0' && text[i] <= '9') ++i;
    if (i == text.size()) return 0;
    const auto marker = text[i];
    if (i && marker != '.' && marker != ')') return 0;
    if (!i && marker != '-' && marker != '*' && marker != '+') return 0;
    const auto content = skipSpace(text, i + 1);
    if (content == i + 1) return 0;
    return content;
}

/**
 * @brief 按行建立结构索引。围栏和公式区内的空行、任务、图片及标题均按原文处理。
 * @param source UTF-16 原文。
 * @param target 分块目标长度。
 * @param chunksOnly 编辑器无需目录和资源。
 * @return 各表中的偏移均相对整篇原文。
 */
Index scan(Text source, uint32_t target, bool chunksOnly)
{
    Index result;
    Blocks block{result, target};
    char16_t fence = 0;
    size_t width = 0;
    bool math = false;
    bool inList = false;
    uint32_t paragraph = 0;
    bool canUnderline = false;

    /* 跳过 CRLF 时仍按两个码元累计位置，确保 Dart substring 与任务位置一致。 */
    for (size_t pos = 0; pos < source.size();)
    {
        const uint32_t begin = pos;
        const auto newline = std::min(source.find('\n', pos), source.size());
        pos = newline + 1;
        auto line = source.substr(begin, newline - begin);
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        const uint32_t end = begin + line.size();
        while (!line.empty() && (line.back() == ' ' || line.back() == '\t')) line.remove_suffix(1);

        /* 剥离块引用前缀，仅用于识别语法，分块仍保留完整原文。 */
        auto indent = skipSpace(line);
        bool quoted = false;
        while (indent <= 3 && indent < line.size() && line[indent] == '>')
        {
            quoted = true;
            line.remove_prefix(indent + 1);
            if (!line.empty() && line.front() == ' ') line.remove_prefix(1);
            indent = skipSpace(line);
        }
        auto body = line.substr(indent);
        const bool mathEnd = body.size() >= 2 && body.substr(body.size() - 2) == u"$$";
        if (fence || math)
        {
            block.line(begin, end);
            if (math && mathEnd) math = false;
            if (fence && body.size() >= width && body.front() == fence && run(body) == body.size())
            {
                fence = 0;
            }
            continue;
        }

        /* 连续的列表、引用和表格只在块外分开，缩进代码不参与语法识别。 */
        if (body.empty())
        {
            if (!quoted) block.flush();
            inList = false;
            canUnderline = false;
            continue;
        }
        if (!inList && (indent >= 4 || line.front() == '\t'))
        {
            block.line(begin, end);
            canUnderline = false;
            continue;
        }
        const auto marker = listPrefix(body);
        inList = marker || (inList && indent >= 2);
        body.remove_prefix(marker);
        if (body.empty()) continue;
        const uint32_t offset = body.data() - source.data();
        const auto first = body.front();
        if (first == '`' || first == '~')
        {
            width = run(body);
            if (width >= 3 && (first == '~' || body.find('`', width) == Text::npos))
            {
                block.line(begin, end);
                fence = first;
                canUnderline = false;
                continue;
            }
        }
        if (body.substr(0, 2) == u"$$")
        {
            block.line(begin, end);
            math = body.size() == 2 || !mathEnd;
            canUnderline = false;
            continue;
        }

        /* ATX 标题可能带行尾井号。Setext 标题使用前一段的位置，不按文字反查。 */
        size_t level = 0;
        if (first == '#') level = run(body);
        const bool atx = level && level <= 6 &&
            (level == body.size() || skipSpace(body, level) > level);
        if (atx && !quoted && !inList) block.flush();
        const uint32_t previousEnd = block.end;
        block.line(begin, end, atx);
        if (chunksOnly) continue;
        if (atx)
        {
            const auto title = skipSpace(body, level);
            auto stop = body.size();
            while (stop > title && body[stop - 1] == '#') --stop;
            if (stop > title && body[stop - 1] != ' ' && body[stop - 1] != '\t') stop = body.size();
            result.headings.insert(result.headings.end(),
                {offset + uint32_t(title), offset + uint32_t(stop), uint32_t(level)});
            canUnderline = false;
        }
        else if ((first == '=' || first == '-') && run(body) == body.size())
        {
            if (canUnderline)
            {
                uint32_t rank = 2;
                if (first == '=') rank = 1;
                result.headings.insert(result.headings.end(), {paragraph, previousEnd, rank});
            }
            canUnderline = false;
        }
        else
        {
            if (!canUnderline) paragraph = offset;
            canUnderline = !marker && body.find(u"]:") == Text::npos;
        }

        /* 任务记录方括号中间的码元，勾选时只替换该字符。 */
        if (marker && body.size() >= 3 && first == '[' && body[2] == ']' &&
            (body[1] == ' ' || body[1] == 'x' || body[1] == 'X') &&
            (body.size() == 3 || skipSpace(body, 3) > 3))
        {
            result.tasks.push_back(offset + 1);
            body.remove_prefix(3);
        }
        const bool brackets = body.find('[') != Text::npos;
        if (brackets || body.find('<') != Text::npos || body.find('(') != Text::npos)
        {
            block.brackets |= brackets;
            scanLinks(body, source, result);
        }
    }
    block.flush();
    /* 短文、空文和单块文档保留首尾空白，直接使用原文。 */
    if (result.chunks.size() <= 4) result.chunks = {0, uint32_t(source.size()), 0, 0};
    return result;
}
} // namespace

/** @brief 将各表顺序写入同一块内存，Dart 只跨 FFI 复制一次索引。 */
size_t moyue_markdown_index(const void* text, uint32_t length, uint32_t target,
                            int chunks_only, uint32_t** output)
{
    const auto index = scan(Text(static_cast<const char16_t*>(text), length), target, chunks_only);
    const uint32_t headings = 4 + index.chunks.size();
    const uint32_t links = headings + index.headings.size();
    const uint32_t tasks = links + index.links.size();
    const uint32_t definitions = tasks + index.tasks.size();
    const size_t count = definitions + index.definitions.size();
    auto* data = new uint32_t[count];
    *output = data;
    data[0] = headings;
    data[1] = links;
    data[2] = tasks;
    data[3] = definitions;

    /* 表头已写入四个偏移，随后按表头约定的顺序拼接。 */
    auto* cursor = data + 4;
    for (auto table : {&index.chunks, &index.headings, &index.links, &index.tasks, &index.definitions})
    {
        cursor = std::copy(table->begin(), table->end(), cursor);
    }
    return count;
}

/** @brief 释放返回给 Dart 的连续索引表。 */
void moyue_markdown_free(uint32_t* output)
{
    delete[] output;
}
