#include "html_section.h"
#include "html_style.h"
#include <lexbor/dom/interfaces/character_data.h>
#include <lexbor/html/interfaces/document.h>
#include <lexbor/html/serialize.h>
#include <lexbor/ns/const.h>
#include <lexbor/tag/const.h>
#include <string_view>
#include <unordered_set>
#include <vector>

/**
 * @brief 标记阅读定位候选块，并保留 SVG 和数学公式的命名空间。
 * @param node 当前元素。清洗后按最终顺序分配定位编号。
 * @return B 为阅读块，E 为普通元素，S 为 SVG，M 为 MathML。
 */
char htmlElementKind(const lxb_dom_node_t* node)
{
    /* 外部命名空间中的同名元素不参与 HTML 段落分块。 */
    if (node->ns == LXB_NS_SVG)
    {
        return 'S';
    }
    if (node->ns == LXB_NS_MATH)
    {
        return 'M';
    }

    /* 对应阅读器支持的段落、标题、列表项、表格单元格与插图。 */
    switch (node->local_name)
    {
        case LXB_TAG_P:
        case LXB_TAG_H1:
        case LXB_TAG_H2:
        case LXB_TAG_H3:
        case LXB_TAG_H4:
        case LXB_TAG_H5:
        case LXB_TAG_H6:
        case LXB_TAG_LI:
        case LXB_TAG_DT:
        case LXB_TAG_DD:
        case LXB_TAG_BLOCKQUOTE:
        case LXB_TAG_PRE:
        case LXB_TAG_FIGCAPTION:
        case LXB_TAG_TD:
        case LXB_TAG_TH:
        case LXB_TAG_DIV:
        case LXB_TAG_SECTION:
        case LXB_TAG_ARTICLE:
        case LXB_TAG_IMG:
            return 'B';
        default:
            return 'E';
    }
}

/* HTML 与 EPUB 共用 Lexbor 的计数和编码规则。 */
namespace html
{
    /* 一个不可拆开的段落或标题。字符数按 Dart 的 UTF-16 码元计算。 */
    struct Paragraph
    {
        lxb_dom_node_t* node;
        std::string id;          /* 原锚点，用于恢复链接或书签。 */
        uint32_t length = 0;     /* 排版估高，包含空白。 */
        uint32_t visible = 0;    /* EPUB 进度，排除空白。 */
        uint32_t images = 0;     /* 段内插图数量。 */
        bool styled = false;     /* 行内样式已由 Dart 整理。 */
        bool plain = true;       /* 是否只包含可以独立排版的行内内容。 */
    };

    /**
     * @brief 按 UTF-8 首字节统计长度，非 BMP 字符在 Dart 中占两个码元。
     * @param text Lexbor 解码实体后的文本。
     * @param length 段落长度，包含空白。
     * @param visible 进度计数，与 Dart 的 _countNonWhitespace 一致。
     */
    void countText(const lexbor_str_t& text, uint32_t& length, uint32_t& visible)
    {
        /* 跳过续字节，避免把一个汉字计为三个字符。 */
        for (size_t i = 0; i < text.length; ++i)
        {
            const auto ch = text.data[i];
            if ((ch & 0xc0) == 0x80)
            {
                continue;
            }
            const uint32_t units = 1 + (ch >= 0xf0);
            length += units;

            /* ASCII 空白以及全角空格 U+3000 不计入阅读进度。 */
            if (ch <= 0x20 || (ch == 0xe3 && i + 2 < text.length && text.data[i + 1] == 0x80 &&
                               text.data[i + 2] == 0x80))
            {
                continue;
            }
            visible += units;
        }
    }

