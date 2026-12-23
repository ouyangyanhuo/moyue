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

    /** @brief 排版空格也可能计入字数，但全为空白的段落不应新增书签。 */
    bool hasReadingText(Node* node)
    {
        const auto& data = lxb_dom_interface_character_data(node)->data;
        View text(reinterpret_cast<const char*>(data.data), data.length);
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

    /* 只记录尚未闭合的阅读块，嵌套深度由文档决定。 */
    struct Block
    {
        Node* node;              /* 当前段落、列表项、单元格或插图。 */
        bool hasChild = false;   /* 子块已有自己的定位，外层不重复编号。 */
        bool hasText = false;    /* 空白占位段不占用书签。 */
        bool hasImage = false;   /* 含图文字段沿用旧版的延后编号顺序。 */
    };

    /** @brief 退出阅读块时决定书签归属，子块的图文状态同步给外层。 */
    void finishBlock(std::vector<Block>& stack, std::vector<Node*>& positions,
                     std::vector<Node*>& mixed)
    {
        const auto block = stack.back();
        stack.pop_back();
        auto* node = block.node;
        /* 插图可独立定位，普通文字只标记最内层块。 */
        const bool image = node->local_name == LXB_TAG_IMG;
        if (image || (block.hasText && !block.hasChild))
        {
            positions.push_back(node);
        }
        else if (node->local_name == LXB_TAG_P && block.hasText && block.hasImage)
        {
            mixed.push_back(node);
        }

        /* 段落内的图片和文字可能隔着多层行内标签。 */
        if (!stack.empty())
        {
            stack.back().hasImage |= image || block.hasImage;
            stack.back().hasText |= block.hasText;
        }
    }

    /**
     * @brief 按文档顺序筛选最内层阅读块，保留书籍原有的锚点。
     * @param body 已清洗的正文，脚注已移除，封面已转换为图片。
     * @return 书签位置编号，普通链接锚点不在其中。
     */
    std::vector<std::string> markPositions(Node* body)
    {
        std::unordered_set<std::string> ids;
        std::vector<Node*> positions;
        std::vector<Node*> mixed;
        std::vector<Block> stack;
        bool hasText = false;

        /* 沿父子指针迭代遍历，避免为每个外层容器反复扫描整棵子树。 */
        auto* node = body->first_child;
        while (node && node != body)
        {
            if (node->type == LXB_DOM_NODE_TYPE_ELEMENT)
            {
                /* 先收集全部 id，后面生成的书签不能与书内锚点重名。 */
                const auto id = attribute(node, "id");
                if (!id.empty())
                {
                    ids.emplace(id);
                }
                if (htmlElementKind(node) == 'B')
                {
                    if (!stack.empty())
                    {
                        stack.back().hasChild = true;
                    }
                    stack.push_back({node});
                }
            }
            else if (node->type == LXB_DOM_NODE_TYPE_TEXT && hasReadingText(node))
            {
                hasText = true;
                if (!stack.empty())
                {
                    stack.back().hasText = true;
                }
            }

            /* 先处理子节点，离开当前块时才知道它是否包含更细的定位。 */
            if (node->first_child)
            {
                node = node->first_child;
                continue;
            }
            /* 一个分支结束后逐层退回，直到找到下一个兄弟节点。 */
            while (node != body)
            {
                if (!stack.empty() && stack.back().node == node)
                {
                    finishBlock(stack, positions, mixed);
                }
                if (node->next)
                {
                    node = node->next;
                    break;
                }
                node = node->parent;
            }
        }

        /* 只有行内内容时补一个定位容器，保留原有文字与标签的先后顺序。 */
        if (positions.empty() && hasText)
        {
            auto* div = lxb_dom_document_create_element(body->owner_document,
                reinterpret_cast<const lxb_char_t*>("div"), 3, nullptr);
            auto* wrapper = lxb_dom_interface_node(div);
            /* 按原顺序移动所有子节点，避免复制正文。 */
            while (body->first_child)
            {
                auto* child = body->first_child;
                lxb_dom_node_remove(child);
                lxb_dom_node_insert_child(wrapper, child);
            }
            lxb_dom_node_insert_child(body, wrapper);
            positions.push_back(wrapper);
        }

        /* 含图文字段最后编号，避免挤占旧版已保存的图片和后续段落书签。 */
        positions.insert(positions.end(), mixed.begin(), mixed.end());
        std::vector<std::string> result;
        std::unordered_set<std::string> marked;
        unsigned nextId = 0;
        for (auto* node : positions)
        {
            auto id = html::elementId(node);
            /* 同名块只让第一个保留原编号，新编号跳过全章已有的锚点。 */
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

    /** @brief 只在正常文档流的顶层分块，表格、列表和带样式容器的子树保持完整。 */
    bool canSplitAt(Node* node)
    {
        switch (node->local_name)
        {
            case LXB_TAG_P:
            case LXB_TAG_H1:
            case LXB_TAG_H2:
            case LXB_TAG_H3:
            case LXB_TAG_H4:
            case LXB_TAG_H5:
            case LXB_TAG_H6:
            case LXB_TAG_PRE:
            case LXB_TAG_BLOCKQUOTE:
            case LXB_TAG_HR:
            case LXB_TAG_FIGURE:
            case LXB_TAG_DIV:
            case LXB_TAG_MAIN:
            case LXB_TAG_ARTICLE:
            case LXB_TAG_SECTION:
            case LXB_TAG_UL:
            case LXB_TAG_OL:
            case LXB_TAG_DL:
            case LXB_TAG_TABLE:
            case LXB_TAG_ASIDE:
            case LXB_TAG_HEADER:
            case LXB_TAG_FOOTER:
            case LXB_TAG_NAV:
            case LXB_TAG_IMG:
                return true;
            default:
                return false;
        }
    }

    /** @brief 返回可拆分的正文根，短章或混有直接文本的章节整章渲染。 */
    Node* splitRoot(Node* body, uint32_t& spacing)
    {
        auto* root = html::flowRoot(body, true);
        size_t count = 0;
        for (auto* node = root->first_child; node; node = node->next)
        {
            /* 顶层裸文本与相邻元素共用一行，不能拆到不同控件。 */
            if (node->type == LXB_DOM_NODE_TYPE_TEXT)
            {
                const auto& text = lxb_dom_interface_character_data(node)->data;
                if (hasReadingText(node))
                {
                    return nullptr;
                }
                /* 不换行空格虽不单独渲染，仍按旧版规则计入全章进度。 */
                uint32_t length = 0;
                html::countText(text, length, spacing);
            }
            else if (node->type == LXB_DOM_NODE_TYPE_ELEMENT)
            {
                if (!canSplitAt(node))
                {
                    return nullptr;
                }
                ++count;
            }
        }
        if (count < 18)
        {
            return nullptr;
        }
        return root;
    }

    /** @brief 统计块内正文和图片，记录任意深度的链接目标。 */
    lexbor_action_t inspect(Node* node, void* context)
    {
        auto& section = *static_cast<Section*>(context);
        if (node->type == LXB_DOM_NODE_TYPE_TEXT)
        {
            html::countText(lxb_dom_interface_character_data(node)->data,
                            section.length, section.visible);
        }
        else if (node->type == LXB_DOM_NODE_TYPE_ELEMENT)
        {
            section.images += node->local_name == LXB_TAG_IMG;
            const auto id = attribute(node, "id");
            if (!id.empty())
            {
                writeField(section.anchors, id);
            }
        }
        return LEXBOR_ACTION_OK;
    }

    /** @brief 写入 Dart 可直接读取的索引，零长度字段表示锚点列表结束。 */
    void writeSection(std::string& out, const Section& section)
    {
        writeNumber(out, section.length);
        writeNumber(out, section.visible);
        writeNumber(out, section.images);
        writeNumber(out, section.blocks);
        out += section.anchors;
        writeNumber(out, 0);
        writeField(out, section.markup);
    }

    /** @brief 每组最多十二个顶层块，达到长度阈值后在当前元素闭合处截断。 */
    void writeParts(std::string& out, Node* body)
    {
        Section section;
        uint32_t spacing = 0;
        auto* root = splitRoot(body, spacing);
        if (!root)
        {
            /* 整章渲染时无需块间跳转，保留原文外围标签和正文中的直接文本。 */
            lxb_dom_node_simple_walk(body, inspect, &section);
            section.anchors.clear();
            section.blocks = 1;
            lxb_html_serialize_deep_cb(body, html::appendHtml, &section.markup);
            writeSection(out, section);
            return;
        }

        /* 只序列化完整的顶层元素，表格行和列表项始终跟随所属容器。 */
        section.visible = spacing;
        for (auto* node = root->first_child; node; node = node->next)
        {
            if (node->type != LXB_DOM_NODE_TYPE_ELEMENT)
            {
                continue;
            }
            inspect(node, &section);
            lxb_dom_node_simple_walk(node, inspect, &section);
            lxb_html_serialize_tree_cb(node, appendMarkup, &section);
            ++section.blocks;
            if (section.blocks >= 12 || section.units >= 4500)
            {
                writeSection(out, section);
                section = {};
            }
        }
        /* 最后一组可能不足十二段。 */
        if (section.blocks)
        {
            writeSection(out, section);
        }
    }
} // EPUB 专用清洗与分块

/**
 * @brief 复用一次 Lexbor 解析，直接生成 EPUB 阅读器可用的章节数据。
 * @param out P 标记后依次写入脚注、书签位置和正文块。
 * @param doc 当前 XHTML 文档。
 * @param baseDir 章节在压缩包中的目录。
 * @return 成功返回 true，缺少正文时返回 false。
 */
bool writeEpubSections(std::string& out, lxb_html_document_t* doc, const char* baseDir)
{
    auto* body = lxb_dom_interface_node(doc->body);
    if (!body)
    {
        return false;
    }
    std::vector<Node*> elements;
    lxb_dom_node_simple_walk(body, collect, &elements);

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
    const auto positions = markPositions(body);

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
    writeParts(out, body);
    return true;
}
