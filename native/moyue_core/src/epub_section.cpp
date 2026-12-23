#include "html_section.h"
#include <lexbor/dom/interfaces/character_data.h>
#include <lexbor/html/interfaces/document.h>
#include <lexbor/html/serialize.h>
#include <lexbor/tag/const.h>
#include <algorithm>
#include <cctype>
#include <charconv>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

/* EPUB 专用清洗规则。节点由本次解析的 Lexbor 文档统一管理。 */
namespace
{
    using Node = lxb_dom_node_t;
    using View = std::string_view;
    using html::writeNumber;

    /** @brief 读取属性的只读视图，修改属性前须用完该视图。 */
    View attribute(Node* node, View name)
    {
        size_t size = 0;
        const auto* data = lxb_dom_element_get_attribute(lxb_dom_interface_element(node),
            reinterpret_cast<const lxb_char_t*>(name.data()), name.size(), &size);
        if (!size)
        {
            return {};
        }
        return {reinterpret_cast<const char*>(data), size};
    }

    /** @brief 写入清洗后的属性，空值表示删除该属性。 */
    void setAttribute(Node* node, View name, View value)
    {
        auto* element = lxb_dom_interface_element(node);
        const auto* key = reinterpret_cast<const lxb_char_t*>(name.data());
        if (value.empty())
        {
            lxb_dom_element_remove_attribute(element, key, name.size());
            return;
        }
        lxb_dom_element_set_attribute(element, key, name.size(),
            reinterpret_cast<const lxb_char_t*>(value.data()), value.size());
    }

    /** @brief 去除属性或样式声明两端的空白。 */
    View trim(View value)
    {
        const auto start = value.find_first_not_of(" \t\r\n\f\v");
        if (start == View::npos)
        {
            return {};
        }
        return value.substr(start, value.find_last_not_of(" \t\r\n\f\v") - start + 1);
    }

    /** @brief 仅对属性关键字忽略大小写，原文和文件名保持不变。 */
    std::string lower(View value)
    {
        std::string result(value);
        for (char& ch : result)
        {
            ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
        }
        return result;
    }

    /** @brief 取出分隔符前的一段，并将视图移至下一段。 */
    View take(View& input, char separator)
    {
        const auto end = input.find(separator);
        const auto value = input.substr(0, end);
        input.remove_prefix(value.size() + (end != View::npos));
        return value;
    }

    /** @brief 去掉与纸张、墨模式及用户字体冲突的属性，保留语义排版。 */
    void cleanStyle(Node* node)
    {
        for (const auto name : {"bgcolor", "color", "face"})
        {
            setAttribute(node, name, {});
        }

        auto style = attribute(node, "style");
        std::string kept;
        /* 逐项过滤声明，属性名统一小写，值沿用原文。 */
        while (!style.empty())
        {
            auto declaration = take(style, ';');
            const auto name = lower(trim(take(declaration, ':')));
            const auto value = trim(declaration);
            if (value.empty() || (name != "text-align" && name != "font-weight" &&
                name != "font-style" && name != "text-decoration"))
            {
                continue;
            }
            if (!kept.empty())
            {
                kept += "; ";
            }
            kept += name + ": ";
            kept += value;
        }
        setAttribute(node, "style", kept);
    }

    /** @brief 解码资源名中的百分号转义，遇到不完整的转义则保留原路径。 */
    std::string decodePath(const std::string& path)
    {
        std::string decoded;
        for (size_t i = 0; i < path.size(); ++i)
        {
            /* 普通字符直接复制，百分号后两个十六进制数字组成一个字节。 */
            if (path[i] != '%')
            {
                decoded += path[i];
                continue;
            }
            if (i + 2 >= path.size())
            {
                return path;
            }
            unsigned char byte = 0;
            const char* start = path.data() + i + 1;
            const auto parsed = std::from_chars(start, start + 2, byte, 16);
            if (parsed.ptr != start + 2)
            {
                return path;
            }
            decoded += static_cast<char>(byte);
            i += 2;
        }
        return decoded;
    }

