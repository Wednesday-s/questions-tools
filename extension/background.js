// QuestionTools Chrome Extension — Background Service Worker (Manifest V3)

const DEFAULT_SETTINGS = {
  enabled: true,
  port: 17653,
  token: "",
  strategy: "auto", // "auto" (DOM优先+OCR回退) | "dom_only" | "force_ocr"
  trigger: {
    enabled: true,
    button: "left",
    clicks: 3,
    max_distance_px: 18,
    max_interval_ms: 550,
    cooldown_ms: 1200
  }
};

const QUESTION_TYPE_LABELS = {
  single_choice: "单选题",
  multiple_choice: "多选题",
  true_false: "判断题",
  short_answer: "简答题",
  unknown: "未识别题型"
};

let menuRebuildQueue = Promise.resolve();

function escapeMenuTitle(text) {
  // Chrome contextMenus 会把 %s 替换为当前选中文本，必须将字面 % 转义为 %%
  return String(text || "").replace(/%/g, "%%");
}

function truncateText(text, maxChars) {
  const chars = Array.from(String(text || "").trim());
  if (chars.length <= maxChars) return chars.join("");
  return `${chars.slice(0, maxChars).join("")}…`;
}

function wrapMenuLines(text, maxCharsPerLine, maxLines) {
  const rawLines = String(text || "")
    .replace(/\r\n/g, "\n")
    .split("\n")
    .map((line) => line.replace(/\s+/g, " ").trim())
    .filter(Boolean);

  const out = [];
  for (const rawLine of rawLines) {
    const chars = Array.from(rawLine);
    let offset = 0;
    while (offset < chars.length) {
      if (out.length >= maxLines) {
        const lastIdx = out.length - 1;
        if (lastIdx >= 0 && !out[lastIdx].endsWith("…")) {
          out[lastIdx] = `${truncateText(out[lastIdx], Math.max(4, maxCharsPerLine - 1))}`;
        }
        return out;
      }
      const slice = chars.slice(offset, offset + maxCharsPerLine).join("");
      out.push(slice);
      offset += maxCharsPerLine;
    }
  }
  return out;
}

function formatModeLabel(mode) {
  if (mode === "dom") return "DOM直取";
  if (mode === "ocr_fallback") return "OCR回退";
  if (mode === "macos_sync") return "客户端同步";
  return "已识别";
}

function removeAllContextMenus() {
  return new Promise((resolve) => {
    if (!chrome.contextMenus) {
      resolve();
      return;
    }
    chrome.contextMenus.removeAll(() => {
      void chrome.runtime.lastError;
      resolve();
    });
  });
}

function createContextMenuItem(options) {
  return new Promise((resolve) => {
    if (!chrome.contextMenus) {
      resolve();
      return;
    }
    chrome.contextMenus.create(options, () => {
      void chrome.runtime.lastError;
      resolve();
    });
  });
}