    /** @brief 限定普通排版属性，跨段样式、脚注和交互标记留给完整 DOM。 */
    bool plainAttributes(lxb_dom_node_t* node, bool top, bool styled)
    {
        /* 内嵌锚点需要独立定位，保留完整 DOM 处理其层级。 */
        for (auto* attr = lxb_dom_interface_element(node)->first_attr; attr; attr = attr->next)
        {
            switch (attr->node.local_name)
            {
                case LXB_DOM_ATTR_ID:
                    if (!top)
                    {
                        return false;
                    }
                    break;
                case LXB_DOM_ATTR_CLASS:
                    if (specialClass(node)) // 保留报告序号和清单标记。
                    {
                        return false;
                    }
                    break;
                case LXB_DOM_ATTR_STYLE:
                    if (!styled) // 尚未检查行内样式的布局影响。
                    {
                        return false;
                    }
                    break;
                case LXB_DOM_ATTR_HREF:
                case LXB_DOM_ATTR_SRC:
                case LXB_DOM_ATTR_ALT:
                case LXB_DOM_ATTR_TITLE:
                case LXB_DOM_ATTR_WIDTH:
                case LXB_DOM_ATTR_HEIGHT:
                case LXB_DOM_ATTR_DIR:
                    break;
                default:
                {
                    /* Lexbor 的固定属性表未列出 lang，按属性名识别。 */
                    size_t length = 0;
                    const auto* name = lxb_dom_attr_qualified_name(attr, &length);
                    if (std::string_view(reinterpret_cast<const char*>(name), length) != "lang")
                    {
                        return false;
                    }
                }
            }
        }
        return true;
    }

    /** @brief 顺序收集段内文字及插图。遇到需要独立清洗的元素便停止。 */
    lexbor_action_t inspectInline(lxb_dom_node_t* node, void* context)
    {
        auto& part = *static_cast<Paragraph*>(context);
        if (node->type == LXB_DOM_NODE_TYPE_TEXT)
        {
            countText(lxb_dom_interface_character_data(node)->data, part.length, part.visible);
            return LEXBOR_ACTION_OK;
        }

        /* 仅处理不会改变外层块边界的行内标签。 */
        switch (node->local_name)
        {
            case LXB_TAG_IMG:
                ++part.images;
                break;
            case LXB_TAG_A:
            case LXB_TAG_B:
            case LXB_TAG_BR:
            case LXB_TAG_CODE:
            case LXB_TAG_EM:
            case LXB_TAG_I:
            case LXB_TAG_SPAN:
            case LXB_TAG_STRONG:
            case LXB_TAG_SUB:
            case LXB_TAG_SUP:
            case LXB_TAG_U:
                break;
            default:
                part.plain = false;
                return LEXBOR_ACTION_STOP;
        }
        if (!plainAttributes(node, false, part.styled))
        {
            part.plain = false;
            return LEXBOR_ACTION_STOP;
        }
        return LEXBOR_ACTION_OK;
    }

    /** @brief 读取原锚点，复制后可安全修改 Lexbor 的 id 属性。 */
    std::string elementId(lxb_dom_node_t* node)
    {
        size_t length = 0;
        const auto* id = lxb_dom_element_id(lxb_dom_interface_element(node), &length);
        if (!length)
        {
            return {};
        }
        return std::string(reinterpret_cast<const char*>(id), length);
    }

    /** @brief 写入标题导航或 EPUB 书签使用的定位标记。 */
    void setId(lxb_dom_node_t* node, const std::string& id)
    {
        lxb_dom_element_set_attribute(lxb_dom_interface_element(node),
            reinterpret_cast<const lxb_char_t*>("id"), 2,
            reinterpret_cast<const lxb_char_t*>(id.data()), id.size());
    }

    /** @brief 写入与 Dart ByteData 对应的本机字节序整数。 */
    void writeNumber(std::string& out, uint32_t value)
    {
        out.append(reinterpret_cast<const char*>(&value), sizeof(value));
    }

    /** @brief 接收 Lexbor 已转义的标签、属性和正文，不手写 HTML 转义规则。 */
    lxb_status_t appendHtml(const lxb_char_t* data, size_t size, void* context)
    {
        static_cast<std::string*>(context)->append(reinterpret_cast<const char*>(data), size);
        return LXB_STATUS_OK;
    }

