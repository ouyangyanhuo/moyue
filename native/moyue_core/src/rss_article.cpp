#include "moyue_core.h"
#include "html_section.h"
#include <lexbor/dom/interfaces/character_data.h>
#include <lexbor/dom/interfaces/element.h>
#include <lexbor/html/interfaces/document.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <iterator>
#include <string_view>
#include <vector>

/* RSS 专用的选区和分块规则，普通 HTML、EPUB 不经过这里。 */
namespace
{
    using Node = lxb_dom_node_t;
    using View = std::string_view;

    /** @brief 借用 Lexbor 的属性值，生命周期截止到文档销毁。 */
    View attr(Node* node, View key)
    {
        size_t size = 0;
        const auto* value = lxb_dom_element_get_attribute(lxb_dom_interface_element(node),
            reinterpret_cast<const lxb_char_t*>(key.data()), key.size(), &size);
        if (!value) // 属性不存在
        {
            return {};
        }
        return {reinterpret_cast<const char*>(value), size};
    }

    /** @brief 只转换标签属性中的 ASCII 大写字母，保留正文原样。 */
    std::string lower(View value)
    {
        std::string result(value);
        for (char& c : result) // 非 ASCII 字节不参与转换
        {
            if (c >= 'A' && c <= 'Z')
            {
                c += 'a' - 'A';
            }
        }
        return result;
    }

    /** @brief 按完整 CSS 类名匹配，避免把 line-number 当作 line。 */
    bool hasClass(View classes, View name)
    {
        constexpr View spaces = " \t\r\n\f";
        size_t start = classes.find_first_not_of(spaces);
        while (start != View::npos) // 逐个比较空白分隔的类名
        {
            const size_t end = classes.find_first_of(spaces, start);
            if (classes.substr(start, end - start) == name)
            {
                return true;
            }
            start = classes.find_first_not_of(spaces, end);
        }
        return false;
    }

    /** @brief 判断标记中是否含有任一关键词。 */
    bool containsAny(View value, std::initializer_list<View> words)
    {
        for (View word : words) // 命中一个即可确定分类
        {
            if (value.find(word) != View::npos)
            {
                return true;
            }
        }
        return false;
    }

    /**
     * @brief 读取原始元数据，不受后续正文筛选的影响。
     * @param node 标题或署名元素。
     * @return 元素文本的独立副本。
     */
    std::string content(Node* node)
    {
        size_t length = 0;
        auto* text = lxb_dom_node_text_content(node, &length);
        if (!text) // 空元素没有文本
        {
            return {};
        }
        std::string result(reinterpret_cast<const char*>(text), length);
        lxb_dom_document_destroy_text(node->owner_document, text);
        return result;
    }

    /* 每个元素仅保存一个区间。子树范围为 [当前下标, end)，避免递归和反复查询 DOM。 */
    struct Item
    {
        Node* node;               /* Lexbor 原节点 */
        size_t parent;            /* 根节点的父下标指向自身 */
        size_t end = 0;           /* 子树之后的第一个下标 */
        View tag;                 /* 文本节点的标签为空 */
        View text;                /* 原文或公式源 */
        size_t length = 0;        /* 折叠空白后的 UTF-16 长度 */
        size_t links = 0;         /* 链接文本长度 */
        int punctuation = 0;      /* 中英文标点数量 */
        int paragraphs = 0;       /* 后代段落数 */
        int weight = 0;           /* 标签、类名和 ID 的初始分 */
        double points = 0;        /* 子段落贡献的分数 */
        bool semantic = false;    /* 是否为正文候选容器 */
        bool negative = false;    /* 疑似导航、评论、广告等 */
        bool skip = false;        /* 整棵子树不参与输出 */
        bool insideArticle = false; /* 保留文章内的页眉 */
        bool nested = false;      /* 已有独立段落，避免重复计分 */
        bool hasFormula = false;  /* 行内代码包含公式时需要继续读取子节点 */
        bool hasMedia = false;    /* 图片和独立公式会拆分所在段落 */
        bool formula = false;     /* 用 TeX 替代网页渲染层 */
        bool display = false;     /* 独立公式或行内公式 */
        View annotation;          /* 后代 MathML 中的 TeX 注解 */
        View altMath;             /* MathML 的备用文本 */

