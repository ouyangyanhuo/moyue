#pragma once

#include <lexbor/dom/interfaces/node.h>
#include <lexbor/html/interface.h>
#include <string>
#include <string_view>

/* HTML 样式预处理。所有节点和字符串视图由当前解析任务持有。 */
namespace html
{
    /** @brief 按文档顺序提取样式表、样式链接及去重后的行内样式。 */
    void collectStyles(std::string& out, lxb_html_document_t* doc);

    /** @brief 标记依赖 Flutter 生成内容的特殊类名。 */
    bool specialClass(lxb_dom_node_t* node);

    /** @brief 将按优先级排列的样式声明应用到正文与子节点。 */
    bool applyStyles(lxb_dom_node_t* body, std::string_view rules);
} // namespace html
