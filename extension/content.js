// QuestionTools Chrome Extension — Content Script
// 职责：
// 1. 镜像 macOS 客户端配置的「同位置连点 N 次」触发器（默认左键连点 3 次）
// 2. 优先提取网页 DOM 题目文本；遇到图片 / Canvas / PDF / 稀疏文本时自动标记回退 OCR

(() => {
  if (window.__questionToolsInjected) return;
  window.__questionToolsInjected = true;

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
      const textLen = textLayer ? (textLayer.innerText || "").trim().length : 0;
      if (textLen < 30) return true;
    }
    return false;
  }

  function isElementVisible(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    const style = window.getComputedStyle(el);
    if (style.display === "none" || style.visibility === "hidden" || Number(style.opacity) === 0) {
      return false;
    }
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  }

  function hasLargeVisibleCanvasOrImage(container) {
    const root = container || document.body;
    if (!root) return false;
    const nodes = root.querySelectorAll("canvas, img");
    for (const node of nodes) {
      if (!isElementVisible(node)) continue;
      const rect = node.getBoundingClientRect();
      const inViewport = rect.bottom > 0 && rect.top < window.innerHeight && rect.right > 0 && rect.left < window.innerWidth;
      if (!inViewport) continue;
      if (node.tagName === "CANVAS" && rect.width >= 260 && rect.height >= 140) {
        return true;
      }
    }
    return false;
  }

  function cleanText(raw) {
    if (!raw) return "";
    return raw
      .replace(/\r\n/g, "\n")
      .split("\n")
      .map((line) => line.replace(/\s+/g, " ").trim())
      .filter((line, idx, arr) => line.length > 0 || (idx > 0 && arr[idx - 1].length > 0))
      .join("\n")
      .trim();
  }

  function looksLikeQuestionContainer(text) {
    if (!text || text.length < 18) return false;
    const hasOptionMarkers = /(?:^|\n|\s)[A-D][\.、\)）\s]/i.test(text);
    const hasQuestionCue = /[？\?]|选择|判断|简答|下列|以下|正确|错误/.test(text);
    return hasOptionMarkers || (hasQuestionCue && text.length >= 25);
  }

  function extractCleanInnerText(rootEl) {
    if (!rootEl) return "";
    const clone = rootEl.cloneNode(true);
    clone.querySelectorAll("script, style, noscript, template, nav, footer, header, aside, [aria-hidden='true']").forEach((n) => n.remove());
    return cleanText(clone.innerText || clone.textContent || "");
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
      if (parent.closest("script, style, noscript, nav, footer, aside, [aria-hidden='true']")) continue;

      const rect = parent.getBoundingClientRect();
      const inView = rect.bottom >= 0 && rect.top <= window.innerHeight && rect.right >= 0 && rect.left <= window.innerWidth;
      if (!inView) continue;

      const key = `${Math.round(rect.top / 4)}:${value}`;
      if (!seen.has(key)) {
        seen.add(key);
        chunks.push(value);
      }
    }
    return cleanText(chunks.join("\n"));
  }

  function extractQuestionOrFallback(targetEl, strategy) {
    const modeStrategy = strategy || settings.strategy || "auto";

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

    // 3. 沿点击元素向上寻找最合适的题目容器（优先包含题干 + 选项的区块）
    let candidateText = "";
    if (targetEl && targetEl.nodeType === Node.ELEMENT_NODE) {
      let el = targetEl;
      for (let depth = 0; depth < 8 && el && el !== document.body && el !== document.documentElement; depth++) {
        const text = extractCleanInnerText(el);
        if (text.length >= 20 && text.length <= 3600 && looksLikeQuestionContainer(text)) {
          candidateText = text;
          // 如果长度还偏短（可能只是单个选项），继续往上一层看看是否能包含完整题干和全部选项
          if (text.length >= 70 && /(?:^|\n|\s)A[\.、\)）\s]/i.test(text) && /(?:^|\n|\s)B[\.、\)）\s]/i.test(text)) {
            break;
          }
        }
        el = el.parentElement;
      }
    }

    // 4. 若未在点击祖先命中明确题目块，则提取当前可视区域内的主体 DOM 文本
    if (!candidateText || candidateText.length < 20) {
      candidateText = extractVisibleViewportText();
    }

    // 限制单次发给 AI 的最大长度，避免整页长文档超长
    if (candidateText.length > 4200) {
      candidateText = candidateText.slice(0, 4200);
    }

    const meaningfulLen = candidateText.replace(/\s+/g, "").length;

    // 5. 若 DOM 文本过少，或视口被 Canvas 主导且文本极少，自动回退 OCR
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
      reason: "dom_extracted"
    };
  }

  document.addEventListener(
    "mousedown",
    (event) => {
      if (!settings.enabled) return;

      // 右击前顺手唤醒一下后台同步（防止 MV3 Service Worker 休眠导致状态滞后）
      if (event.button === 2) {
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
        const extracted = extractQuestionOrFallback(event.target, settings.strategy);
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
      const extracted = extractQuestionOrFallback(null, message.strategy);
      sendResponse(extracted);
      return true;
    }
    if (message && message.type === "COPY_TEXT_TO_CLIPBOARD") {
      writeClipboardText(message.text).then((ok) => sendResponse({ ok }));
      return true;
    }
    return false;
  });
})();