    /**
     * @brief 将章节相对图片路径转换为 ZIP 内路径。
     * @param baseDir 章节所在目录。
     * @param src 原始图片地址。
     * @return 解析后的路径，空串表示保留原节点。
     */
    std::string imagePath(const char* baseDir, View src)
    {
        src = trim(src);
        src = src.substr(0, src.find('#'));
        if (src.empty())
        {
            return {};
        }
        std::string path = std::string(baseDir) + "/";
        path += src;
        std::replace(path.begin(), path.end(), '\\', '/');
        if (path.find('%') != std::string::npos)
        {
            path = decodePath(path);
        }

        std::string result;
        View rest = path;
        /* 按目录逐层合并，不能从压缩包根目录再向上返回。 */
        while (!rest.empty())
        {
            const auto part = take(rest, '/');
            if (part.empty() || part == ".")
            {
                continue;
            }
            if (part == "..")
            {
                if (result.empty())
                {
                    return {};
                }
                result.resize(result.rfind('/'));
                continue;
            }
            /* 统一加前导斜杠，回退第一层目录时也能找到分隔符。 */
            result += '/';
            result += part;
        }
        result.erase(0, 1);
        return result;
    }

    /** @brief 只识别单张图片包裹的 SVG，图形或多图布局保留完整 DOM。 */
    View svgSource(Node* svg)
    {
        View source;
        for (auto* node = svg->first_child; node; node = node->next)
        {
            if (node->type != LXB_DOM_NODE_TYPE_ELEMENT)
            {
                continue;
            }
            if (node->local_name != LXB_TAG_IMAGE || !source.empty())
            {
                return {};
            }
            source = attribute(node, "xlink:href");
            if (source.empty())
            {
                source = attribute(node, "href");
            }
        }
        return source;
    }

    /** @brief 普通图片更新路径，SVG 封面转换成阅读器可加载的 img。 */
    void cleanImage(Node* node, const char* baseDir)
    {
        const bool svg = node->local_name == LXB_TAG_SVG;
        auto src = attribute(node, "src");
        if (svg)
        {
            src = svgSource(node);
        }
        /* 网络图片和内嵌图片不参与书内目录合并。 */
        std::string path;
        if (src.find("http://") == 0 || src.find("https://") == 0 || src.find("data:") == 0)
        {
            if (!svg)
            {
                return;
            }
            path = src;
        }
        else
        {
            path = imagePath(baseDir, src);
            if (path.empty())
            {
                return;
            }
        }
        if (svg)
        {
            auto* img = lxb_dom_document_create_element(node->owner_document,
                reinterpret_cast<const lxb_char_t*>("img"), 3, nullptr);
            lxb_dom_node_insert_before(node, lxb_dom_interface_node(img));
            lxb_dom_node_remove(node);
            node = lxb_dom_interface_node(img);
        }
        setAttribute(node, "src", path);
    }

    /** @brief 只复制脚注和上标的文字，普通段落直接在 DOM 中计数。 */
    std::string textOf(Node* node)
    {
        size_t size = 0;
        auto* data = lxb_dom_node_text_content(node, &size);
        std::string text(trim({reinterpret_cast<const char*>(data), size}));
        lxb_dom_document_destroy_text(node->owner_document, data);
        return text;
    }

    /** @brief 判断链接内是否嵌有上标，找到第一个 sup 即停止。 */
    lexbor_action_t findSup(Node* node, void* found)
    {
        if (node->local_name == LXB_TAG_SUP)
        {
            *static_cast<bool*>(found) = true;
            return LEXBOR_ACTION_STOP;
        }
        return LEXBOR_ACTION_OK;
    }