function syncContextMenu(outcome, enabled) {
  menuRebuildQueue = menuRebuildQueue
    .then(async () => {
      await removeAllContextMenus();

      if (!enabled || !outcome || !outcome.ok || !outcome.record) {
        return;
      }

      const record = outcome.record;
      const answerSummary = record.menu_bar_label || `答案: ${record.dock_label || "?"}`;
      const fullQuestion = (record.extracted_question || record.recognized_question || "").trim();
      const oneLineQuestion = fullQuestion.replace(/\s+/g, " ").trim();
      const rootPreview = oneLineQuestion ? ` ｜ ${truncateText(oneLineQuestion, 24)}` : "";

      // Chrome 规则：扩展只创建 1 个顶级菜单项时，会直接显示在右键菜单一级列表中（无需额外展开）
      await createContextMenuItem({
        id: "qt-root",
        title: escapeMenuTitle(`${answerSummary}${rootPreview}`),
        contexts: ["all"]
      });

      const qTypeName = QUESTION_TYPE_LABELS[record.question_type] || "题目";
      const modeName = formatModeLabel(outcome.mode);
      const cacheTag = record.from_cache ? " · 缓存" : "";

      await createContextMenuItem({
        id: "qt-answer",
        parentId: "qt-root",
        title: escapeMenuTitle(`【答案】${answerSummary}（${qTypeName} · ${modeName}${cacheTag}）`),
        contexts: ["all"]
      });

      if (fullQuestion) {
        await createContextMenuItem({
          id: "qt-sep-question",
          parentId: "qt-root",
          type: "separator",
          contexts: ["all"]
        });

        const questionLines = wrapMenuLines(fullQuestion, 38, 10);
        for (let i = 0; i < questionLines.length; i += 1) {
          const prefix = i === 0 ? "【题目】" : "　　　　";
          await createContextMenuItem({
            id: `qt-question-${i}`,
            parentId: "qt-root",
            title: escapeMenuTitle(`${prefix}${questionLines[i]}`),
            contexts: ["all"]
          });
        }
      }

      const explanation = (record.explanation || "").trim();
      if (explanation) {
        await createContextMenuItem({
          id: "qt-sep-explanation",
          parentId: "qt-root",
          type: "separator",
          contexts: ["all"]
        });

        const explanationLines = wrapMenuLines(explanation, 38, 4);
        for (let i = 0; i < explanationLines.length; i += 1) {
          const prefix = i === 0 ? "【解析】" : "　　　　";
          await createContextMenuItem({
            id: `qt-explanation-${i}`,
            parentId: "qt-root",
            title: escapeMenuTitle(`${prefix}${explanationLines[i]}`),
            contexts: ["all"]
          });
        }
      }

      await createContextMenuItem({
        id: "qt-sep-actions",
        parentId: "qt-root",
        type: "separator",
        contexts: ["all"]
      });

      await createContextMenuItem({
        id: "qt-copy-all",
        parentId: "qt-root",
        title: "复制题目、答案与解析",
        contexts: ["all"]
      });

      await createContextMenuItem({
        id: "qt-re-solve",
        parentId: "qt-root",
        title: "重新识别当前页（跳过缓存）",
        contexts: ["all"]
      });

      await createContextMenuItem({
        id: "qt-clear-menu",
        parentId: "qt-root",
        title: "隐藏本次右键显示",
        contexts: ["all"]
      });
    })
    .catch(() => {
      // keep queue healthy
    });

  return menuRebuildQueue;
}

async function restoreContextMenuFromStorage() {
  const settings = await getSettings();
  const stored = await chrome.storage.local.get(["qtLastOutcome"]);
  await syncContextMenu(stored.qtLastOutcome || null, settings.enabled);
}

async function getSettings() {
  const stored = await chrome.storage.local.get(["qtSettings"]);
  return {
    ...DEFAULT_SETTINGS,
    ...(stored.qtSettings || {}),
    trigger: {
      ...DEFAULT_SETTINGS.trigger,
      ...((stored.qtSettings && stored.qtSettings.trigger) || {})
    }
  };
}

async function saveSettings(patch) {
  const current = await getSettings();
  const merged = {
    ...current,
    ...patch,
    trigger: {
      ...current.trigger,
      ...(patch.trigger || {})
    }
  };
  await chrome.storage.local.set({ qtSettings: merged });
  return merged;
}

function bridgeBaseUrl(settings) {
  const port = Number(settings.port) || 17653;
  return `http://127.0.0.1:${port}`;
}

async function bridgeFetch(settings, path, options = {}) {
  const headers = {
    "Content-Type": "application/json",
    "X-QT-Token": (settings.token || "").trim(),
    ...(options.headers || {})
  };
  const resp = await fetch(`${bridgeBaseUrl(settings)}${path}`, {
    ...options,
    headers
  });
  const text = await resp.text();
  let json = null;
  try {
    json = JSON.parse(text);
  } catch {
    json = { ok: false, error: text || `HTTP ${resp.status}` };
  }
  return { status: resp.status, ok: resp.ok, data: json };
}

