#include "html_section.h"
#include <lexbor/ns/const.h>
#include <lexbor/tag/const.h>

/**
 * @brief 标记阅读定位候选块，并保留 SVG 和数学公式的命名空间。
 * @param node 当前元素。脚注和样式清洗后，由 Dart 按最终顺序分配定位编号。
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