    /** @brief 识别 EPUB 语义属性、常见脚注编号和上标引用。 */
    bool noteReference(Node* link, const std::string& id)
    {
        /* 有明确语义的链接无需再扫描子节点。 */
        if (lower(attribute(link, "epub:type")).find("noteref") != View::npos ||
            lower(attribute(link, "role")) == "doc-noteref" ||
            link->parent->local_name == LXB_TAG_SUP)
        {
            return true;
        }

        /* 部分书籍只用 fn、note 或 n 加数字标识脚注。 */
        const auto key = lower(id);
        if (key.find("fn") == 0 || key.find("note") == 0 || key.find("footnote") == 0 ||
            key.find("endnote") == 0 ||
            (key.size() > 1 && key[0] == 'n' && key[1] >= '0' && key[1] <= '9'))
        {
            return true;
        }
        bool found = false;
        lxb_dom_node_simple_walk(link, findSup, &found);
        return found;
    }

    /** @brief 按 Dart Uri.encodeComponent 的规则将脚注编号编码到内部链接。 */
    std::string noteUrl(View id)
    {
        constexpr View hex = "0123456789ABCDEF";
        std::string url = "moyue-footnote://";
        for (unsigned char ch : id)
        {
            /* 非 ASCII 字符按 UTF-8 字节逐个转义。 */
            if (std::isalnum(ch) || View("-_.!~*'()").find(ch) != View::npos)
            {
                url += ch;
                continue;
            }
            url += '%';
            url += hex[ch >> 4];
            url += hex[ch & 15];
        }
        return url;
    }

    /* 一条脚注对应一个目标，多个引用共享同一份正文。 */
    struct Note
    {
        std::string id;     /* 原文目标编号。 */
        std::string label;  /* 上标文字，图片上标沿用编号。 */
        std::string text;   /* 去除标签后的脚注内容。 */
    };

    /**
     * @brief 先收集引用，再提取目标，最后只改写确实有正文的脚注链接。
     * @param elements 文档顺序的元素快照，移除 aside 后仍可读取内部 li 的编号。
     * @return 按原文排列的脚注。
     */
    std::vector<Note> extractNotes(const std::vector<Node*>& elements)
    {
        std::vector<std::pair<Node*, std::string>> links;
        std::unordered_set<std::string> references;
        for (auto* node : elements)
        {
            if (node->local_name != LXB_TAG_A)
            {
                continue;
            }
            const auto href = trim(attribute(node, "href"));
            const auto hash = href.find('#');
            if (hash == View::npos || hash + 1 == href.size())
            {
                continue;
            }
            std::string id(href.substr(hash + 1));
            if (noteReference(node, id))
            {
                references.insert(id);
            }
            links.emplace_back(node, id);
        }

        std::vector<Note> notes;
        std::unordered_map<std::string, size_t> index;
        /* 即使没有引用，显式标识为脚注的元素也需要收集。 */
        for (auto* node : elements)
        {
            const std::string id(trim(attribute(node, "id")));
            if (id.empty())
            {
                continue;
            }
            const auto type = lower(attribute(node, "epub:type"));
            const bool footnote = type.find("footnote") != View::npos;
            if (!footnote && type.find("endnote") == View::npos && !references.count(id))
            {
                continue;
            }
            auto text = textOf(node);
            if (text.empty())
            {
                continue;
            }
            const auto [entry, added] = index.emplace(id, notes.size());
            if (added)
            {
                notes.push_back({id, id, {}});
            }
            notes[entry->second].text = std::move(text);
            /* 普通锚点仍可参与阅读定位，只移除独立的脚注正文。 */
            if (footnote || node->local_name == LXB_TAG_ASIDE)
            {
                lxb_dom_node_remove(node);
            }
        }

        /* 普通章节跳转和找不到目标的引用保持原样。 */
        for (const auto& [link, id] : links)
        {
            const auto found = index.find(id);
            if (found == index.end())
            {
                continue;
            }
            auto label = textOf(link);
            if (!label.empty())
            {
                notes[found->second].label = std::move(label);
            }
            setAttribute(link, "href", noteUrl(id));
        }
        return notes;
    }