        /** @brief 计算链接文本占比，空节点不扣分。 */
        double density() const
        {
            if (!length)
            {
                return 0;
            }
            return static_cast<double>(links) / length;
        }
    };

    /** @brief 按 Dart 字符串的 UTF-16 单位计数，连续空白只计一次。 */
    void countText(Item& item)
    {
        bool space = false;
        for (size_t i = 0; i < item.text.size(); ++i) // 续字节不单独计数
        {
            const unsigned char c = item.text[i];
            if ((c & 0xc0) == 0x80)
            {
                continue;
            }
            if (c <= ' ') // 延迟计入空白，忽略首尾缩进
            {
                space = item.length > 0;
                continue;
            }
            item.length += 1 + space + (c >= 0xf0);
            space = false;
            if (View(",.!?;:").find(c) != View::npos ||
                (c >= 0xe0 && View(u8"，。；！？、").find(item.text.substr(i, 3)) != View::npos))
            {
                ++item.punctuation;
            }
        }
    }

    /** @brief 识别隐藏元素及不应参与阅读的页面组件。 */
    bool hidden(Node* node, View tag)
    {
        static constexpr View ignored[] = {
            "script", "style", "noscript", "iframe", "svg", "canvas", "nav", "footer",
            "aside", "form", "button", "input", "select", "textarea", "dialog", "template",
            "object", "embed", "audio", "video", "source", "track"
        };
        if (std::find(std::begin(ignored), std::end(ignored), tag) != std::end(ignored) ||
            lxb_dom_element_has_attribute(lxb_dom_interface_element(node),
                reinterpret_cast<const lxb_char_t*>("hidden"), 6) ||
            lower(attr(node, "aria-hidden")) == "true")
        {
            return true;
        }
        auto style = lower(attr(node, "style"));
        style.erase(std::remove(style.begin(), style.end(), ' '), style.end());
        return containsAny(style, {"display:none", "visibility:hidden"});
    }

    /** @brief 计算容器初始权重，长正文的负面标记留到统计完成后再判断。 */
    void classify(Item& item)
    {
        Node* node = item.node;
        const View tag = item.tag;
        const View id = attr(node, "id");
        const View cls = attr(node, "class");
        const auto role = lower(attr(node, "role"));
        const bool main = tag == "article" || tag == "main";
        if (!main && (role == "navigation" || role == "banner" || role == "complementary" ||
                      role == "contentinfo" || role == "search"))
        {
            item.skip = true;
            return;
        }
        item.semantic = main || role == "main" || id == "js_content" ||
            attr(node, "itemprop") == "articleBody" || hasClass(cls, "rich_media_content") ||
            hasClass(cls, "article-content") || hasClass(cls, "post-content") ||
            hasClass(cls, "entry-content") || hasClass(cls, "markdown-body") ||
            hasClass(cls, "article-body") || hasClass(cls, "post-body");

        /* 先按标签赋分，再叠加网站自己的命名线索。 */
        if (main) item.weight = 25;
        else if (tag == "section") item.weight = 8;
        else if (tag == "div") item.weight = 5;
        else if (tag == "td") item.weight = 2;

        if (cls.empty() && id.empty()) // 无标记时省去关键词匹配
        {
            return;
        }
        const auto marker = lower(cls) + " " + lower(id);
        const bool positive = containsAny(marker, {
            "article", "body", "content", "entry", "h-entry", "main", "page",
            "post", "text", "blog", "story", "markdown", "prose"
        });
        const bool negative = containsAny(marker, {
            "combx", "comment", "community", "disqus", "extra", "foot", "header", "menu",
            "remark", "rss", "shoutbox", "sidebar", "sponsor", "ad-break", "agegate",
            "pagination", "pager", "popup", "modal", "cookie", "gdpr", "consent", "share",
            "social", "related", "recommend", "breadcrumb", "toolbar", "navbar", "topbar",
            "bottombar", "copyright", "subscribe", "newsletter", "promo", "banner", "widget",
            "advert", "ad_", "ads_", "ad-", "ads-", "login", "signup", "paywall", "toc",
            "table-of-contents"
        });
        item.weight += 20 * positive - 25 * negative;
        item.negative = negative && !positive && !main;
    }

    /* 同一字段有多个来源时，按网页元数据、正文标记、页面标题的顺序取值。 */
    struct Metadata
    {
        std::string title;       /* 网页标题 */
        std::string author;      /* 署名 */
        int titleRank = 6;       /* 数值越小，标题来源越优先，6 表示未找到 */
        int authorRank = 6;      /* 作者优先级与标题独立 */