    /** @brief 保留原标题链接，并为阅读器目录生成连续编号。 */
    void markParagraph(const Paragraph& part, unsigned& nextId, std::string& anchors)
    {
        auto* node = part.node;
        auto id = part.id;
        if (!id.empty())
        {
            writeNumber(anchors, id.size());
            anchors += id;
        }
        if (node->local_name != LXB_TAG_P)
        {
            /* 原标题 id 下移到首个 span，使站内链接和生成的目录同时有效。 */
            if (!id.empty())
            {
                auto* span = lxb_dom_document_create_element(node->owner_document,
                    reinterpret_cast<const lxb_char_t*>("span"), 4, nullptr);
                setId(lxb_dom_interface_node(span), id);
                if (node->first_child)
                {
                    lxb_dom_node_insert_before(node->first_child, lxb_dom_interface_node(span));
                }
                else
                {
                    lxb_dom_node_insert_child(node, lxb_dom_interface_node(span));
                }
            }
            id = "moyue-heading-" + std::to_string(nextId++);
            setId(node, id);
            writeNumber(anchors, id.size());
            anchors += id;
        }
    }

    /** @brief 寻找单一正文容器，HTML 分块时会补回容器及其属性。 */
    lxb_dom_node_t* flowRoot(lxb_dom_node_t* body, bool epub)
    {
        /* EPUB 章节允许多层无属性容器，普通 HTML 只展开一层。 */
        auto* root = body;
        while (true)
        {
            lxb_dom_node_t* child = nullptr;
            for (auto* node = root->first_child; node; node = node->next)
            {
                /* 容器前后的换行不改变正文结构。 */
                if (node->type == LXB_DOM_NODE_TYPE_TEXT)
                {
                    const auto& text = lxb_dom_interface_character_data(node)->data;
                    std::string_view value(reinterpret_cast<const char*>(text.data), text.length);
                    if (value.find_first_not_of(" \r\n\t\f") != std::string_view::npos)
                    {
                        return root;
                    }
                    continue;
                }
                /* 注释不影响 EPUB 的正文层级。 */
                if (epub && node->type == LXB_DOM_NODE_TYPE_COMMENT)
                {
                    continue;
                }
                const auto tag = node->local_name;
                const bool container = tag == LXB_TAG_MAIN || tag == LXB_TAG_ARTICLE ||
                                       tag == LXB_TAG_DIV || (epub && tag == LXB_TAG_SECTION);
                if (child || !container || (epub && lxb_dom_interface_element(node)->first_attr))
                {
                    return root;
                }
                child = node;
            }
            if (!child || !epub)
            {
                if (child)
                {
                    return child;
                }
                return root;
            }
            root = child;
        }
    }
} // namespace html

/**
 * @brief 先检查全文能否独立分块，通过后再写入定位标记，避免改变复杂文档。
 * @param out 分块数据。每块依次存储长度、可见字符数、图片数、段数、锚点和正文。
 * @param doc 已解析的 Lexbor 文档。
 * @param rules 已整理的样式表，默认构造的视图表示未做样式预处理。
 * @return 成功写入分块返回 true，否则由调用方输出原始节点流。
 */
