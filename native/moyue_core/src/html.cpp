#include "moyue_core.h"
#include "html_section.h"
#include "html_style.h"
#include <lexbor/dom/interfaces/character_data.h>
#include <lexbor/dom/interfaces/document_type.h>
#include <lexbor/dom/interfaces/element.h>
#include <lexbor/html/interfaces/document.h>

#include <cstdlib>
#include <cstring>
#include <string>

/* 仅在本文件内使用的 DOM 编码函数。 */
namespace
{
    /**
     * @brief 写入一个 UTF-8 字段，长度使用本机字节序的 32 位整数。
     * @param out 交给 Dart 的连续节点数据。
     * @param data 字段首地址，可包含零字节。
     * @param length 字段占用的字节数。
     */
    void writeString(std::string& out, const lxb_char_t* data, size_t length)
    {
        const uint32_t size = static_cast<uint32_t>(length);
        out.append(reinterpret_cast<const char*>(&size), sizeof(size));

        /* 布尔属性可以没有值，此时只写长度。 */
        if (size)
        {
            out.append(reinterpret_cast<const char*>(data), size);
        }
    }

    /**
     * @brief 输出元素的类型、标签名与全部属性。
     * @param out 节点数据，元素后面紧跟其子节点。
     * @param node Lexbor 元素节点。
     */
    void writeElement(std::string& out, lxb_dom_node_t* node)
    {
        auto* element = lxb_dom_interface_element(node);
        out.push_back(htmlElementKind(node));
        size_t length = 0;
        const auto* name = lxb_dom_element_qualified_name(element, &length);
        writeString(out, name, length);

        /* 按原文顺序写入属性名和值，空名称表示属性列表结束。 */
        for (auto* attr = element->first_attr; attr; attr = attr->next)
        {
            name = lxb_dom_attr_qualified_name(attr, &length);
            writeString(out, name, length);
            const auto* value = lxb_dom_attr_value(attr, &length);
            writeString(out, value, length);
        }
        writeString(out, nullptr, 0);
    }

    /**
     * @brief 深度优先遍历 DOM，沿父节点回退，避免深层嵌套占用调用栈。
     * @param out 节点数据，'/' 表示当前元素结束。
     * @param root 文档根节点。
     */
    void writeDocument(std::string& out, lxb_dom_node_t* root)
    {
        auto* node = root->first_child;
        while (node)
        {
            /* 文本和注释共用字符数据结构，文档类型保留外部标识。 */
            switch (node->type)
            {
                case LXB_DOM_NODE_TYPE_ELEMENT:
                    writeElement(out, node);
                    break;

                case LXB_DOM_NODE_TYPE_TEXT:
                case LXB_DOM_NODE_TYPE_COMMENT:
                {
                    const auto& text = lxb_dom_interface_character_data(node)->data;
                    /* 文本需要参与排版，注释只保留原始内容。 */
                    if (node->type == LXB_DOM_NODE_TYPE_TEXT)
                    {
                        out.push_back('T');
                    }
                    else
                    {
                        out.push_back('C');
                    }
                    writeString(out, text.data, text.length);
                    break;
                }

                case LXB_DOM_NODE_TYPE_DOCUMENT_TYPE:
                {
                    auto* type = lxb_dom_interface_document_type(node);
                    size_t length = 0;
                    const auto* name = lxb_dom_document_type_name(type, &length);
                    out.push_back('D');
                    writeString(out, name, length);
                    writeString(out, type->public_id.data, type->public_id.length);
                    writeString(out, type->system_id.data, type->system_id.length);
                    break;
                }
                default:
                    break;
            }

            /* 先处理子节点，再沿父链寻找下一个兄弟节点。 */
            if (node->first_child)
            {
                node = node->first_child;
                continue;
            }
            while (node != root)
            {
                if (node->type == LXB_DOM_NODE_TYPE_ELEMENT)
                {
                    out.push_back('/');
                }
                if (node->next)
                {
                    node = node->next;
                    break;
                }
                node = node->parent;
            }

            /* 回到文档根时，最后一个元素已经闭合。 */
            if (node == root)
            {
                break;
            }
        }
    }
} // 结束 DOM 编码辅助函数