    /** @brief 收集元素后再修改 DOM，避免删除当前节点打断 Lexbor 遍历。 */
    lexbor_action_t collect(Node* node, void* context)
    {
        if (node->type == LXB_DOM_NODE_TYPE_ELEMENT)
        {
            static_cast<std::vector<Node*>*>(context)->push_back(node);
        }
        return LEXBOR_ACTION_OK;
    }

    /** @brief 检查段落边界，复杂布局必须在修改文档前交给原有 DOM 流程。 */
    bool collectElements(Node* root, std::vector<Node*>& elements)
    {
        for (auto* node = root->first_child; node; node = node->next)
        {
            /* 根节点下的直接文本不能随段间换行一起丢弃。 */
            if (node->type == LXB_DOM_NODE_TYPE_TEXT)
            {
                const auto& text = lxb_dom_interface_character_data(node)->data;
                if (!trim({reinterpret_cast<const char*>(text.data), text.length}).empty())
                {
                    return false;
                }
                continue;
            }
            if (node->type != LXB_DOM_NODE_TYPE_ELEMENT)
            {
                continue;
            }
            const auto tag = node->local_name;
            const bool heading = tag >= LXB_TAG_H1 && tag <= LXB_TAG_H6;
            if (!heading && tag != LXB_TAG_P && tag != LXB_TAG_IMG && tag != LXB_TAG_HR &&
                tag != LXB_TAG_DIV && tag != LXB_TAG_FIGURE && tag != LXB_TAG_SVG &&
                tag != LXB_TAG_ASIDE && tag != LXB_TAG_SCRIPT && tag != LXB_TAG_STYLE &&
                tag != LXB_TAG_LINK)
            {
                return false;
            }

            const size_t start = elements.size();
            elements.push_back(node);
            lxb_dom_node_simple_walk(node, collect, &elements);
            /* 独立脚注会整段移除，其内部允许使用列表和段落。 */
            if (tag == LXB_TAG_ASIDE && !attribute(node, "id").empty() &&
                lower(attribute(node, "epub:type")).find("footnote") != View::npos)
            {
                continue;
            }

            /* 正文只接受行内内容和插图，不能遗漏嵌套块的独立定位。 */
            for (size_t i = start; i < elements.size(); ++i)
            {
                auto* child = elements[i];
                const auto name = child->local_name;
                if ((child != node && htmlElementKind(child) == 'B' && name != LXB_TAG_IMG) ||
                    name == LXB_TAG_TABLE || name == LXB_TAG_MATH ||
                    (name == LXB_TAG_SVG && svgSource(child).empty()))
                {
                    return false;
                }
            }
        }
        return true;
    }

    /** @brief 排版空格也可能计入字数，但全为空白的段落不应新增书签。 */
    bool hasReadingText(View text)
    {
        /* ASCII 之外的空白按 UTF-8 整个字符匹配，不能按字节逐个删除。 */
        constexpr View spaces = u8"\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005"
                                u8"\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff";
        while (!text.empty())
        {
            text = trim(text);
            if (text.empty())
            {
                return false;
            }
            const auto ch = static_cast<unsigned char>(text.front());
            if (ch < 0xc0 || ch >= 0xf0)
            {
                return true;
            }
            const size_t size = 2 + (ch >= 0xe0);
            if (text.size() < size || spaces.find(text.substr(0, size)) == View::npos)
            {
                return true;
            }
            text.remove_prefix(size);
        }
        return false;
    }

    /* 每段保留原节点和锚点，生成书签后才序列化。 */
    struct Part
    {
        Node* node;                  /* 段落、标题或整张插图。 */
        std::vector<Node*> anchors;  /* 文档顺序的锚点及待编号图片。 */
        uint32_t length = 0;         /* 含空白的文本长度。 */
        uint32_t visible = 0;        /* 用于进度的字符数。 */
        uint32_t images = 0;         /* 图片数，包含脚注图标。 */
        bool hasText = false;        /* 空白占位段不参与定位。 */
    };

