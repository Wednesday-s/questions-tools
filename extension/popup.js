const enabledToggle = document.getElementById("enabledToggle");
const portInput = document.getElementById("portInput");
const tokenInput = document.getElementById("tokenInput");
const strategySelect = document.getElementById("strategySelect");
const saveBtn = document.getElementById("saveBtn");
const solveAutoBtn = document.getElementById("solveAutoBtn");
const solveOcrBtn = document.getElementById("solveOcrBtn");
const connStatus = document.getElementById("connStatus");
const feedbackMsg = document.getElementById("feedbackMsg");
const triggerHint = document.getElementById("triggerHint");

const resultCard = document.getElementById("resultCard");
const answerBadge = document.getElementById("answerBadge");
const menuBarLabel = document.getElementById("menuBarLabel");
const modeTag = document.getElementById("modeTag");
const explanationPreview = document.getElementById("explanationPreview");

const BUTTON_NAMES = {
  left: "鼠标左键",
  right: "鼠标右键",
  other: "鼠标中键"
};

function setFeedback(text, kind = "") {
  feedbackMsg.textContent = text || "";
  feedbackMsg.className = `feedback ${kind}`;
}

function renderConnection(health) {
  if (health && health.connected && health.authValid) {
    connStatus.textContent = `已连接 macOS 客户端 v${health.version || "0.1.0"}`;
    connStatus.className = "status-text ok";
  } else if (health && health.connected && !health.authValid) {
    connStatus.textContent = "端口可达，但 Token 未通过校验";
    connStatus.className = "status-text err";
  } else {
    connStatus.textContent = (health && health.reason) || "未连接 macOS 客户端";
    connStatus.className = "status-text err";
  }
}

function renderTriggerHint(trigger) {
  if (!trigger) return;
  const btnName = BUTTON_NAMES[trigger.button] || "鼠标左键";
  triggerHint.textContent = `触发：${btnName}同位置连点 ${trigger.clicks || 3} 次（与 macOS 设置同步）`;
}

function renderOutcome(outcome) {
  if (!outcome || !outcome.ok || !outcome.record) {
    if (outcome && outcome.error) {
      setFeedback(outcome.error, "err");
    }
    return;
  }

  const record = outcome.record;
  resultCard.classList.remove("hidden");
  answerBadge.textContent = record.dock_label || "?";
  answerBadge.className = record.question_type === "short_answer" ? "badge short" : "badge";
  menuBarLabel.textContent = record.menu_bar_label || record.dock_label;

  const modeLabel =
    outcome.mode === "dom"
      ? "Chrome DOM 直取"
      : `Chrome 截图回退 OCR${outcome.ocrCharCount ? ` (${outcome.ocrCharCount}字)` : ""}`;
  modeTag.textContent = `${modeLabel}${record.from_cache ? " · 命中缓存" : ""} · 已同步至 Dock`;
  explanationPreview.textContent = record.explanation || "";
}

async function init() {
  const stored = await chrome.storage.local.get(["qtSettings", "qtLastOutcome"]);
  const settings = stored.qtSettings || {};

  enabledToggle.checked = settings.enabled !== false;
  portInput.value = settings.port || 17653;
  tokenInput.value = settings.token || "";
  strategySelect.value = settings.strategy || "auto";
  if (settings.trigger) {
    renderTriggerHint(settings.trigger);
  }
  if (stored.qtLastOutcome) {
    renderOutcome(stored.qtLastOutcome);
  }

  chrome.runtime.sendMessage({ type: "POPUP_CHECK_CONNECTION" }, (health) => {
    renderConnection(health);
    chrome.storage.local.get(["qtSettings"], (s) => {
      if (s.qtSettings && s.qtSettings.trigger) {
        renderTriggerHint(s.qtSettings.trigger);
      }
    });
  });
}

async function saveCurrentSettings() {
  saveBtn.disabled = true;
  setFeedback("正在连接本地客户端…");

  const patch = {
    enabled: enabledToggle.checked,
    port: Number(portInput.value) || 17653,
    token: tokenInput.value.trim(),
    strategy: strategySelect.value
  };

  chrome.runtime.sendMessage({ type: "POPUP_SAVE_SETTINGS", patch }, (res) => {
    saveBtn.disabled = false;
    if (!res) {
      setFeedback("保存失败，请重试", "err");
      return;
    }
    renderConnection(res.health);
    if (res.settings && res.settings.trigger) {
      renderTriggerHint(res.settings.trigger);
    }
    if (res.health && res.health.connected && res.health.authValid) {
      setFeedback("连接成功，已同步 macOS 触发参数！", "ok");
    } else {
      setFeedback((res.health && res.health.reason) || "未连接，请检查 macOS 客户端是否已启动", "err");
    }
  });
}

function triggerManualSolve(forceOcr) {
  solveAutoBtn.disabled = true;
  solveOcrBtn.disabled = true;
  setFeedback(forceOcr ? "正在截图并回退 macOS Vision OCR…" : "正在识别当前标签页…");

  chrome.runtime.sendMessage({ type: "POPUP_MANUAL_SOLVE", forceOcr }, (outcome) => {
    solveAutoBtn.disabled = false;
    solveOcrBtn.disabled = false;
    if (outcome && outcome.ok) {
      setFeedback("识别完成，已静默同步到 macOS Dock 与菜单栏！", "ok");
      renderOutcome(outcome);
    } else {
      setFeedback((outcome && outcome.error) || "识别失败", "err");
    }
  });
}

saveBtn.addEventListener("click", saveCurrentSettings);
enabledToggle.addEventListener("change", saveCurrentSettings);
strategySelect.addEventListener("change", saveCurrentSettings);
solveAutoBtn.addEventListener("click", () => triggerManualSolve(false));
solveOcrBtn.addEventListener("click", () => triggerManualSolve(true));

init();
