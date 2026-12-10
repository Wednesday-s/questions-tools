// QuestionTools Chrome Extension — Content Script
// 职责：
// 1. 镜像 macOS 客户端配置的「同位置连点 N 次」触发器（默认左键连点 3 次）
// 2. 多题页面精准「点哪道解哪道」：防止爬升到多题列表大容器、支持空白处按坐标就近匹配、右键重算锁定右击题目
// 3. 遇到图片 / Canvas / PDF / 稀疏文本时自动标记回退 OCR

(() => {
  if (window.__questionToolsInjected) return;
  window.__questionToolsInjected = true;

  const IGNORED_TAGS = new Set([
    "SCRIPT",
    "STYLE",
    "NOSCRIPT",
    "TEMPLATE",
    "NAV",
    "FOOTER",
    "HEADER",
    "ASIDE"
  ]);

  const BLOCK_TAGS = new Set([
    "ADDRESS",
    "ARTICLE",
    "BLOCKQUOTE",
    "DD",
    "DIV",
    "DL",
    "DT",
    "FIELDSET",
    "FIGCAPTION",
    "FIGURE",
    "FORM",
    "H1",
    "H2",
    "H3",
    "H4",
    "H5",
    "H6",
    "HR",
    "LABEL",
    "LEGEND",
    "LI",
    "MAIN",
    "OL",
    "OPTION",
    "P",
    "PRE",
    "SECTION",
    "TABLE",
    "TBODY",
    "TD",
    "TH",
    "THEAD",
    "TR",
    "UL"
  ]);

  const QUESTION_HINT_ATTR_RE =
    /(?:^|[-_\s])(question|topic|problem|quiz|subject|exam[-_]?item|ti[-_]?item|q[-_]?item|q[-_]?card|stem|timu|shiti)(?:$|[-_\s\d])/i;

  let settings = {
    enabled: true,
    strategy: "auto",
    trigger: {
      enabled: true,
      button: "left",
      clicks: 3,
      max_distance_px: 18,
      max_interval_ms: 550,
      cooldown_ms: 1200
    }
  };

  let anchorPoint = null;
  let lastClickTime = 0;
  let clickCount = 0;
  let lastTriggerTime = 0;

  let lastContextTarget = null;
  let lastContextPoint = null;
  let lastContextTime = 0;

  function loadSettings() {
    if (!chrome.storage || !chrome.storage.local) return;
    chrome.storage.local.get(["qtSettings"], (res) => {
      if (res && res.qtSettings) {
        settings = {
          ...settings,
          ...res.qtSettings,
          trigger: {
            ...settings.trigger,
            ...(res.qtSettings.trigger || {})
          }
        };
      }
    });
  }

  loadSettings();
  if (chrome.storage && chrome.storage.onChanged) {
    chrome.storage.onChanged.addListener((changes, area) => {
      if (area === "local" && changes.qtSettings && changes.qtSettings.newValue) {
        const next = changes.qtSettings.newValue;
        settings = {
          ...settings,
          ...next,
          trigger: {
            ...settings.trigger,
            ...(next.trigger || {})
          }
        };
      }
    });
  }

  function pingHeartbeat() {
    if (!settings.enabled) return;
    try {
      chrome.runtime.sendMessage({
        type: "CONTENT_HEARTBEAT",
        pageTitle: document.title || "",
        pageUrl: location.href || ""
      });
    } catch {
      // extension context invalidated after reload
    }
  }

  pingHeartbeat();
  window.addEventListener("focus", pingHeartbeat, { passive: true });
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") pingHeartbeat();
  });

  function mapMouseButton(buttonCode) {
    if (buttonCode === 0) return "left";
    if (buttonCode === 2) return "right";
    if (buttonCode === 1) return "other";
    return "unknown";
  }

  function resetClicks() {
    anchorPoint = null;
    lastClickTime = 0;
    clickCount = 0;
  }

  function isPdfDocument() {
    if (document.contentType && document.contentType.toLowerCase().includes("pdf")) {
      return true;
    }
    if (document.querySelector('embed[type="application/pdf"], object[type="application/pdf"]')) {
      return true;
    }
    const pdfCanvas = document.querySelector("#viewer.pdfViewer canvas, .pdfViewer canvas");
    if (pdfCanvas) {
      const textLayer = document.querySelector(".pdfViewer .textLayer");
      const textLen = textLayer ? (textLayer.innerText || textLayer.textContent || "").trim().length : 0;
      if (textLen < 30) return true;
    }
    return false;
  }

  function isElementVisible(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    if (IGNORED_TAGS.has(el.tagName)) return false;
    if (el.getAttribute && el.getAttribute("aria-hidden") === "true") return false;
    if (typeof window.getComputedStyle === "function") {
      const style = window.getComputedStyle(el);
      if (style && (style.display === "none" || style.visibility === "hidden" || Number(style.opacity) === 0)) {
        return false;
      }
    }
    if (typeof el.getBoundingClientRect === "function") {
      const rect = el.getBoundingClientRect();
      return rect.width > 0 && rect.height > 0;
    }
    return true;
  }

  function hasLargeVisibleCanvasOrImage(container) {
    const root = container || document.body;
    if (!root || !root.querySelectorAll) return false;
    const nodes = root.querySelectorAll("canvas, img");
    for (const node of nodes) {
      if (!isElementVisible(node)) continue;
      const rect = node.getBoundingClientRect();
      const inViewport =
        rect.bottom > 0 &&
        rect.top < window.innerHeight &&
        rect.right > 0 &&
        rect.left < window.innerWidth;
      if (!inViewport) continue;
      if (node.tagName === "CANVAS" && rect.width >= 260 && rect.height >= 140) {
        return true;
      }
    }
    return false;
  }

  function cleanText(raw) {
    if (!raw) return "";
    return String(raw)
      .replace(/\r\n/g, "\n")
      .replace(/\r/g, "\n")
      .split("\n")
      .map((line) => line.replace(/[ \t\f\v\u00A0]+/g, " ").trim())
      .filter((line) => line.length > 0)
      .join("\n")
      .trim();
  }

  // 直接遍历在线 DOM（不 cloneNode），保留块级元素换行并跳过隐藏/无关节点
  function extractCleanInnerText(rootEl) {
    if (!rootEl) return "";
    if (rootEl.nodeType === Node.TEXT_NODE) {
      return cleanText(rootEl.nodeValue || "");
    }
    if (rootEl.nodeType !== Node.ELEMENT_NODE) return "";

    const parts = [];

    function pushBreak() {
      if (parts.length > 0 && parts[parts.length - 1] !== "\n") {
        parts.push("\n");
      }
    }

    function walk(node) {
      if (!node) return;
      if (node.nodeType === Node.TEXT_NODE) {
        const val = (node.nodeValue || "").replace(/\s+/g, " ");
        if (val.trim()) {
          parts.push(val);
        }
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE) return;
      if (IGNORED_TAGS.has(node.tagName)) return;
      if (node.getAttribute && node.getAttribute("aria-hidden") === "true") return;
      if (node !== rootEl && !isElementVisible(node)) return;

      if (node.tagName === "BR") {
        pushBreak();
        return;
      }

      const isBlock = BLOCK_TAGS.has(node.tagName);
      if (isBlock) pushBreak();

      const children = node.childNodes || [];
      for (let i = 0; i < children.length; i += 1) {
        walk(children[i]);
      }

      if (isBlock) pushBreak();
    }

    walk(rootEl);
    return cleanText(parts.join(""));
  }

  function countOptionMarkers(text) {
    const lines = String(text || "").split("\n");
    let countA = 0;
    let countB = 0;
    let totalOptions = 0;
    const seenLetters = new Set();

    for (const line of lines) {
      const m = line.match(/^\s*([A-F])[\.、\)）\s:：]/i);
      if (m) {
        const letter = m[1].toUpperCase();
        if (letter === "A") countA += 1;
        if (letter === "B") countB += 1;
        seenLetters.add(letter);
        totalOptions += 1;
      }
    }

    // 兼容同行排列的选项，如 "A. 选项一  B. 选项二  C. 选项三"
    if (countA === 0 || countB === 0) {
      const inlineA = (text.match(/(?:^|\n|\s)A[\.、\)）](?:\s|\S)/g) || []).length;
      const inlineB = (text.match(/(?:^|\n|\s)B[\.、\)）](?:\s|\S)/g) || []).length;
      countA = Math.max(countA, inlineA);
      countB = Math.max(countB, inlineB);
      if (inlineA > 0) seenLetters.add("A");
      if (inlineB > 0) seenLetters.add("B");
    }

    return {
      countA,
      countB,
      totalOptions,
      distinctCount: seenLetters.size,
      hasAB: countA >= 1 && countB >= 1
    };
  }

  function hasStemBeforeOptions(text) {
    const idx = String(text || "").search(/(?:^|\n)\s*A[\.、\)）\s:：]/i);
    if (idx === -1) {
      const inlineIdx = String(text || "").search(/(?:^|\s)A[\.、\)）]/);
      if (inlineIdx === -1) return true;
      return text.slice(0, inlineIdx).replace(/\s+/g, "").length >= 6;
    }
    return text.slice(0, idx).replace(/\s+/g, "").length >= 6;
  }

  function isSingleOptionLineOnly(text) {
    const trimmed = String(text || "").trim();
    if (!trimmed || trimmed.length > 140) return false;
    const lines = trimmed.split("\n").filter(Boolean);
    if (lines.length > 2) return false;
    const opts = countOptionMarkers(trimmed);
    return /^[A-F][\.、\)）\s:：]/i.test(trimmed) && opts.distinctCount <= 1 && !/[？\?]/.test(trimmed);
  }

  function countRadioOrChoiceGroups(el) {
    if (!el || !el.querySelectorAll) {
      return { groupCount: 0, choiceInputCount: 0, hasTextarea: false };
    }
    const radios = Array.from(el.querySelectorAll('input[type="radio"]')).filter((n) => {
      // 很多现代题库会用自定义样式隐藏原生 input，只检查是否在不可见祖先外即可
      const p = n.parentElement;
      return !p || isElementVisible(p);
    });
    const checkboxes = Array.from(el.querySelectorAll('input[type="checkbox"]')).filter((n) => {
      const p = n.parentElement;
      return !p || isElementVisible(p);
    });
    const roleGroups = Array.from(el.querySelectorAll('[role="radiogroup"]')).filter(isElementVisible);

    const radioNames = new Set();
    for (const r of radios) {
      const name = (r.getAttribute && r.getAttribute("name")) || "";
      if (name.trim()) radioNames.add(name.trim());
    }

    const checkboxNames = new Set();
    for (const c of checkboxes) {
      const name = (c.getAttribute && c.getAttribute("name")) || "";
      if (name.trim()) checkboxNames.add(name.trim());
    }

    const distinctNamedGroups = radioNames.size + checkboxNames.size;
    const groupCount = Math.max(
      roleGroups.length,
      distinctNamedGroups,
      radios.length >= 2 || checkboxes.length >= 2 ? 1 : 0
    );

    const hasTextarea = Array.from(
      el.querySelectorAll('textarea, [contenteditable="true"]')
    ).some(isElementVisible);

    return {
      groupCount,
      choiceInputCount: radios.length + checkboxes.length,
      hasTextarea
    };
  }

  function hasQuestionHintAttribute(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    const cls = typeof el.className === "string" ? el.className : "";
    const id = el.id || "";
    const dataTestId = (el.getAttribute && (el.getAttribute("data-testid") || el.getAttribute("data-question-id") || el.getAttribute("data-qid"))) || "";
    if (el.getAttribute && (el.getAttribute("data-question-id") || el.getAttribute("data-qid"))) {
      return true;
    }
    return QUESTION_HINT_ATTR_RE.test(`${cls} ${id} ${dataTestId}`);
  }

  function looksLikeQuestionContainer(text, el = null) {
    if (!text || text.length < 15) return false;
    if (isSingleOptionLineOnly(text)) return false;

    const opts = countOptionMarkers(text);
    const hasQuestionCue = /[？\?]|选择|判断|简答|填空|问答|下列|以下|正确|错误|叙述|描述|阐述|简述|解释/.test(text);
    if (opts.hasAB) return true;
    if (opts.distinctCount >= 2) return true;

    if (el) {
      const inputs = countRadioOrChoiceGroups(el);
      if (inputs.choiceInputCount >= 2 && text.length >= 16) return true;
      if (inputs.hasTextarea && text.length >= 15) return true;
    }

    return hasQuestionCue && text.length >= 18;
  }

  function countExplicitQuestionHeaders(text) {
    const lines = String(text || "").split("\n");
    let explicitTypeHeaders = 0;
    for (const line of lines) {
      if (
        /^\s*(?:第?\s*\d{1,3}\s*[题\.、\)）]\s*)?[【\[（(](?:单选|多选|不定项|判断|简答|填空|问答|论述|主观|客观)题?[】\]）)]/.test(
          line
        )
      ) {
        explicitTypeHeaders += 1;
      } else if (/^\s*第\s*\d{1,3}\s*题(?:[\s:：\.、]|$)/.test(line)) {
        explicitTypeHeaders += 1;
      }
    }
    return explicitTypeHeaders;
  }

  function isAnswerAreaOnlyBlock(el, text) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    if (el.tagName === "TEXTAREA" || (el.getAttribute && el.getAttribute("contenteditable") === "true")) {
      return true;
    }
    const opts = countOptionMarkers(text);
    if (opts.hasAB && !hasStemBeforeOptions(text)) {
      return true;
    }
    const inputs = countRadioOrChoiceGroups(el);
    if (inputs.choiceInputCount >= 2 && text.replace(/\s+/g, "").length < 24 && !/[？\?]/.test(text)) {
      return true;
    }
    return false;
  }

  function isSelfContainedQuestionBlock(el, text) {
    if (!text || text.length < 15) return false;
    if (isSingleOptionLineOnly(text)) return false;
    if (isAnswerAreaOnlyBlock(el, text)) return false;

    const opts = countOptionMarkers(text);
    if (opts.hasAB && hasStemBeforeOptions(text)) return true;

    const inputs = countRadioOrChoiceGroups(el);
    if (inputs.choiceInputCount >= 2 && text.length >= 18) return true;
    if (inputs.hasTextarea && text.length >= 15) return true;

    const hasQuestionCue = /[？\?]|选择|判断|简答|填空|问答|下列|以下|正确|错误|叙述|描述|阐述|简述|解释/.test(text);
    return hasQuestionCue && text.length >= 18;
  }

  function countIndependentQuestionChildren(el) {
    if (!el || !el.children || el.children.length < 2) return 0;
    let completeChildren = 0;
    let textOnlyQuestionChildren = 0;
    let hasAnswerAreaOnlySibling = false;

    for (let i = 0; i < el.children.length; i += 1) {
      const child = el.children[i];
      if (!isElementVisible(child)) continue;
      const childText = extractCleanInnerText(child);

      if (isAnswerAreaOnlyBlock(child, childText)) {
        hasAnswerAreaOnlySibling = true;
        continue;
      }

      if (childText.length < 15) continue;
      if (!isSelfContainedQuestionBlock(child, childText)) continue;

      const opts = countOptionMarkers(childText);
      const inputs = countRadioOrChoiceGroups(child);
      const isStrongComplete =
        (opts.hasAB && hasStemBeforeOptions(childText)) ||
        inputs.choiceInputCount >= 2 ||
        inputs.hasTextarea;

      if (isStrongComplete) {
        completeChildren += 1;
      } else {
        textOnlyQuestionChildren += 1;
      }
    }

    // 如果当前容器只是把「题干」和「选项/答题框」拆成左右/上下兄弟节点，则它是单题而不是多题列表
    if (hasAnswerAreaOnlySibling && completeChildren < 2) {
      return 0;
    }
    return completeChildren + textOnlyQuestionChildren;
  }

  // 判断容器是否包含「多道题目」，用于阻止向上攀爬覆盖单题、以及驱动空白处就近拆题
  function isMultiQuestionContainer(el, precomputedText = null) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;

    // 1. 多个单选/多选表单分组
    const inputs = countRadioOrChoiceGroups(el);
    if (inputs.groupCount >= 2) {
      return true;
    }

    // 2. 多个可见直接子元素本身就是独立题目（兼容选择题、判断题、简答题）
    if (countIndependentQuestionChildren(el) >= 2) {
      return true;
    }

    // 3. 文本中出现多组 A./B. 选项或多道明确题型头（同时避免误伤含 "1. 2. 3." 组合项的单题）
    const text = precomputedText !== null ? precomputedText : extractCleanInnerText(el);
    if (!text) return false;

    const opts = countOptionMarkers(text);
    if (opts.countA >= 2 && opts.countB >= 2) {
      return true;
    }

    const explicitHeaders = countExplicitQuestionHeaders(text);
    if (explicitHeaders >= 2) {
      return true;
    }

    // 4. 多个可见简答题输入框
    if (el.querySelectorAll) {
      const textareas = Array.from(el.querySelectorAll('textarea, [contenteditable="true"]')).filter(isElementVisible);
      if (textareas.length >= 2) {
        return true;
      }
    }

    return false;
  }

  function scoreSingleQuestionCandidate(el, text) {
    if (!text || text.length < 15 || text.length > 3400) return -1;
    if (isSingleOptionLineOnly(text)) return 2;

    let score = 0;
    const opts = countOptionMarkers(text);
    const inputs = countRadioOrChoiceGroups(el);
    const hasCue = /[？\?]|选择|判断|简答|填空|问答|下列|以下|正确|错误|简述|解释/.test(text);
    const hasStem = hasStemBeforeOptions(text);

    if (opts.hasAB) {
      score += hasStem ? 70 : 28; // 如果只有选项列表没有题干，故意降分以继续向上找包含题干的单题容器
      if (opts.distinctCount >= 3) score += 10;
      if (opts.distinctCount >= 4) score += 6;
    } else if (inputs.choiceInputCount >= 2 && inputs.groupCount <= 1) {
      score += text.length >= 20 ? 64 : 30;
    } else if (inputs.hasTextarea) {
      score += text.length >= 18 ? 60 : 25;
    } else if (hasCue && text.length >= 18) {
      score += 38;
    }

    if (hasQuestionHintAttribute(el)) {
      score += 18;
    }

    if (text.length >= 35 && text.length <= 1600) {
      score += 8;
    }

    return score;
  }

  function distancePointToRect(point, rect) {
    const dx =
      point.x < rect.left ? rect.left - point.x : point.x > rect.right ? point.x - rect.right : 0;
    const dy =
      point.y < rect.top ? rect.top - point.y : point.y > rect.bottom ? point.y - rect.bottom : 0;
    // 纵向距离权重大于横向距离（题库页面通常是竖向排布）
    return dy * 2.2 + dx * 0.6;
  }

  // 在多题容器或整页中拆分单题候选，按点击坐标（或视口中上部）选出最近的那一道题
  function findNearestQuestionByPoint(rootEl, point) {
    const root = rootEl || document.querySelector("main, [role='main'], article") || document.body;
    if (!root) return null;

    const candidates = [];
    const maxNodes = 400;
    let visited = 0;

    function collect(node, depth) {
      if (!node || node.nodeType !== Node.ELEMENT_NODE || depth > 14 || visited >= maxNodes) return;
      if (IGNORED_TAGS.has(node.tagName)) return;
      if (node !== root && !isElementVisible(node)) return;
      visited += 1;

      const text = extractCleanInnerText(node);
      if (text.length < 15) return;

      if (isMultiQuestionContainer(node, text)) {
        const children = node.children || [];
        for (let i = 0; i < children.length; i += 1) {
          collect(children[i], depth + 1);
        }
        return;
      }

      const score = scoreSingleQuestionCandidate(node, text);
      if (score >= 35) {
        candidates.push({ el: node, text, score });
        return;
      }

      // 未达完整单题分数的中间包装节点，继续往下探一层
      const children = node.children || [];
      for (let i = 0; i < children.length; i += 1) {
        collect(children[i], depth + 1);
      }
    }

    collect(root, 0);
    if (candidates.length === 0) return null;

    const refPoint = point || {
      x: (window.innerWidth || 1280) * 0.5,
      y: (window.innerHeight || 800) * 0.35
    };

    let best = null;
    let bestRank = Infinity;

    for (const item of candidates) {
      if (typeof item.el.getBoundingClientRect !== "function") continue;
      const rect = item.el.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) continue;

      const dist = distancePointToRect(refPoint, rect);
      // 同距离下优先高分单题；距离更近者压倒性胜出
      const rank = dist - item.score * 0.05;
      if (rank < bestRank) {
        bestRank = rank;
        best = item;
      }
    }

    return best;
  }

  function findSingleQuestionFromTarget(targetEl, clickPoint) {
    if (!targetEl) return null;
    let startEl = targetEl.nodeType === Node.TEXT_NODE ? targetEl.parentElement : targetEl;
    if (!startEl || startEl.nodeType !== Node.ELEMENT_NODE) return null;

    let el = startEl;
    let best = null;

    for (let depth = 0; depth < 14 && el && el !== document.body && el !== document.documentElement; depth += 1) {
      const text = extractCleanInnerText(el);

      if (isMultiQuestionContainer(el, text)) {
        if (best && best.score >= 35) {
          return best;
        }
        // 点击落在多题容器空白处或某道题极细子节点上：先找包含点击元素的直接子题，否则按坐标就近匹配
        const children = el.children || [];
        for (let i = 0; i < children.length; i += 1) {
          const child = children[i];
          if (child.contains && child.contains(startEl) && !isMultiQuestionContainer(child)) {
            const childText = extractCleanInnerText(child);
            const childScore = scoreSingleQuestionCandidate(child, childText);
            if (childScore >= 30) {
              return { el: child, text: childText, score: childScore };
            }
          }
        }
        const nearest = findNearestQuestionByPoint(el, clickPoint);
        if (nearest) return nearest;
        break;
      }

      if (text.length > 3400) {
        break;
      }

      const score = scoreSingleQuestionCandidate(el, text);
      if (score > 0 && (!best || score >= best.score)) {
        best = { el, text, score };
      }

      // 如果已经找到带题干的完整单题，且父容器就是多题列表，直接停在这里
      if (best && best.score >= 60 && el.parentElement && isMultiQuestionContainer(el.parentElement)) {
        return best;
      }

      el = el.parentElement;
    }

    if (best && best.score >= 35) {
      return best;
    }

    // 未在点击祖先直接命中时，按点击坐标在页面内就近匹配单题
    if (clickPoint) {
      return findNearestQuestionByPoint(null, clickPoint);
    }
    return best;
  }

  function extractVisibleViewportText() {
    const preferredRoots = [
      document.querySelector("main"),
      document.querySelector("[role='main']"),
      document.querySelector("article"),
      document.body
    ].filter(Boolean);

    const root = preferredRoots[0];
    if (!root) return "";

    const chunks = [];
    const seen = new Set();
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) {
      const value = (node.nodeValue || "").replace(/\s+/g, " ").trim();
      if (!value) continue;
      const parent = node.parentElement;
      if (!parent || !isElementVisible(parent)) continue;
      if (parent.closest && parent.closest("script, style, noscript, nav, footer, aside, [aria-hidden='true']")) continue;

      const rect = parent.getBoundingClientRect();
      const inView =
        rect.bottom >= 0 &&
        rect.top <= window.innerHeight &&
        rect.right >= 0 &&
        rect.left <= window.innerWidth;
      if (!inView) continue;

      const key = `${Math.round(rect.top / 4)}:${value}`;
      if (!seen.has(key)) {
        seen.add(key);
        chunks.push(value);
      }
    }
    return cleanText(chunks.join("\n"));
  }

  function getUsableSelectionText(fromMultiClick) {
    if (typeof window.getSelection !== "function") return "";
    const sel = window.getSelection();
    const raw = sel ? cleanText(sel.toString()) : "";
    if (!raw || raw.length < 12) return "";

    if (!fromMultiClick) {
      // 右键菜单或弹窗手动触发时，用户显式拖选的文字优先
      return raw;
    }

    // 关键保护：左键连点 3 次在浏览器原生会选中单个段落/单个选项行；
    // 只有当选区本身已包含完整题目（多行 + 多选项或明显题干+选项）时才视作用户主动划选
    const lines = raw.split("\n").filter(Boolean);
    const opts = countOptionMarkers(raw);
    if (lines.length >= 2 && opts.hasAB && hasStemBeforeOptions(raw)) {
      return raw;
    }
    return "";
  }

  function extractQuestionOrFallback(targetEl, strategy, options = {}) {
    const modeStrategy = strategy || settings.strategy || "auto";
    const fromMultiClick = Boolean(options.fromMultiClick);
    const clickPoint = options.clickPoint || null;

    if (modeStrategy === "force_ocr") {
      return { mode: "ocr_fallback", reason: "force_ocr" };
    }

    // 1. PDF 检测：直接回退截图 OCR
    if (isPdfDocument()) {
      return { mode: "ocr_fallback", reason: "pdf_document" };
    }

    // 2. 点击落在 Canvas / 图片题上：直接回退 OCR
    if (targetEl && targetEl.nodeType === Node.ELEMENT_NODE) {
      const tag = targetEl.tagName;
      if (tag === "CANVAS" || tag === "IMG" || tag === "SVG") {
        const parentText = targetEl.parentElement ? extractCleanInnerText(targetEl.parentElement) : "";
        if (parentText.length < 30 && modeStrategy !== "dom_only") {
          return { mode: "ocr_fallback", reason: "canvas_or_image" };
        }
      }
    }

    // 3. 显式划选文字优先（同时防止三击误选单行劫持）
    const selectedText = getUsableSelectionText(fromMultiClick);
    if (selectedText) {
      return {
        mode: "dom",
        text: selectedText.slice(0, 4200),
        reason: "dom_selection"
      };
    }

    // 4. 精准单题提取：点哪道解哪道（不爬升进多题大容器；点空白按坐标就近匹配）
    let candidateText = "";
    let extractReason = "dom_extracted";

    if (targetEl) {
      const single = findSingleQuestionFromTarget(targetEl, clickPoint);
      if (single && single.text && single.text.length >= 15) {
        candidateText = single.text;
        extractReason = "dom_single_question";
      }
    } else {
      // 无具体点击目标（如点击弹窗「立即识别」）：优先找视口中上部最聚焦的单题，避免整页多题混杂
      const focused = findNearestQuestionByPoint(null, clickPoint);
      if (focused && focused.text && focused.text.length >= 15) {
        candidateText = focused.text;
        extractReason = "dom_viewport_question";
      }
    }

    // 5. 若页面无法切分单题块，则退回当前可视区域主体 DOM 文本
    if (!candidateText || candidateText.length < 15) {
      candidateText = extractVisibleViewportText();
      extractReason = "dom_viewport_fallback";
    }

    if (candidateText.length > 4200) {
      candidateText = candidateText.slice(0, 4200);
    }

    const meaningfulLen = candidateText.replace(/\s+/g, "").length;

    // 6. 若 DOM 文本过少，或视口被 Canvas 主导且文本极少，自动回退 OCR
    if (modeStrategy !== "dom_only") {
      if (meaningfulLen < 12) {
        return { mode: "ocr_fallback", reason: "sparse_dom" };
      }
      if (meaningfulLen < 35 && hasLargeVisibleCanvasOrImage(document.body)) {
        return { mode: "ocr_fallback", reason: "canvas_dominant" };
      }
    }

    return {
      mode: "dom",
      text: candidateText,
      reason: extractReason
    };
  }

  document.addEventListener(
    "contextmenu",
    (event) => {
      lastContextTarget = event.target || null;
      lastContextPoint = { x: event.clientX, y: event.clientY };
      lastContextTime = Date.now();
    },
    true
  );

  document.addEventListener(
    "mousedown",
    (event) => {
      if (!settings.enabled) return;

      // 右击前记录目标位置并唤醒后台同步
      if (event.button === 2) {
        lastContextTarget = event.target || null;
        lastContextPoint = { x: event.clientX, y: event.clientY };
        lastContextTime = Date.now();
        pingHeartbeat();
      }

      if (!settings.trigger || !settings.trigger.enabled) return;
      const btn = mapMouseButton(event.button);
      if (btn !== settings.trigger.button) return;

      const now = performance.now();
      const cooldown = Number(settings.trigger.cooldown_ms) || 1200;
      if (lastTriggerTime > 0 && now - lastTriggerTime < cooldown) {
        return;
      }

      const maxInterval = Number(settings.trigger.max_interval_ms) || 550;
      const maxDistance = Number(settings.trigger.max_distance_px) || 18;
      const requiredClicks = Math.max(2, Number(settings.trigger.clicks) || 3);

      const pt = { x: event.clientX, y: event.clientY };

      if (anchorPoint && lastClickTime > 0) {
        const dt = now - lastClickTime;
        const dist = Math.hypot(pt.x - anchorPoint.x, pt.y - anchorPoint.y);
        if (dt <= maxInterval && dist <= maxDistance) {
          clickCount += 1;
          lastClickTime = now;
        } else {
          anchorPoint = pt;
          lastClickTime = now;
          clickCount = 1;
        }
      } else {
        anchorPoint = pt;
        lastClickTime = now;
        clickCount = 1;
      }

      if (clickCount >= requiredClicks) {
        lastTriggerTime = now;
        resetClicks();
        const extracted = extractQuestionOrFallback(event.target, settings.strategy, {
          fromMultiClick: true,
          clickPoint: pt
        });
        try {
          chrome.runtime.sendMessage({
            type: "TRIGGER_SOLVE_FROM_CONTENT",
            mode: extracted.mode,
            text: extracted.text || "",
            reason: extracted.reason || "",
            pageTitle: document.title || "",
            pageUrl: location.href || ""
          });
        } catch {
          // ignore if service worker restarting
        }
      }
    },
    true
  );

  async function writeClipboardText(text) {
    if (!text) return false;
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch {
      // fall through to execCommand fallback
    }
    try {
      const ta = document.createElement("textarea");
      ta.value = text;
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      ta.style.pointerEvents = "none";
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand("copy");
      ta.remove();
      return ok;
    } catch {
      return false;
    }
  }

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (message && message.type === "EXTRACT_PAGE_QUESTION") {
      let targetEl = null;
      let clickPoint = null;
      if (
        message.preferLastContext &&
        lastContextTarget &&
        Date.now() - lastContextTime < 60_000 &&
        lastContextTarget.isConnected !== false
      ) {
        targetEl = lastContextTarget;
        clickPoint = lastContextPoint;
      }
      const extracted = extractQuestionOrFallback(targetEl, message.strategy, {
        fromMultiClick: false,
        clickPoint
      });
      sendResponse(extracted);
      return true;
    }
    if (message && message.type === "COPY_TEXT_TO_CLIPBOARD") {
      writeClipboardText(message.text).then((ok) => sendResponse({ ok }));
      return true;
    }
    return false;
  });

  if (window.__questionToolsEnableTestHooks) {
    window.__questionToolsTestHooks = {
      extractCleanInnerText,
      isMultiQuestionContainer,
      extractQuestionOrFallback
    };
  }
})();