    /** @brief 在清洗后的段落中统计文字、图片并保留行内锚点。 */
    lexbor_action_t inspect(Node* node, void* context)
    {
        auto& part = *static_cast<Part*>(context);
        if (node->type == LXB_DOM_NODE_TYPE_TEXT)
        {
            const auto& text = lxb_dom_interface_character_data(node)->data;
            html::countText(text, part.length, part.visible);
            if (!part.hasText)
            {
                part.hasText = hasReadingText({reinterpret_cast<const char*>(text.data), text.length});
            }
        }
        else if (node->type == LXB_DOM_NODE_TYPE_ELEMENT)
        {
            /* 段首可能是空段落，已有 id 仍用于链接跳转。 */
            const bool image = node->local_name == LXB_TAG_IMG;
            if (image || node == part.node || !attribute(node, "id").empty())
            {
                part.anchors.push_back(node);
            }
            part.images += image;
        }
        return LEXBOR_ACTION_OK;
    }

    /**
     * @brief 优先保留书内编号，避免生成的书签与后文锚点重名。
     * @param parts 已移除脚注的正文。
     * @return 按书签分配顺序排列的位置编号。
     */
    std::vector<std::string> markPositions(const std::vector<Part>& parts)
    {
        std::unordered_set<std::string> ids;
        std::vector<Node*> positions;
        std::vector<Node*> mixed;
        for (const auto& part : parts)
        {
            /* 图片独立定位，空段与纯插图容器不占用书签编号。 */
            for (auto* node : part.anchors)
            {
                const auto id = html::elementId(node);
                if (!id.empty())
                {
                    ids.insert(id);
                }
                if (node->local_name == LXB_TAG_IMG)
                {
                    positions.push_back(node);
                }
            }
            if (!part.hasText || htmlElementKind(part.node) != 'B')
            {
                continue;
            }
            if (!part.images)
            {
                positions.push_back(part.node);
            }
            else if (part.node->local_name == LXB_TAG_P)
            {
                mixed.push_back(part.node);
            }
        }

        /* 含图文字段最后编号，避免挤占旧版已保存的图片和后续段落书签。 */
        positions.insert(positions.end(), mixed.begin(), mixed.end());
        std::vector<std::string> result;
        std::unordered_set<std::string> marked;
        unsigned nextId = 0;
        for (auto* node : positions)
        {
            auto id = html::elementId(node);
            if (id.empty() || marked.count(id))
            {
                do
                {
                    id = "moyue-reading-block-" + std::to_string(nextId++);
                } while (!ids.insert(id).second);
                html::setId(node, id);
            }
            marked.insert(id);
            result.push_back(std::move(id));
        }
        return result;
    }

    /** @brief 先写 UTF-8 字节数，再写字段内容。 */
    void writeField(std::string& out, View value)
    {
        writeNumber(out, value.size());
        out += value;
    }

    /* 每个渲染块最多包含十二个段落，短章节沿用完整正文。 */
    struct Section
    {
        std::string markup;    /* 已转义的 HTML。 */
        std::string anchors;   /* 链接跳转用的锚点。 */
        uint32_t units = 0;    /* HTML 的 UTF-16 长度，用于判断分块边界。 */
        uint32_t length = 0;   /* 排版估高用的正文长度。 */
        uint32_t visible = 0;  /* 可见字符数。 */
        uint32_t images = 0;   /* 图片数。 */
        uint32_t blocks = 0;   /* 本块的段落数。 */
    };

    /** @brief 接收 Lexbor 已转义的标签与正文，四字节字符占两个 UTF-16 码元。 */
    lxb_status_t appendMarkup(const lxb_char_t* data, size_t size, void* context)
    {
        auto& section = *static_cast<Section*>(context);
        section.markup.append(reinterpret_cast<const char*>(data), size);
        for (size_t i = 0; i < size; ++i)
        {
            /* 续字节不单独计数。 */
            if ((data[i] & 0xc0) != 0x80)
            {
                section.units += 1 + (data[i] >= 0xf0);
            }
        }
        return LXB_STATUS_OK;
    }