/* 区分完整节点、样式来源与阅读器分块，共用 Lexbor 的文档生命周期。 */
enum class HtmlMode { Document, Styles, Sections };

/**
 * @brief 用 Lexbor 解析 UTF-8 文档，按 DOM 顺序输出节点与属性。
 * @param data 输入 HTML 或 XHTML，不要求以零结尾。
 * @param size 输入的字节数。
 * @param result 返回的节点数据，由 moyue_html_free 释放。
 * @param mode 指定需要返回的内容。
 * @param rules 普通 HTML 的样式声明，未处理样式时为空视图。
 * @param baseDir 提供章节目录时启用 EPUB 专用清洗。
 * @return 节点数据的字节数，解析失败返回 0。
 */
static size_t parseHtml(const uint8_t* data, size_t size, uint8_t** result,
                        HtmlMode mode, const char* baseDir = nullptr, std::string_view rules = {})
{
    auto* doc = lxb_html_document_create();
    if (!doc)
    {
        return 0;
    }

    /* 解析与遍历在一次 FFI 调用内完成，不向 Dart 暴露 Lexbor 指针。 */
    std::string out;
    if (lxb_html_document_parse(doc, data, size) == LXB_STATUS_OK)
    {
        if (mode == HtmlMode::Styles) // 只提取样式，避免为节点流分配正文大小的内存。
        {
            html::collectStyles(out, doc);
        }
        else
        {
            out.reserve(size);
            bool ready = false;
            if (baseDir) // EPUB 沿用专用章节排版。
            {
                ready = writeEpubSections(out, doc, baseDir);
            }
            else if (mode == HtmlMode::Sections)
            {
                ready = writeHtmlSections(out, doc, rules);
            }
            if (!ready) // 复杂布局直接复用这棵未修改的 DOM。
            {
                writeDocument(out, lxb_dom_interface_node(doc));
            }
        }
    }
    lxb_html_document_destroy(doc);

    /* 必须在释放 Lexbor 文档后仍可读取整段数据。 */
    if (out.empty())
    {
        return 0;
    }
    *result = static_cast<uint8_t*>(std::malloc(out.size()));
    if (!*result)
    {
        return 0;
    }
    std::memcpy(*result, out.data(), out.size());
    return out.size();
}

/** @brief 保持原有完整 DOM 接口供目录解析等调用方使用。 */
size_t moyue_html_parse(const uint8_t* data, size_t size, uint8_t** result)
{
    return parseHtml(data, size, result, HtmlMode::Document);
}

/** @brief 阅读器入口，优先输出可以逐块读取的正文。 */
size_t moyue_html_prepare(const uint8_t* data, size_t size, uint8_t epub, uint8_t** result)
{
    /* 旧版 EPUB 调用方只认识节点流和 R 分块，继续返回其可读取的节点流。 */
    if (epub)
    {
        return moyue_html_parse(data, size, result);
    }
    return parseHtml(data, size, result, HtmlMode::Sections);
}

/** @brief 只读取样式信息，不向 Dart 暴露 Lexbor 指针。 */
size_t moyue_html_styles(const uint8_t* data, size_t size, uint8_t** result)
{
    return parseHtml(data, size, result, HtmlMode::Styles);
}

/** @brief 将规则表作为只读视图传入，分块完成后由 Dart 释放输入。 */
size_t moyue_html_prepare_styled(const uint8_t* data, size_t size,
                                 const uint8_t* rules, size_t length, uint8_t** result)
{
    const std::string_view styles(reinterpret_cast<const char*>(rules), length);
    return parseHtml(data, size, result, HtmlMode::Sections, nullptr, styles);
}

/** @brief 使用书内目录解析插图，复用 HTML 文档的解析与内存管理。 */
size_t moyue_epub_prepare(const uint8_t* data, size_t size, const char* baseDir, uint8_t** result)
{
    return parseHtml(data, size, result, HtmlMode::Sections, baseDir);
}

/**
 * @brief 释放解析结果。
 * @param result moyue_html_parse 返回的数据。
 */
void moyue_html_free(uint8_t* result)
{
    std::free(result);
}