async function syncStatusAndHeartbeat(pageInfo = null) {
  const settings = await getSettings();
  if (!settings.enabled || !settings.token.trim()) {
    if (!settings.enabled) {
      await syncContextMenu(null, false);
    }
    return { connected: false, authValid: false, reason: "未配置本地 Token 或插件已暂停" };
  }

  try {
    const health = await bridgeFetch(settings, "/health", { method: "GET" });
    if (!health.ok) {
      return { connected: false, authValid: false, reason: `HTTP ${health.status}` };
    }
    if (!health.data.auth_valid) {
      return {
        connected: true,
        authValid: false,
        version: health.data.version,
        reason: "本地 Token 不匹配，请从 QuestionTools 设置页重新复制"
      };
    }

    const status = await bridgeFetch(settings, "/v1/status", { method: "GET" });
    if (status.ok && status.data && status.data.trigger) {
      await saveSettings({ trigger: status.data.trigger });
    }

    // 若 macOS 端已有最新已识别记录且本地尚未缓存同一条，同步到右键菜单展示
    const latestRecord = status.data ? status.data.latest_record : null;
    if (latestRecord && latestRecord.id) {
      const stored = await chrome.storage.local.get(["qtLastOutcome", "qtDismissedRecordId"]);
      const currentRecord = stored.qtLastOutcome && stored.qtLastOutcome.record;
      const isDismissed = stored.qtDismissedRecordId === latestRecord.id;
      const isNewer = !currentRecord || currentRecord.id !== latestRecord.id;
      if (isNewer && !isDismissed) {
        const syncedOutcome = {
          ok: true,
          mode: "macos_sync",
          ocrCharCount: null,
          record: latestRecord,
          timestamp: Date.now()
        };
        await chrome.storage.local.set({ qtLastOutcome: syncedOutcome });
        await syncContextMenu(syncedOutcome, settings.enabled);
      }
    }

    if (pageInfo) {
      await bridgeFetch(settings, "/v1/chrome/heartbeat", {
        method: "POST",
        body: JSON.stringify({
          page_title: pageInfo.title || "",
          page_url: pageInfo.url || ""
        })
      });
    }

    return {
      connected: true,
      authValid: true,
      version: health.data.version,
      latestRecord
    };
  } catch {
    return {
      connected: false,
      authValid: false,
      reason: "未检测到运行中的 QuestionTools macOS 客户端"
    };
  }
}

async function setActionBadge(text, color) {
  try {
    await chrome.action.setBadgeText({ text: String(text || "").slice(0, 4) });
    if (color) {
      await chrome.action.setBadgeBackgroundColor({ color });
    }
  } catch {
    // ignore badge errors
  }
}

