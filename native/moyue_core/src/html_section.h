#pragma once

#include <lexbor/dom/interfaces/node.h>

/* 节点类型与 Dart 端读取逻辑一一对应，B 用于 EPUB 段落定位。 */
char htmlElementKind(const lxb_dom_node_t* node);