        /** @brief 在清除页眉等噪声前读取标题与署名。 */
        void read(Node* node, View tag)
        {
            int titlePriority = 6;
            int authorPriority = 6;
            if (tag == "meta") // 社交分享标题及作者
            {
                const View name = attr(node, "name");
                const View property = attr(node, "property");
                if (property == "og:title") titlePriority = 1;
                else if (name == "twitter:title") titlePriority = 2;
                else if (name == "title") titlePriority = 3;
                if (name == "author") authorPriority = 1;
                else if (property == "article:author") authorPriority = 2;
                else if (name == "twitter:creator") authorPriority = 3;
            }
            else // 正文内的标题和署名
            {
                if (tag == "h1") titlePriority = 4;
                else if (tag == "title") titlePriority = 5;
                if (attr(node, "rel") == "author") authorPriority = 4;
                else if (attr(node, "itemprop") == "author") authorPriority = 5;
            }
            if (titlePriority >= titleRank && authorPriority >= authorRank) // 已有优先级更高的来源
            {
                return;
            }
            std::string value(attr(node, "content"));
            if (value.empty())
            {
                value = content(node);
            }
            Item field{};
            field.text = value;
            countText(field);
            if (field.length && titlePriority < titleRank && (titlePriority != 4 || field.length >= 4))
            {
                title = value;
                titleRank = titlePriority;
            }
            if (field.length && authorPriority < authorRank && field.length <= 60)
            {
                author = value;
                authorRank = authorPriority;
            }
        }
    };

    /** @brief 识别 MathJax 公式脚本，普通脚本直接跳过。 */
    bool mathScript(Node* node)
    {
        const auto type = lower(attr(node, "type"));
        return type.find("math/tex") == 0 || type.find("math/latex") == 0 ||
               type.find("math/asciimath") == 0;
    }

    /** @brief 按文档顺序记录元素与文本，回退到父节点时确定子树边界。 */
    std::vector<Item> indexTree(Node* root, bool fragment, Metadata& meta)
    {
        std::vector<Item> items(1);
        items[0].node = root;
        size_t parent = 0;
        auto* node = root->first_child;
        while (node) // 不使用递归，避免深层网页耗尽调用栈
        {
            Item item{};
            item.node = node;
            item.parent = parent;
            const bool element = node->type == LXB_DOM_NODE_TYPE_ELEMENT;
            if (element)
            {
                size_t length = 0;
                auto* name = lxb_dom_element_local_name(lxb_dom_interface_element(node), &length);
                item.tag = View(reinterpret_cast<const char*>(name), length);
                item.insideArticle = items[parent].insideArticle || item.tag == "article";
                const bool hasAttributes = lxb_dom_element_has_attributes(lxb_dom_interface_element(node));
                /* 已选定的片段沿用订阅标题和作者。 */
                if (!fragment && (hasAttributes || item.tag == "h1" || item.tag == "title"))
                {
                    meta.read(node, item.tag);
                }
                if (item.tag != "script" || !mathScript(node)) // 公式脚本参与正文提取
                {
                    item.skip = hidden(node, item.tag) ||
                        (!fragment && item.tag == "header" && !item.insideArticle);
                    if (!item.skip && item.tag != "body") // 正文根节点不受页面类名影响
                    {
                        classify(item);
                    }
                }
                /* 只移除后面紧跟公式源的 MathJax 预览。 */
                if (containsAny(attr(node, "class"), {"MathJax", "MJX"}))
                {
                    int remaining = 2;
                    for (auto* next = node->next; next && remaining; next = next->next)
                    {
                        if (next->type != LXB_DOM_NODE_TYPE_ELEMENT) continue;
                        --remaining;
                        if (next->local_name == LXB_TAG_SCRIPT && mathScript(next))
                        {
                            item.skip = true;
                            break;
                        }
                    }
                }
            }
            else if (node->type == LXB_DOM_NODE_TYPE_TEXT)
            {
                const auto& data = lxb_dom_interface_character_data(node)->data;
                item.text = View(reinterpret_cast<const char*>(data.data), data.length);
                countText(item);
            }
            else // 注释和文档声明不参与评分
            {
                item.skip = true;
            }
            items.push_back(item);
            parent = items.size() - 1;
            if (!item.skip && node->first_child) // 剪掉整棵不可见子树
            {
                node = node->first_child;
                continue;
            }
            while (node != root) // 当前节点结束，寻找下一兄弟节点
            {
                items[parent].end = items.size();
                parent = items[parent].parent;
                if (node->next) break;
                node = node->parent;
            }
            if (node == root) break;
            node = node->next;
        }
        items[0].end = items.size();
        return items;
    }