async function solveViaBridge({ mode, text, reason, pageTitle, pageUrl, tabWindowId, forceRefresh = false }) {
  const settings = await getSettings();
  if (!settings.enabled) {
    return { ok: false, error: "Chrome 插件已暂停" };
  }
  if (!settings.token.trim()) {
    await setActionBadge("KEY", "#D97706");
    return { ok: false, error: "请先在插件弹窗中填入 QuestionTools 本地 Token" };
  }

  await setActionBadge("…", "#D97706");

  try {
    let result;
    if (mode === "dom" && text && text.trim().length > 0) {
      result = await bridgeFetch(settings, "/v1/solve-dom", {
        method: "POST",
        body: JSON.stringify({
          text,
          page_title: pageTitle || "",
          page_url: pageUrl || "",
          force_refresh: forceRefresh
        })
      });
    } else {
      const dataUrl = await chrome.tabs.captureVisibleTab(tabWindowId, { format: "png" });
      result = await bridgeFetch(settings, "/v1/solve-screenshot", {
        method: "POST",
        body: JSON.stringify({
          image_base64: dataUrl,
          page_title: pageTitle || "",
          page_url: pageUrl || "",
          reason: reason || "ocr_fallback",
          force_refresh: forceRefresh
        })
      });
    }

    if (!result.ok || !result.data || !result.data.ok) {
      const errMsg = (result.data && result.data.error) || `HTTP ${result.status}`;
      await setActionBadge("!", "#DC2626");
      await chrome.storage.local.set({
        qtLastOutcome: {
          ok: false,
          error: errMsg,
          timestamp: Date.now()
        }
      });
      await syncContextMenu(null, settings.enabled);
      return { ok: false, error: errMsg };
    }

    const record = result.data.record;
    const isShort = record.question_type === "short_answer";
    await setActionBadge(record.dock_label || "OK", isShort ? "#6D28D9" : "#15803D");

    const outcome = {
      ok: true,
      mode: result.data.mode,
      ocrCharCount: result.data.ocr_char_count || null,
      record,
      timestamp: Date.now()
    };
    await chrome.storage.local.set({ qtLastOutcome: outcome, qtDismissedRecordId: null });
    await syncContextMenu(outcome, settings.enabled);
    return outcome;
  } catch (err) {
    const errMsg = err && err.message ? err.message : String(err);
    await setActionBadge("!", "#DC2626");
    await chrome.storage.local.set({
      qtLastOutcome: {
        ok: false,
        error: `本地桥接通信失败：${errMsg}`,
        timestamp: Date.now()
      }
    });
    await syncContextMenu(null, settings.enabled);
    return { ok: false, error: errMsg };
  }
}

async function handleManualTabSolve(forceOcr, forceRefresh = false) {
  const [activeTab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!activeTab || !activeTab.id) {
    return { ok: false, error: "未找到当前活跃标签页" };
  }

  const settings = await getSettings();
  const effectiveStrategy = forceOcr ? "force_ocr" : settings.strategy;

  if (effectiveStrategy === "force_ocr") {
    return solveViaBridge({
      mode: "ocr_fallback",
      reason: "manual_force_ocr",
      pageTitle: activeTab.title,
      pageUrl: activeTab.url,
      tabWindowId: activeTab.windowId,
      forceRefresh
    });
  }

  try {
    const extracted = await chrome.tabs.sendMessage(activeTab.id, {
      type: "EXTRACT_PAGE_QUESTION",
      strategy: effectiveStrategy
    });
    if (extracted && extracted.mode === "dom" && extracted.text) {
      return solveViaBridge({
        mode: "dom",
        text: extracted.text,
        pageTitle: activeTab.title,
        pageUrl: activeTab.url,
        tabWindowId: activeTab.windowId,
        forceRefresh
      });
    }
    return solveViaBridge({
      mode: "ocr_fallback",
      reason: (extracted && extracted.reason) || "dom_unavailable",
      pageTitle: activeTab.title,
      pageUrl: activeTab.url,
      tabWindowId: activeTab.windowId,
      forceRefresh
    });
  } catch {
    // 无法注入内容脚本的页面（如内置 PDF 查看器 / chrome://）自动回退截图 OCR
    return solveViaBridge({
      mode: "ocr_fallback",
      reason: "restricted_or_pdf_tab",
      pageTitle: activeTab.title,
      pageUrl: activeTab.url,
      tabWindowId: activeTab.windowId,
      forceRefresh
    });
  }
}

