#pragma once

#include <lexbor/dom/interfaces/node.h>
#include <lexbor/html/interface.h>
#include <string>

/* 节点类型与 Dart 端读取逻辑一一对应，B 用于 EPUB 段落定位。 */
char htmlElementKind(const lxb_dom_node_t* node);

/** 按阅读顺序写入分块索引和正文，复杂文档保留原 DOM 交给 Dart 处理。 */
bool writeHtmlSections(std::string& out, lxb_html_document_t* doc, bool epub);