    /**
     * @brief 从内向外提取 TeX，保留一份公式并跳过同一公式的 HTML 和图片副本。
     * @param item 已经收集子节点注解的当前元素。
     * @param parent 接收 TeX 注解的上级容器。
     */
    void readFormula(Item& item, Item& parent)
    {
        Node* node = item.node;
        const View tag = item.tag;
        const View cls = attr(node, "class");
        const auto display = attr(node, "display");
        View tex = attr(node, "data-tex");
        if (tex.empty()) tex = attr(node, "data-latex");
        if (tex.empty()) tex = attr(node, "data-formula");
        if (tag == "annotation" && containsAny(lower(attr(node, "encoding")), {"tex"}))
        {
            item.annotation = item.text;
        }
        if (tag == "math") // MathML 的 alttext 可供外层 KaTeX 使用
        {
            item.altMath = attr(node, "alttext");
        }
        if (tag == "script" || !attr(node, "data-moyue-math-block").empty() ||
            !attr(node, "data-moyue-math-inline").empty())
        {
            tex = item.text;
            item.display = !attr(node, "data-moyue-math-block").empty() ||
                containsAny(lower(attr(node, "type")), {"mode=display"});
        }
        else if (tag == "math" || tag == "mjx-container" || hasClass(cls, "katex") ||
                 hasClass(cls, "katex-display") || hasClass(cls, "mwe-math-element"))
        {
            if (!item.annotation.empty()) tex = item.annotation;
            if (tex.empty()) tex = attr(node, "alttext");
            if (tex.empty()) tex = item.altMath;
            item.display = item.display || display == "block" || display == "true" ||
                hasClass(cls, "katex-display") || hasClass(cls, "MathJax_Display");
        }
        else if (!tex.empty()) // 知乎等网站直接将 TeX 放在属性中
        {
            item.display = tag == "div" || tag == "p" || tag == "figure" ||
                display == "block" || display == "true" || containsAny(cls, {"block", "display"});
        }
        else if (tag == "img" && (containsAny(cls, {"mwe-math-fallback-image", "latex"}) ||
                 hasClass(cls, "tex") || hasClass(cls, "math") || hasClass(cls, "formula")))
        {
            tex = attr(node, "alt");
            item.display = containsAny(cls, {"display", "block"}) ||
                (parent.tag == "p" && parent.end == item.end && node->prev == nullptr);
        }

        /* 逆序汇总时较早出现的注解优先。 */
        if (!item.annotation.empty()) parent.annotation = item.annotation;
        if (!item.altMath.empty()) parent.altMath = item.altMath;
        if (item.display && hasClass(attr(parent.node, "class"), "mwe-math-element"))
        {
            parent.display = true;
        }
        item.formula = !tex.empty();
        item.text = tex;
    }

    /** @brief 逆序汇总子树，段落只向父节点和祖父节点贡献分数。 */
    void summarize(std::vector<Item>& items)
    {
        for (size_t i = items.size() - 1; i > 0; --i) // 子节点的下标总比父节点大
        {
            Item& item = items[i];
            Item& parent = items[item.parent];
            if (item.skip) // 噪声节点不影响容器的正文分数
            {
                continue;
            }
            const View tag = item.tag;
            if (!tag.empty()) // 文本节点已在建索引时计数
            {
                /* 大部分普通段落没有属性，也不含公式注解。 */
                if (lxb_dom_element_has_attributes(lxb_dom_interface_element(item.node)) ||
                    !item.annotation.empty() || !item.altMath.empty())
                {
                    readFormula(item, parent);
                }
                if (item.negative && (item.length < 600 || item.density() > 0.35))
                {
                    item.skip = true;
                    continue;
                }
            }
            else if (parent.tag == "annotation" || parent.tag == "script" ||
                     !attr(parent.node, "data-moyue-math-block").empty() ||
                     !attr(parent.node, "data-moyue-math-inline").empty())
            {
                parent.text = item.text;
            }
            parent.hasFormula |= item.formula || item.hasFormula;
            parent.hasMedia |= item.hasMedia || item.display || (tag == "img" && !item.formula);
            if (tag == "a") // 链接内的文字全部计入链接密度
            {
                item.links = item.length;
            }
            parent.length += item.length;
            parent.links += item.links;
            parent.punctuation += item.punctuation;
            parent.paragraphs += item.paragraphs + (tag == "p");
            parent.nested |= item.nested || tag == "p" || tag == "article" || tag == "section";

            /* 有独立段落的 div 和 section 不再重复贡献整段分数。 */
            const bool paragraph = tag == "p" || tag == "pre" || tag == "blockquote" ||
                (!item.nested && (tag == "div" || tag == "section"));
            if (paragraph && item.length >= 24)
            {
                const double points = 1 + item.punctuation + std::min(item.length / 80.0, 5.0);
                parent.points += points;
                items[parent.parent].points += points * 0.5;
            }
        }
    }