bool writeHtmlSections(std::string& out, lxb_html_document_t* doc, std::string_view rules)
{
    using namespace html;
    auto* body = lxb_dom_interface_node(doc->body);
    const bool styled = rules.data() != nullptr;
    /* 外层 id 会在每个块重复，保留完整文档处理该类锚点。 */
    if (!body || !plainAttributes(body, false, styled))
    {
        return false;
    }

    /* 脚本和未解析的样式交给完整文档处理。 */
    if (doc->head)
    {
        for (auto* node = lxb_dom_interface_node(doc->head)->first_child; node; node = node->next)
        {
            const auto tag = node->local_name;
            if (tag == LXB_TAG_SCRIPT || (!styled && (tag == LXB_TAG_STYLE || tag == LXB_TAG_LINK)))
            {
                return false;
            }
        }
    }

    auto* root = flowRoot(body, false);
    if (root != body && !plainAttributes(root, false, styled))
    {
        return false;
    }
    std::vector<Paragraph> parts;
    std::unordered_set<std::string> ids;
    /* 直接文本、表格、脚注和复杂容器需要由 Dart 保留整体布局。 */
    for (auto* node = root->first_child; node; node = node->next)
    {
        Paragraph part{node, {}};
        part.styled = styled;
        if (node->type == LXB_DOM_NODE_TYPE_TEXT)
        {
            countText(lxb_dom_interface_character_data(node)->data, part.length, part.visible);
            if (part.visible)
            {
                return false;
            }
            continue;
        }
        const auto tag = node->local_name;
        if (tag != LXB_TAG_P && (tag < LXB_TAG_H1 || tag > LXB_TAG_H6))
        {
            return false;
        }
        if (!plainAttributes(node, true, styled))
        {
            return false;
        }
        lxb_dom_node_simple_walk(node, inspectInline, &part);
        if (!part.plain)
        {
            return false;
        }
        part.id = elementId(node);
        const auto& id = part.id;
        if (id == "progress" || id == "authorSlider" || id.find("moyue-") == 0 ||
            (!id.empty() && !ids.insert(id).second))
        {
            return false;
        }
        parts.push_back(std::move(part));
    }

    /* 与原阅读器保持相同的长文门槛。 */
    if (parts.size() < 36)
    {
        return false;
    }

    /* 确认整篇可以拆分后才修改节点，完整 DOM 路径始终读取原文。 */
    if (!rules.empty() && !applyStyles(body, rules))
    {
        return false;
    }

    std::string prefix;
    std::string suffix;
    if (lxb_dom_interface_element(body)->first_attr) // H 格式保留正文继承样式。
    {
        out.push_back('H');
        prefix = "<html>";
        lxb_html_serialize_cb(body, appendHtml, &prefix);
        suffix = "</body></html>";
    }
    else // R 格式只需正文片段。
    {
        out.push_back('R');
    }
    if (root != body) // 每块复用同一份容器起止标签。
    {
        lxb_html_serialize_cb(root, appendHtml, &prefix);
        size_t size = 0;
        const auto* tag = lxb_dom_element_qualified_name(lxb_dom_interface_element(root), &size);
        suffix.insert(0, "</" + std::string(reinterpret_cast<const char*>(tag), size) + ">");
    }
    unsigned nextId = 0;
    size_t start = 0;
    while (start < parts.size())
    {
        uint32_t length = 0, visible = 0, images = 0;
        size_t end = start;
        std::string markup = prefix;
        std::string anchors;

        /* 每组最多十二段。独立 HTML 的标题单独成块，便于目录跳转。 */
        do
        {
            const auto& part = parts[end++];
            auto* node = part.node;
            markParagraph(part, nextId, anchors);
            lxb_html_serialize_tree_cb(node, appendHtml, &markup);
            length += part.length;
            visible += part.visible;
            images += part.images;
            if (node->local_name != LXB_TAG_P ||
                (end < parts.size() && parts[end].node->local_name != LXB_TAG_P))
            {
                break;
            }
        } while (end < parts.size() && end - start < 12 && length < 4500);

        markup += suffix;

        /* 锚点用零长度结束，正文按字节数跳过，Dart 首屏只解码所需块。 */
        writeNumber(out, length);
        writeNumber(out, visible);
        writeNumber(out, images);
        writeNumber(out, end - start);
        out += anchors;
        writeNumber(out, 0);
        writeNumber(out, markup.size());
        out += markup;
        start = end;
    }
    return true;
}