async function copyTextInTab(tabId, text) {
  if (!tabId || !text) return;
  try {
    await chrome.tabs.sendMessage(tabId, {
      type: "COPY_TEXT_TO_CLIPBOARD",
      text
    });
  } catch {
    // 忽略无法注入内容脚本的页面
  }
}

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  const id = String(info.menuItemId || "");

  if (id === "qt-clear-menu") {
    const stored = await chrome.storage.local.get(["qtLastOutcome"]);
    const dismissedId = stored.qtLastOutcome && stored.qtLastOutcome.record
      ? stored.qtLastOutcome.record.id
      : null;
    await chrome.storage.local.set({ qtDismissedRecordId: dismissedId });
    await syncContextMenu(null, false);
    return;
  }

  if (id === "qt-re-solve") {
    await handleManualTabSolve(false, true);
    return;
  }

  const stored = await chrome.storage.local.get(["qtLastOutcome"]);
  const record = stored.qtLastOutcome && stored.qtLastOutcome.record;
  if (!record || !tab || !tab.id) return;

  if (id === "qt-answer") {
    await copyTextInTab(tab.id, record.menu_bar_label || record.dock_label || "");
  } else if (id === "qt-copy-all" || id.startsWith("qt-question-") || id.startsWith("qt-explanation-")) {
    const questionText = record.extracted_question || record.recognized_question || "";
    const payload = `【答案】${record.menu_bar_label || record.dock_label}\n\n【题目】\n${questionText}\n\n【解析】\n${record.explanation || ""}`;
    await copyTextInTab(tab.id, payload);
  }
});

chrome.runtime.onInstalled.addListener(() => {
  chrome.alarms.create("qt-heartbeat", { periodInMinutes: 0.4 });
  restoreContextMenuFromStorage();
  syncStatusAndHeartbeat();
});

chrome.runtime.onStartup.addListener(() => {
  chrome.alarms.create("qt-heartbeat", { periodInMinutes: 0.4 });
  restoreContextMenuFromStorage();
  syncStatusAndHeartbeat();
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === "qt-heartbeat") {
    chrome.tabs.query({ active: true, lastFocusedWindow: true }, (tabs) => {
      const tab = tabs && tabs[0];
      syncStatusAndHeartbeat(tab ? { title: tab.title, url: tab.url } : null);
    });
  }
});

chrome.tabs.onActivated.addListener(({ tabId }) => {
  chrome.tabs.get(tabId, (tab) => {
    if (!chrome.runtime.lastError && tab) {
      syncStatusAndHeartbeat({ title: tab.title, url: tab.url });
    }
  });
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || !message.type) return false;

  if (message.type === "CONTENT_HEARTBEAT") {
    syncStatusAndHeartbeat({
      title: message.pageTitle || (sender.tab && sender.tab.title) || "",
      url: message.pageUrl || (sender.tab && sender.tab.url) || ""
    }).then(sendResponse);
    return true;
  }

  if (message.type === "TRIGGER_SOLVE_FROM_CONTENT") {
    solveViaBridge({
      mode: message.mode,
      text: message.text,
      reason: message.reason,
      pageTitle: message.pageTitle || (sender.tab && sender.tab.title) || "",
      pageUrl: message.pageUrl || (sender.tab && sender.tab.url) || "",
      tabWindowId: sender.tab ? sender.tab.windowId : undefined,
      forceRefresh: Boolean(message.forceRefresh)
    }).then(sendResponse);
    return true;
  }

  if (message.type === "POPUP_CHECK_CONNECTION") {
    chrome.tabs.query({ active: true, currentWindow: true }, (tabs) => {
      const tab = tabs && tabs[0];
      syncStatusAndHeartbeat(tab ? { title: tab.title, url: tab.url } : null).then(sendResponse);
    });
    return true;
  }

  if (message.type === "POPUP_SAVE_SETTINGS") {
    saveSettings(message.patch || {})
      .then(async (updated) => {
        if (!updated.enabled) {
          await syncContextMenu(null, false);
        } else {
          await restoreContextMenuFromStorage();
        }
        const health = await syncStatusAndHeartbeat();
        sendResponse({ settings: updated, health });
      });
    return true;
  }

  if (message.type === "POPUP_MANUAL_SOLVE") {
    handleManualTabSolve(Boolean(message.forceOcr)).then(sendResponse);
    return true;
  }

  return false;
});