    /** @brief 完整网页优先选有语义的长正文，短页再比较段落得分。 */
    size_t selectBody(const std::vector<Item>& items)
    {
        size_t semantic = 0;
        size_t winner = 0;
        double best = 0;
        double bestSemantic = 0;
        for (size_t i = 1; i < items.size(); ++i) // 跳过被删除的整棵子树
        {
            const Item& item = items[i];
            if (item.skip || item.tag == "head" || item.formula)
            {
                i = item.end - 1;
                continue;
            }
            const double density = item.density();
            const double factor = 1 - std::min(density, 0.85);
            if (item.semantic && item.length >= 40 && density <= 0.6)
            {
                const double score = (35 + item.weight + std::min(item.length / 40.0, 80.0) +
                    item.paragraphs * 4 + std::min(item.punctuation * 1.5, 60.0)) * factor;
                if (score > bestSemantic) // 记录得分最高的语义容器
                {
                    semantic = i;
                    bestSemantic = score;
                }
            }
            const double score = (item.points + item.weight) * factor;
            if (item.points > 0 && score > best)
            {
                winner = i;
                best = score;
            }
        }
        if (semantic && (items[semantic].length >= 160 || bestSemantic >= best))
        {
            return semantic;
        }
        return winner;
    }

    /** @brief 字段按本机字节序写入字节数，随后紧跟 UTF-8 数据。 */
    void field(std::string& out, View value)
    {
        html::writeNumber(out, static_cast<uint32_t>(value.size()));
        if (!value.empty()) // 空字符串只写长度
        {
            out.append(value);
        }
    }

    /** @brief 按已筛选的子树读取行内代码和图注，避免重新引入隐藏文本。 */
    std::string visibleText(const std::vector<Item>& items, size_t start)
    {
        std::string text;
        for (size_t i = start + 1; i < items[start].end; ++i) // 保持原文顺序和空白
        {
            const Item& item = items[i];
            if (item.skip) // 已排除的脚本、按钮等无需再次检查
            {
                i = item.end - 1;
            }
            else if (item.tag.empty() || item.formula)
            {
                text += item.text;
                i = item.end - 1;
            }
        }
        return text;
    }

    /** @brief 图片保留候选地址和尺寸，Dart 按最终页面地址解析相对路径。 */
    void image(std::string& out, Node* node, View caption)
    {
        out += 'I';
        field(out, caption);
        for (View key : {"width", "height", "class", "alt", "title", "data-src", "data-original",
                         "data-actualsrc", "data-lazy-src", "data-url", "data-srcset", "srcset", "src"})
        {
            field(out, attr(node, key));
        }
    }