    /** @brief 短章保留原容器，长章按段落边界输出与 HTML 相同的块记录。 */
    void writeParts(std::string& out, Node* body, const std::vector<Part>& parts)
    {
        const bool single = parts.size() < 18;
        size_t start = 0;
        do
        {
            Section section;
            /* 不拆短章，保持居中、换行和单章渲染方式。 */
            if (single)
            {
                lxb_html_serialize_deep_cb(body, html::appendHtml, &section.markup);
            }
            while (start < parts.size())
            {
                const auto& part = parts[start++];
                section.length += part.length;
                section.visible += part.visible;
                section.images += part.images;
                ++section.blocks;
                if (single)
                {
                    continue;
                }
                /* 所有锚点都能跳转，只有已标记的位置参与进度恢复。 */
                for (auto* node : part.anchors)
                {
                    const auto id = attribute(node, "id");
                    if (!id.empty())
                    {
                        writeField(section.anchors, id);
                    }
                }
                lxb_html_serialize_tree_cb(part.node, appendMarkup, &section);
                if (section.blocks >= 12 || section.units >= 4500)
                {
                    break;
                }
            }
            writeNumber(out, section.length);
            writeNumber(out, section.visible);
            writeNumber(out, section.images);
            writeNumber(out, section.blocks);
            out += section.anchors;
            writeNumber(out, 0);
            writeField(out, section.markup);
        } while (start < parts.size());
    }
} // EPUB 专用清洗与分块

/**
 * @brief 复用一次 Lexbor 解析，直接生成 EPUB 阅读器可用的章节数据。
 * @param out P 标记后依次写入脚注、书签位置和正文块。
 * @param doc 当前 XHTML 文档。
 * @param baseDir 章节在压缩包中的目录。
 * @return 成功返回 true，复杂布局返回 false 交给原 DOM 流程。
 */
bool writeEpubSections(std::string& out, lxb_html_document_t* doc, const char* baseDir)
{
    auto* body = lxb_dom_interface_node(doc->body);
    if (!body)
    {
        return false;
    }
    auto* root = html::flowRoot(body, true);
    std::vector<Node*> elements;
    if (!collectElements(root, elements))
    {
        return false;
    }

    /* 先移除干扰脚注文字的节点，再清洗样式与资源地址。 */
    for (auto* node : elements)
    {
        const auto tag = node->local_name;
        if (tag == LXB_TAG_SCRIPT || tag == LXB_TAG_STYLE || tag == LXB_TAG_LINK)
        {
            lxb_dom_node_remove(node);
            continue;
        }
        if (lxb_dom_interface_element(node)->first_attr)
        {
            cleanStyle(node);
        }
        if (tag == LXB_TAG_IMG || tag == LXB_TAG_SVG)
        {
            cleanImage(node, baseDir);
        }
    }
    const auto notes = extractNotes(elements);
    std::vector<Part> parts;
    /* 仅统计仍在正文中的元素，保留空段的排版占位。 */
    for (auto* node = root->first_child; node; node = node->next)
    {
        if (node->type != LXB_DOM_NODE_TYPE_ELEMENT)
        {
            continue;
        }
        Part part{node, {}};
        inspect(node, &part);
        lxb_dom_node_simple_walk(node, inspect, &part);
        parts.push_back(std::move(part));
    }
    const auto positions = markPositions(parts);

    /* 单独记录书签位置，避免将普通的行内链接当作可恢复的段落。 */
    out.push_back('P');
    writeNumber(out, notes.size());
    for (const auto& note : notes)
    {
        writeField(out, note.id);
        writeField(out, note.label);
        writeField(out, note.text);
    }
    writeNumber(out, positions.size());
    for (const auto& id : positions)
    {
        writeField(out, id);
    }
    writeParts(out, body, parts);
    return true;
}
