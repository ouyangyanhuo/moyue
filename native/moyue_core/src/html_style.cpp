#include "html_style.h"
#include <lexbor/dom/interfaces/character_data.h>
#include <lexbor/html/interfaces/document.h>
#include <unordered_map>
#include <unordered_set>
#include <vector>

/* 规则与节点只在本次 Lexbor 解析期间使用，字符串视图不跨越 FFI 调用。 */
namespace
{
    using View = std::string_view;
    constexpr View spaces = " \t\n\f\r";

    /** @brief 读取 Lexbor 的属性值视图，遍历正文时避免反复查找属性名。 */
    View valueOf(lxb_dom_attr_t* attr)
    {
        if (!attr || !attr->value) // 无值属性不参与样式匹配。
        {
            return {};
        }
        return View(reinterpret_cast<const char*>(attr->value->data), attr->value->length);
    }

    /** @brief 按 Lexbor 内置编号取得行内样式。 */
    View inlineStyle(lxb_dom_node_t* node)
    {
        return valueOf(lxb_dom_element_attr_by_id(lxb_dom_interface_element(node), LXB_DOM_ATTR_STYLE));
    }

    /** @brief 取出下一个完整单词，用于 class 与 rel 的空白分隔列表。 */
    View nextWord(View& text)
    {
        const auto start = text.find_first_not_of(spaces);
        if (start == View::npos) // 跳过末尾空白。
        {
            return {};
        }
        text.remove_prefix(start);
        const auto word = text.substr(0, text.find_first_of(spaces));
        text.remove_prefix(word.size());
        return word;
    }

    /** @brief 按完整单词匹配，避免把 stage-title 误认为 stage。 */
    bool containsWord(View list, View expected)
    {
        for (auto word = nextWord(list); !word.empty(); word = nextWord(list))
        {
            if (word == expected)
            {
                return true;
            }
        }
        return false;
    }

    /* 样式表按文档顺序保存，重复的行内样式只需 Dart 解析一次。 */
    struct Sources
    {
        std::string& output;
        std::unordered_set<View> inlineStyles;
    };

    /**
     * @brief 收集内嵌样式 S、本地样式候选链接 L 和行内样式 I。
     * @param context 本次文档的样式来源，字段以零字节分隔。
     */
    lexbor_action_t collect(lxb_dom_node_t* node, void* context)
    {
        if (node->type != LXB_DOM_NODE_TYPE_ELEMENT) // 跳过普通文本和注释。
        {
            return LEXBOR_ACTION_OK;
        }
        auto& sources = *static_cast<Sources*>(context);
        auto& out = sources.output;
        if (node->local_name == LXB_TAG_STYLE)
        {
            out += 'S';
            /* style 的内容按原始文本读取，保留规则顺序。 */
            for (auto* child = node->first_child; child; child = child->next)
            {
                if (child->type == LXB_DOM_NODE_TYPE_TEXT)
                {
                    const auto& text = lxb_dom_interface_character_data(child)->data;
                    out.append(reinterpret_cast<const char*>(text.data), text.length);
                }
            }
            out += '\0';
        }
        else if (node->local_name == LXB_TAG_LINK)
        {
            /* 只收集样式表，忽略图标、预加载和其他链接。 */
            auto* element = lxb_dom_interface_element(node);
            const auto* rel = reinterpret_cast<const lxb_char_t*>("rel");
            if (containsWord(valueOf(lxb_dom_element_attr_by_name(element, rel, 3)), "stylesheet"))
            {
                out += 'L';
                out += valueOf(lxb_dom_element_attr_by_id(element, LXB_DOM_ATTR_HREF));
                out += '\0';
            }
        }

        const auto style = inlineStyle(node);
        if (!style.empty() && sources.inlineStyles.insert(style).second)
        {
            out += 'I';
            out += style;
            out += '\0';
        }
        return LEXBOR_ACTION_OK;
    }

    /* Dart 已按优先级从低到高排列声明，后出现的声明覆盖同名属性。 */
    struct Declaration
    {
        View classes;       /* 首个索引键之后还需匹配的 .class 列表。 */
        View property;      /* CSS 属性名。 */
        View value;         /* 变量和视口单位处理后的值。 */
        size_t order;       /* 声明在规则表中的顺序。 */
    };

    using Index = std::unordered_map<View, std::vector<Declaration>>;

    /** @brief 检查 p.a.b 等组合选择器的剩余类名。 */
    bool matches(View classes, View remaining)
    {
        while (!remaining.empty()) // 每轮去掉一个前导点和类名。
        {
            remaining.remove_prefix(1);
            const auto name = remaining.substr(0, remaining.find('.'));
            if (!containsWord(classes, name))
            {
                return false;
            }
            remaining.remove_prefix(name.size());
        }
        return true;
    }