    /**
     * @brief 提取代码，保留换行和缩进，去除行号、复制按钮。
     * @param pre 代码块起点。
     * @param figure 博客高亮组件的外层节点，普通代码块传空指针。
     */
    void codeBlock(std::string& out, const std::vector<Item>& items, size_t pre, Node* figure)
    {
        const Item& root = items[pre];
        bool breaks = false;
        Node* code = nullptr;
        for (size_t i = pre + 1; i < root.end; ++i) // 有 br 时不再按行标签额外换行
        {
            if (items[i].tag == "br") breaks = true;
            if (!code && items[i].tag == "code") code = items[i].node;
        }
        std::string text;
        size_t lineEnd = 0;
        /* 按原文顺序恢复每一行，跳过高亮组件附加的行号。 */
        for (size_t i = pre + 1; i < root.end; ++i)
        {
            /* 行标签后面可能直接跟裸文本，需要先结束上一行。 */
            if (i == lineEnd && !text.empty() && text.back() != '\n')
            {
                text += '\n';
            }
            const Item& item = items[i];
            if (item.tag.empty()) // 代码原文不折叠空白
            {
                text += item.text;
                continue;
            }
            const auto cls = lower(attr(item.node, "class"));
            if (item.skip || containsAny(cls, {"gutter", "line-number", "hljs-ln-numbers", "copy-button"}))
            {
                i = item.end - 1;
                continue;
            }
            if (item.tag == "br")
            {
                text += '\n';
            }
            else if (item.tag == "div" || item.tag == "p" || item.tag == "tr" ||
                     (!breaks && hasClass(cls, "line")))
            {
                lineEnd = item.end;
                if (!text.empty() && text.back() != '\n')
                {
                    text += '\n';
                }
            }
        }
        out += 'C';
        field(out, text);
        /* 语言优先取 code 的标记，然后依次查找 pre、父元素和高亮组件。 */
        for (Node* node : {code, root.node, root.node->parent, figure})
        {
            if (!node) continue;
            out += '+';
            for (View key : {"data-lang", "data-language", "data-code-lang", "class"})
            {
                field(out, attr(node, key));
            }
        }
        out += '/';
    }

    /** @brief 高亮表格只保留代码列，普通插图沿用图注。 */
    bool writeFigure(std::string& out, const std::vector<Item>& items, size_t start)
    {
        size_t pre = 0;
        std::string caption;
        std::vector<Node*> images;
        for (size_t i = start + 1; i < items[start].end; ++i) // 同一图注可对应多幅图
        {
            const Item& item = items[i];
            if (item.skip || item.formula)
            {
                i = item.end - 1;
                continue;
            }
            if (item.tag == "figcaption") // 图注内的隐藏内容也要剔除
            {
                caption = visibleText(items, i);
            }
            if (item.tag == "img") images.push_back(item.node);
            if (item.tag == "pre" && (!pre || hasClass(attr(item.node->parent, "class"), "code")))
            {
                pre = i;
            }
        }
        if (pre) // 博客的 figure 可能只包含带行号的代码
        {
            codeBlock(out, items, pre, items[start].node);
            return true;
        }
        for (Node* node : images)
        {
            image(out, node, caption);
        }
        return !images.empty();
    }

    /** @brief 容器边界切分段落，普通 span、链接和强调标签保持行内连续。 */
    bool boundary(View tag)
    {
        static constexpr View blocks[] = {
            "article", "dd", "details", "div", "dl", "dt", "figcaption", "figure",
            "header", "main", "ol", "p", "section", "table", "tbody", "td", "th",
            "thead", "tr", "ul", "li", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6"
        };
        return std::find(std::begin(blocks), std::end(blocks), tag) != std::end(blocks);
    }

