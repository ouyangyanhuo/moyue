// Moyue Readability-inspired in-page DOM extractor for JS-rendered web pages.
// Runs in an isolated offscreen WebView after DOM/SPA hydration and returns a
// JSON string containing cleaned HTML and metadata for native Flutter rendering.
(function () {
  if (window.__moyueExtractArticle) return;

  var STRIP_TAGS = {
    SCRIPT: 1,
    STYLE: 1,
    NOSCRIPT: 1,
    IFRAME: 1,
    SVG: 1,
    CANVAS: 1,
    NAV: 1,
    FOOTER: 1,
    ASIDE: 1,
    FORM: 1,
    BUTTON: 1,
    INPUT: 1,
    SELECT: 1,
    TEXTAREA: 1,
    DIALOG: 1,
    TEMPLATE: 1,
    OBJECT: 1,
    EMBED: 1
  };

  var NEGATIVE_RE = /(combx|comment|community|disqus|extra|foot|header|menu|remark|rss|shoutbox|sidebar|sponsor|ad-break|agegate|pagination|pager|popup|modal|cookie|gdpr|consent|share|social|related|recommend|breadcrumb|toolbar|navbar|topbar|bottombar|copyright|subscribe|newsletter|promo|banner|widget|advert|ad_|ads_|ad-|ads-|login|signup|paywall|toc|table-of-contents)/i;
  var POSITIVE_RE = /(article|body|content|entry|hentry|h-entry|main|page|post|text|blog|story|markdown|prose|rich_media_content|js_content)/i;
  var PUNCT_RE = /[，。；！？、,.!?;:]/g;

  var SEMANTIC_SELECTORS = [
    '#js_content',
    '.rich_media_content',
    '[itemprop="articleBody"]',
    'article',
    'main',
    '[role="main"]',
    '.article-content',
    '.post-content',
    '.entry-content',
    '.markdown-body',
    '.article-body',
    '.post-body'
  ];

  function normalizeText(el) {
    return ((el && (el.innerText || el.textContent)) || '')
      .replace(/\s+/g, ' ')
      .trim();
  }

  function classAndId(el) {
    return ((el.className && typeof el.className === 'string' ? el.className : '') + ' ' + (el.id || '')).trim();
  }

  function linkDensity(el) {
    var total = normalizeText(el).length;
    if (!total) return 0;
    var links = el.querySelectorAll('a');
    var linkLen = 0;
    for (var i = 0; i < links.length; i++) {
      linkLen += normalizeText(links[i]).length;
    }
    return Math.min(1, linkLen / total);
  }

  function initialScore(el) {
    var tag = el.tagName;
    var score = 0;
    if (tag === 'ARTICLE' || tag === 'MAIN') score = 25;
    else if (tag === 'SECTION') score = 8;
    else if (tag === 'DIV') score = 5;
    else if (tag === 'TD') score = 2;
    var marker = classAndId(el);
    if (POSITIVE_RE.test(marker)) score += 20;
    if (NEGATIVE_RE.test(marker)) score -= 25;
    return score;
  }

  function scoreContainer(el, bonus) {
    var text = normalizeText(el);
    if (text.length < 40) return 0;
    var ld = linkDensity(el);
    if (ld > 0.6) return 0;
    var pCount = el.querySelectorAll('p').length;
    var punct = (text.match(PUNCT_RE) || []).length;
    var raw =
      (bonus || 0) +
      initialScore(el) +
      Math.min(text.length / 40, 80) +
      pCount * 4 +
      Math.min(punct * 1.5, 60);
    return raw * (1 - Math.min(ld, 0.85));
  }

  function resolveLazyImages(clone, baseUri) {
    var imgs = clone.querySelectorAll('img');
    for (var i = 0; i < imgs.length; i++) {
      var img = imgs[i];
      var src =
        img.getAttribute('data-src') ||
        img.getAttribute('data-original') ||
        img.getAttribute('data-actualsrc') ||
        img.getAttribute('data-lazy-src') ||
        img.getAttribute('data-url') ||
        img.getAttribute('src') ||
        '';
      src = src.trim();
      if (!src || src.indexOf('data:') === 0) continue;
      try {
        img.setAttribute('src', new URL(src, baseUri).href);
      } catch (e) {}
    }
  }

  function markHiddenNodes(liveRoot, cloneRoot) {
    try {
      var liveNodes = liveRoot.querySelectorAll('*');
      var cloneNodes = cloneRoot.querySelectorAll('*');
      var count = Math.min(liveNodes.length, cloneNodes.length);
      for (var i = 0; i < count; i++) {
        var style = window.getComputedStyle(liveNodes[i]);
        if (
          style &&
          (style.display === 'none' ||
            style.visibility === 'hidden' ||
            style.opacity === '0')
        ) {
          cloneNodes[i].setAttribute('data-moyue-hidden', '1');
        }
      }
    } catch (e) {}
  }

  function normalizeMathNodes(root) {
    function makeMarker(tex, display) {
      var el = document.createElement(display ? 'div' : 'span');
      el.setAttribute(display ? 'data-moyue-math-block' : 'data-moyue-math-inline', '1');
      el.textContent = tex;
      return el;
    }

    function extractTex(el) {
      var ann = el.querySelector('annotation[encoding*="tex" i], annotation[encoding*="latex" i]');
      if (ann && ann.textContent && ann.textContent.trim()) {
        return ann.textContent.trim();
      }
      var attr =
        el.getAttribute('alttext') ||
        el.getAttribute('data-tex') ||
        el.getAttribute('data-latex') ||
        el.getAttribute('data-formula');
      if (attr && attr.trim()) return attr.trim();
      var nestedMath = el.querySelector('math[alttext]');
      if (nestedMath && nestedMath.getAttribute('alttext')) {
        return nestedMath.getAttribute('alttext').trim();
      }
      return '';
    }

    // 1. MathJax v2 <script type="math/tex">
    var scripts = root.querySelectorAll('script[type^="math/" i]');
    for (var i = 0; i < scripts.length; i++) {
      var sc = scripts[i];
      if (!sc.parentNode) continue;
      var type = (sc.getAttribute('type') || '').toLowerCase();
      var tex = (sc.textContent || '').trim();
      var prev = sc.previousElementSibling;
      for (var k = 0; k < 2 && prev; k++) {
        var nextPrev = prev.previousElementSibling;
        var cls = (prev.className && typeof prev.className === 'string') ? prev.className : '';
        if (cls.indexOf('MathJax') >= 0 || cls.indexOf('MJX') >= 0) {
          prev.parentNode.removeChild(prev);
        }
        prev = nextPrev;
      }
      if (tex) {
        sc.parentNode.replaceChild(makeMarker(tex, type.indexOf('mode=display') >= 0), sc);
      } else {
        sc.parentNode.removeChild(sc);
      }
    }

    // 2. KaTeX display & inline
    var katexDisplay = root.querySelectorAll('.katex-display');
    for (var kd = 0; kd < katexDisplay.length; kd++) {
      if (!katexDisplay[kd].parentNode) continue;
      var kdTex = extractTex(katexDisplay[kd]);
      if (kdTex) katexDisplay[kd].parentNode.replaceChild(makeMarker(kdTex, true), katexDisplay[kd]);
    }
    var katexInline = root.querySelectorAll('.katex');
    for (var ki = 0; ki < katexInline.length; ki++) {
      if (!katexInline[ki].parentNode) continue;
      var kiTex = extractTex(katexInline[ki]);
      if (kiTex) katexInline[ki].parentNode.replaceChild(makeMarker(kiTex, false), katexInline[ki]);
    }

    // 3. MathJax v3 <mjx-container>
    var mjx = root.querySelectorAll('mjx-container');
    for (var m = 0; m < mjx.length; m++) {
      if (!mjx[m].parentNode) continue;
      var mTex = extractTex(mjx[m]);
      if (mTex) {
        var mDisp = (mjx[m].getAttribute('display') || '').toLowerCase() === 'true';
        mjx[m].parentNode.replaceChild(makeMarker(mTex, mDisp), mjx[m]);
      }
    }

    // 4. Data attributes (Zhihu, CSDN, Juejin, Notion)
    var dataMath = root.querySelectorAll('[data-tex], [data-latex], [data-formula]');
    for (var dm = 0; dm < dataMath.length; dm++) {
      if (!dataMath[dm].parentNode) continue;
      var dmTex = extractTex(dataMath[dm]);
      if (!dmTex) continue;
      var dmTag = dataMath[dm].tagName;
      var dmCls = (dataMath[dm].className && typeof dataMath[dm].className === 'string') ? dataMath[dm].className.toLowerCase() : '';
      var dmDisp = dmTag === 'DIV' || dmTag === 'P' || dmCls.indexOf('display') >= 0 || dmCls.indexOf('block') >= 0;
      dataMath[dm].parentNode.replaceChild(makeMarker(dmTex, dmDisp), dataMath[dm]);
    }

    // 5. Standard MathML <math>
    var mathEls = root.querySelectorAll('math');
    for (var mm = 0; mm < mathEls.length; mm++) {
      if (!mathEls[mm].parentNode) continue;
      var mmTex = extractTex(mathEls[mm]);
      if (!mmTex) continue;
      var target = mathEls[mm].parentElement && mathEls[mm].parentElement.classList && mathEls[mm].parentElement.classList.contains('mwe-math-element')
        ? mathEls[mm].parentElement
        : mathEls[mm];
      var mmDisp = (mathEls[mm].getAttribute('display') || '').toLowerCase() === 'block' ||
        !!(target.querySelector && target.querySelector('.mwe-math-fallback-image-display'));
      target.parentNode.replaceChild(makeMarker(mmTex, mmDisp), target);
    }
  }

  function pruneNoise(root) {
    var all = root.querySelectorAll('*');
    var toRemove = [];
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (el.hasAttribute('data-moyue-math-block') || el.hasAttribute('data-moyue-math-inline')) {
        continue;
      }
      if (STRIP_TAGS[el.tagName]) {
        toRemove.push(el);
        continue;
      }
      if (
        el.getAttribute('data-moyue-hidden') === '1' ||
        el.hasAttribute('hidden') ||
        el.getAttribute('aria-hidden') === 'true'
      ) {
        toRemove.push(el);
        continue;
      }
      if (el.tagName === 'HEADER' && !el.closest('article')) {
        toRemove.push(el);
        continue;
      }
      if (el.tagName !== 'BODY' && el.tagName !== 'ARTICLE' && el.tagName !== 'MAIN') {
        var role = (el.getAttribute('role') || '').toLowerCase();
        var roleNoise =
          role === 'navigation' ||
          role === 'banner' ||
          role === 'complementary' ||
          role === 'contentinfo' ||
          role === 'search';
        var marker = classAndId(el);
        if (roleNoise || (NEGATIVE_RE.test(marker) && !POSITIVE_RE.test(marker))) {
          var len = normalizeText(el).length;
          if (roleNoise || len < 600 || linkDensity(el) > 0.35) {
            toRemove.push(el);
          }
        }
      }
    }
    for (var j = 0; j < toRemove.length; j++) {
      if (toRemove[j].parentNode) {
        toRemove[j].parentNode.removeChild(toRemove[j]);
      }
    }
  }

  function pickMeta(selectors) {
    for (var i = 0; i < selectors.length; i++) {
      var el = document.querySelector(selectors[i]);
      if (!el) continue;
      var value = (el.getAttribute('content') || el.textContent || '').replace(/\s+/g, ' ').trim();
      if (value) return value;
    }
    return '';
  }

  window.__moyueExtractArticle = function () {
    try {
      var body = document.body;
      if (!body) {
        return JSON.stringify({ title: document.title || '', byline: '', contentHtml: '', textLength: 0, url: location.href });
      }
      var clone = body.cloneNode(true);
      markHiddenNodes(body, clone);
      normalizeMathNodes(clone);
      pruneNoise(clone);
      resolveLazyImages(clone, document.baseURI || location.href);

      var best = null;
      var bestScore = 0;

      for (var s = 0; s < SEMANTIC_SELECTORS.length; s++) {
        var matches = clone.querySelectorAll(SEMANTIC_SELECTORS[s]);
        for (var m = 0; m < matches.length; m++) {
          var sc = scoreContainer(matches[m], 35);
          if (sc > bestScore) {
            bestScore = sc;
            best = matches[m];
          }
        }
      }

      if (!best || normalizeText(best).length < 160) {
        var scoreMap = new Map();
        var blocks = clone.querySelectorAll('p, pre, blockquote, section, div');
        for (var b = 0; b < blocks.length; b++) {
          var node = blocks[b];
          if ((node.tagName === 'DIV' || node.tagName === 'SECTION') && node.querySelector('p, article, section')) {
            continue;
          }
          var txt = normalizeText(node);
          if (txt.length < 24) continue;
          var punct = (txt.match(PUNCT_RE) || []).length;
          var pts = 1 + punct + Math.min(txt.length / 80, 5);
          var parent = node.parentElement;
          if (parent) {
            scoreMap.set(parent, (scoreMap.get(parent) || initialScore(parent)) + pts);
          }
          var grand = parent ? parent.parentElement : null;
          if (grand) {
            scoreMap.set(grand, (scoreMap.get(grand) || initialScore(grand)) + pts * 0.5);
          }
        }
        scoreMap.forEach(function (val, el) {
          var adjusted = val * (1 - Math.min(linkDensity(el), 0.85));
          if (adjusted > bestScore) {
            bestScore = adjusted;
            best = el;
          }
        });
      }

      var target = best || clone;
      var textLen = normalizeText(target).length;
      var title = pickMeta([
        'meta[property="og:title"]',
        'meta[name="twitter:title"]',
        'article h1',
        'main h1',
        'h1'
      ]) || (document.title || '').trim();
      var byline = pickMeta([
        'meta[name="author"]',
        'meta[property="article:author"]',
        '[rel="author"]',
        '[itemprop="author"]'
      ]);

      return JSON.stringify({
        title: title,
        byline: byline,
        contentHtml: target.innerHTML || '',
        textLength: textLen,
        url: location.href
      });
    } catch (err) {
      return JSON.stringify({
        title: document.title || '',
        byline: '',
        contentHtml: '',
        textLength: 0,
        url: location.href,
        error: String(err)
      });
    }
  };
})();
