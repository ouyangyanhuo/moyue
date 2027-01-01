#pragma once

#include <lexbor/dom/interfaces/node.h>
#include <lexbor/html/interface.h>
#include <string>
#include <string_view>

/* 节点类型与 Dart 端读取逻辑一一对应，B 用于 EPUB 段落定位。 */
char htmlElementKind(const lxb_dom_node_t* node);

/** 按阅读顺序写入分块索引和正文，复杂文档保留原 DOM 交给 Dart 处理。 */
bool writeHtmlSections(std::string& out, lxb_html_document_t* doc, std::string_view rules);

/** @brief 生成 EPUB 章节，不能安全拆分的正文按整章输出。 */
bool writeEpubSections(std::string& out, lxb_html_document_t* doc, const char* baseDir);

/* 两种阅读器共用的正文计数、容器识别和分块编码。 */
namespace html
{
    /** @brief 分别累计 UTF-16 总长度和阅读进度所用的非空白长度。 */
    void countText(const lexbor_str_t& text, uint32_t& length, uint32_t& visible);
    /** @brief 跳过不影响排版的外层容器。 */
    lxb_dom_node_t* flowRoot(lxb_dom_node_t* body, bool epub);
    /** @brief 读取元素的原始锚点。 */
    std::string elementId(lxb_dom_node_t* node);
    /** @brief 写入阅读器定位标记。 */
    void setId(lxb_dom_node_t* node, const std::string& id);
    /** @brief 写入与 Dart 一致的本机字节序整数。 */
    void writeNumber(std::string& out, uint32_t value);
    /** @brief 接收 Lexbor 序列化后的 HTML 片段。 */
    lxb_status_t appendHtml(const lxb_char_t* data, size_t size, void* context);
} // namespace html