    /**
     * @brief 顺序输出正文。行内公式和代码用单独字段传递，复用 Dart 的转义规则。
     * @param out 标题、作者之后的内容块流。
     * @param items 按文档顺序排列的节点。
     * @param root 已选定的正文容器下标。
     */
    void writeBlocks(std::string& out, const std::vector<Item>& items, size_t root)
    {
        std::string text;
        std::vector<Node*> listImages;
        size_t groupEnd = 0;
        size_t list = 0;
        uint32_t index = 0;
        char kind = 'P';
        bool inlinePart = false;
        /* 以块类型结束一段行内内容，纯缩进无需跨 FFI 传递。 */
        auto flush = [&]()
        {
            if (inlinePart || text.find_first_not_of(" \n\r\t\f") != std::string::npos)
            {
                out += kind;
                field(out, text);
                if (kind == 'O' || kind == 'U') html::writeNumber(out, ++index);
            }
            inlinePart = false;
            text.clear();
        };

        /* 处理过的完整子树直接跳到末尾，保证每块只输出一次。 */
        for (size_t i = root; i < items[root].end; ++i)
        {
            const Item& item = items[i];
            const View tag = item.tag;
            if (item.skip || tag == "head") // 跳过整棵非正文子树
            {
                i = item.end - 1;
            }
            else if (item.formula && item.display)
            {
                flush();
                out += 'M';
                field(out, item.text);
                i = item.end - 1;
            }
            else if (item.formula || (tag == "code" && !item.hasFormula)) // 行内内容不打断段落
            {
                if (item.formula)
                {
                    out += 'F';
                    field(out, text);
                    field(out, item.text);
                }
                else
                {
                    out += 'K';
                    field(out, text);
                    field(out, visibleText(items, i));
                }
                inlinePart = true;
                text.clear();
                i = item.end - 1;
            }
            else if (tag.empty())
            {
                text += item.text;
            }
            else if (tag == "br")
            {
                text += '\n';
                if (!groupEnd && items[item.parent].hasMedia) // 混排段落的换行单独成段
                {
                    text += '\n';
                }
            }
            else if (tag == "img" && groupEnd)
            {
                /* 列表图片排在整项文字后面，不能截断文字或增加序号。 */
                if (kind == 'O' || kind == 'U')
                {
                    listImages.push_back(item.node);
                }
            }
            else if (tag == "img" || tag == "hr" || tag == "pre" || tag == "figure")
            {
                flush();
                if (tag == "img") image(out, item.node, {});
                else if (tag == "hr") out += 'D';
                else if (tag == "pre") codeBlock(out, items, i, nullptr);
                else if (!writeFigure(out, items, i)) continue;
                i = item.end - 1;
            }
            else if (!groupEnd && boundary(tag))
            {
                flush();
                /* 标题、引用及列表项内的标签归入同一块。 */
                if (tag == "blockquote") kind = 'Q';
                else if (tag.size() == 2 && tag.front() == 'h') kind = tag.back();
                else if (tag == "li")
                {
                    if (list != item.parent) // 每个列表重新编号
                    {
                        index = 0;
                        list = item.parent;
                    }
                    kind = 'U';
                    if (items[list].tag == "ol") kind = 'O';
                }
                if (kind != 'P') groupEnd = item.end;
            }

            /* 离开块级容器时及时提交，避免把后面的裸文本拼入上段。 */
            if (groupEnd == i + 1)
            {
                flush();
                for (Node* node : listImages) // 依次输出当前列表项的图片
                {
                    image(out, node, {});
                }
                listImages.clear();
                groupEnd = 0;
                kind = 'P';
            }
            if (!groupEnd)
            {
                size_t parent = items[i].parent;
                while (parent && items[parent].end == i + 1)
                {
                    if (boundary(items[parent].tag)) flush();
                    parent = items[parent].parent;
                }
            }
        }
        flush();
    }
} // namespace

/** @brief 每次调用只创建一份 Lexbor 文档，返回值不引用文档内存。 */
size_t moyue_rss_extract(const uint8_t* data, size_t size, uint8_t fragment, uint8_t** result)
{
    auto* doc = lxb_html_document_create();
    if (!doc) // 无法创建文档
    {
        return 0;
    }
    Node* root = nullptr;
    if (fragment) // RSS 片段使用 div 上下文，保留开头的裸文本及公式
    {
        auto* context = lxb_dom_document_create_element(lxb_dom_interface_document(doc),
            reinterpret_cast<const lxb_char_t*>("div"), 3, nullptr);
        root = lxb_html_document_parse_fragment(doc, context, data, size);
    }
    else if (lxb_html_document_parse(doc, data, size) == LXB_STATUS_OK)
    {
        root = lxb_dom_interface_node(doc->dom_document.element);
    }

    std::string out;
    if (root) // 先汇总子树，再按阅读顺序输出一次
    {
        Metadata meta;
        auto items = indexTree(root, fragment != 0, meta);
        summarize(items);
        size_t start = 0;
        if (!fragment) // 片段已经选定正文，不再筛选容器
        {
            start = selectBody(items);
        }
        field(out, meta.title);
        field(out, meta.author);
        writeBlocks(out, items, start);
    }
    lxb_html_document_destroy(doc);
    if (out.empty()) // 解析失败，空正文仍有两个元数据长度字段
    {
        return 0;
    }
    *result = static_cast<uint8_t*>(std::malloc(out.size()));
    if (!*result) // 调用方通过 moyue_html_free 释放成功分配的缓冲区
    {
        return 0;
    }
    std::memcpy(*result, out.data(), out.size());
    return out.size();
}