    /** @brief 查找当前元素命中的样式，原始 id 必须在生成目录锚点前使用。 */
    lexbor_action_t styleElement(lxb_dom_node_t* node, void* context)
    {
        if (node->type != LXB_DOM_NODE_TYPE_ELEMENT)
        {
            return LEXBOR_ACTION_OK;
        }
        const auto& index = *static_cast<Index*>(context);
        const auto classes = valueOf(lxb_dom_interface_element(node)->attr_class);
        std::vector<const Declaration*> selected;

        /* 只检查当前节点命中的索引项，同一属性仅保留优先级最高的值。 */
        auto merge = [&](View key)
        {
            const auto found = index.find(key);
            if (found == index.end())
            {
                return;
            }
            for (const auto& rule : found->second)
            {
                if (!matches(classes, rule.classes))
                {
                    continue;
                }
                auto it = selected.begin();
                while (it != selected.end() && (*it)->property != rule.property)
                {
                    ++it;
                }
                if (it == selected.end()) // 首次遇到该属性。
                {
                    selected.push_back(&rule);
                }
                else if ((*it)->order < rule.order) // 更高优先级覆盖旧声明。
                {
                    *it = &rule;
                }
            }
        };

        size_t length = 0;
        const auto* tag = lxb_dom_element_qualified_name(lxb_dom_interface_element(node), &length);
        merge("*");
        merge(View(reinterpret_cast<const char*>(tag), length));
        auto words = classes;
        for (auto name = nextWord(words); !name.empty(); name = nextWord(words))
        {
            merge(std::string(".").append(name));
        }
        if (const auto id = valueOf(lxb_dom_interface_element(node)->attr_id); !id.empty())
        {
            merge(std::string("#").append(id));
        }
        if (const auto style = inlineStyle(node); !style.empty())
        {
            merge(std::string("@").append(style));
        }
        if (selected.empty()) // 未命中时保留原节点。
        {
            return LEXBOR_ACTION_OK;
        }

        std::string css;
        for (const auto* rule : selected) // 写回 Flutter 可以直接读取的行内样式。
        {
            if (!css.empty())
            {
                css += ';';
            }
            css += rule->property;
            css += ':';
            css += rule->value;
        }
        lxb_dom_element_set_attribute(lxb_dom_interface_element(node),
            reinterpret_cast<const lxb_char_t*>("style"), 5,
            reinterpret_cast<const lxb_char_t*>(css.data()), css.size());
        return LEXBOR_ACTION_OK;
    }
} // 结束样式索引与节点匹配的内部实现

/* 独立 HTML 阅读器使用的样式处理入口。 */
namespace html
{
    /** @brief 只向 Dart 返回样式来源，不传输整棵 DOM。 */
    void collectStyles(std::string& out, lxb_html_document_t* doc)
    {
        Sources sources{out, {}};
        lxb_dom_node_simple_walk(lxb_dom_interface_node(doc), collect, &sources);
    }

    /** @brief 需要 Flutter 生成附加内容的类名不能直接序列化。 */
    bool specialClass(lxb_dom_node_t* node)
    {
        const auto classes = valueOf(lxb_dom_interface_element(node)->attr_class);
        return containsWord(classes, "stage") || containsWord(classes, "checklist");
    }

    /**
     * @brief 构建选择器索引并逐节点合并样式。
     * @param body 正文根元素，根节点自身的样式也影响每个分块。
     * @param rules 以零字节分隔的选择器、属性名、属性值三元组。
     * @return 规则已应用返回 true，字段不完整时保留原 DOM。
     */
    bool applyStyles(lxb_dom_node_t* body, View rules)
    {
        Index index;
        /* 按字段顺序读取 Dart 传入的连续 UTF-8 字节。 */
        auto field = [&]()
        {
            const auto end = rules.find('\0');
            if (end == View::npos) // FFI 字段不完整，保留未修改的原文档。
            {
                return View{};
            }
            const auto value = rules.substr(0, end);
            rules.remove_prefix(end + 1);
            return value;
        };
        size_t order = 0;
        while (!rules.empty())
        {
            const auto selector = field();
            const auto property = field();
            const auto value = field();
            if (selector.empty() || property.empty() || !value.data())
            {
                return false;
            }
            auto key = selector;
            if (selector.front() != '@') // 行内样式使用完整原文作为键。
            {
                key = selector.substr(0, selector.find('.', 1));
            }
            index[key].push_back({selector.substr(key.size()), property, value, order++});
        }
        styleElement(body, &index);
        lxb_dom_node_simple_walk(body, styleElement, &index);
        return true;
    }
} // namespace html
