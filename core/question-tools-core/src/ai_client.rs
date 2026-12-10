use std::collections::BTreeSet;
use std::time::{Duration, Instant};

use reqwest::blocking::Client;
use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::models::{AiModelConfig, ConnectionTestResult, QuestionType};

const DEFAULT_SYSTEM_PROMPT: &str = r#"你是一个严谨、高效的学习题目解析助手。你会收到一段从屏幕 OCR 提取出的文本（可能混杂窗口菜单、页码等无关文字）。
请完成以下任务，并严格只输出一个合法 JSON 对象（不要输出多余解释或 Markdown 代码块）：
1. 从文本中识别出核心题目（包含题干与选项），忽略无关界面干扰文字；若文本中没有明显题目，也请尽量归纳核心问题。
2. 判定题型 question_type，只能取以下 5 个枚举值之一：
   - "single_choice"（单选题）
   - "multiple_choice"（多选题）
   - "true_false"（判断题）
   - "short_answer"（简答题/填空/名词解释/主观题）
   - "unknown"（无法识别为题目）
3. 给出极简结论与清晰解析：
   - dock_label：用于 macOS Dock 图标大字展示：
     * 单选题只填 1 个大写选项字母，如 "A"
     * 多选题按字母顺序拼接大写字母，如 "ABD"
     * 判断题只填 "✓"（正确）或 "✗"（错误）
     * 简答题填 "简" 或 2~3 个字的核心关键词（不超过 3 字）
   - menu_bar_label：用于顶部菜单栏同步展示（简短直观）：
     * 选择题如 "答案: A" 或 "答案: ABD"
     * 判断题如 "答案: 正确 ✓" 或 "答案: 错误 ✗"
     * 简答题如 "简: <不超过12字的核心要点>"
   - extracted_question：整理清晰后的完整题干和选项文本
   - explanation：详细的参考解析、推理过程与核心知识点（中文）

严格按以下 JSON 结构返回：
{
  "question_type": "single_choice",
  "extracted_question": "...",
  "dock_label": "A",
  "menu_bar_label": "答案: A",
  "explanation": "..."
}"#;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedAiAnswer {
    pub question_type: QuestionType,
    pub extracted_question: String,
    pub dock_label: String,
    pub menu_bar_label: String,
    pub explanation: String,
}

#[derive(Debug, Serialize)]
struct ChatCompletionRequest {
    model: String,
    temperature: f32,
    #[serde(skip_serializing_if = "Option::is_none")]
    max_tokens: Option<u32>,
    messages: Vec<ChatMessage>,
}

#[derive(Debug, Serialize, Deserialize)]
struct ChatMessage {
    role: String,
    content: String,
}

#[derive(Debug, Deserialize)]
struct ChatCompletionResponse {
    choices: Vec<ChatChoice>,
}

#[derive(Debug, Deserialize)]
struct ChatChoice {
    message: ChatChoiceMessage,
}

#[derive(Debug, Deserialize)]
struct ChatChoiceMessage {
    content: Option<String>,
}

#[derive(Debug, Deserialize)]
struct RawStructuredPayload {
    question_type: Option<String>,
    extracted_question: Option<String>,
    dock_label: Option<String>,
    short_answer: Option<String>,
    menu_bar_label: Option<String>,
    explanation: Option<String>,
}

pub fn build_chat_completions_url(base_url: &str) -> Result<String, CoreError> {
    let trimmed = base_url.trim().trim_end_matches('/');
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput {
            message: "AI Base URL 不能为空".to_string(),
        });
    }
    if !(trimmed.starts_with("http://") || trimmed.starts_with("https://")) {
        return Err(CoreError::InvalidInput {
            message: "AI Base URL 必须以 http:// 或 https:// 开头".to_string(),
        });
    }
    if trimmed.ends_with("/chat/completions") {
        Ok(trimmed.to_string())
    } else if trimmed.ends_with("/v1") {
        Ok(format!("{trimmed}/chat/completions"))
    } else {
        Ok(format!("{trimmed}/v1/chat/completions"))
    }
}

fn is_local_endpoint(endpoint: &str) -> bool {
    let lower = endpoint.trim().to_ascii_lowercase();
    lower.starts_with("http://127.0.0.1")
        || lower.starts_with("http://localhost")
        || lower.starts_with("http://[::1]")
}

pub fn solve_with_openai_compatible(
    config: &AiModelConfig,
    api_key: &str,
    cleaned_ocr_text: &str,
) -> Result<ParsedAiAnswer, CoreError> {
    let endpoint = build_chat_completions_url(&config.base_url)?;
    let key = api_key.trim();
    if key.is_empty() && !is_local_endpoint(&endpoint) {
        return Err(CoreError::InvalidInput {
            message: "尚未配置 AI API Key，请先填写 API Key".to_string(),
        });
    }
    let model = config.model.trim();
    if model.is_empty() {
        return Err(CoreError::InvalidInput {
            message: "AI 模型名称不能为空".to_string(),
        });
    }

    let system_prompt = if config.system_prompt.trim().is_empty() {
        DEFAULT_SYSTEM_PROMPT
    } else {
        config.system_prompt.trim()
    };

    let req_body = ChatCompletionRequest {
        model: model.to_string(),
        temperature: config.temperature.clamp(0.0, 2.0),
        max_tokens: None,
        messages: vec![
            ChatMessage {
                role: "system".to_string(),
                content: system_prompt.to_string(),
            },
            ChatMessage {
                role: "user".to_string(),
                content: format!(
                    "以下是屏幕 OCR 识别出的文本，请识别题目并按要求返回 JSON：\n\n{cleaned_ocr_text}"
                ),
            },
        ],
    };

    let content = send_chat_request(&endpoint, key, config.timeout_secs, &req_body)?;
    Ok(parse_structured_answer(&content, cleaned_ocr_text))
}

pub fn test_openai_compatible_connection(
    config: &AiModelConfig,
    api_key: &str,
) -> Result<ConnectionTestResult, CoreError> {
    let endpoint = build_chat_completions_url(&config.base_url)?;
    let key = api_key.trim();
    if key.is_empty() && !is_local_endpoint(&endpoint) {
        return Err(CoreError::InvalidInput {
            message: "请先输入 API Key 再测试连接".to_string(),
        });
    }
    let model = config.model.trim();
    if model.is_empty() {
        return Err(CoreError::InvalidInput {
            message: "请先填写模型名称（例如 deepseek-chat）".to_string(),
        });
    }

    let req_body = ChatCompletionRequest {
        model: model.to_string(),
        temperature: 0.0,
        max_tokens: Some(16),
        messages: vec![ChatMessage {
            role: "user".to_string(),
            content: "Reply with OK only.".to_string(),
        }],
    };

    let started = Instant::now();
    let reply = send_chat_request(&endpoint, key, config.timeout_secs.clamp(5, 30), &req_body)?;
    let latency_ms = started.elapsed().as_millis() as u64;

    Ok(ConnectionTestResult {
        ok: true,
        latency_ms,
        model_reply: reply.trim().to_string(),
        message: format!("连接成功（{} ms）", latency_ms),
    })
}

fn send_chat_request(
    endpoint: &str,
    api_key: &str,
    timeout_secs: u32,
    body: &ChatCompletionRequest,
) -> Result<String, CoreError> {
    let timeout = Duration::from_secs(u64::from(timeout_secs.clamp(5, 180)));
    let client = Client::builder()
        .timeout(timeout)
        .build()
        .map_err(|e| CoreError::Network {
            message: format!("创建 HTTP 客户端失败：{e}"),
        })?;

    let mut req = client.post(endpoint).json(body);
    if !api_key.trim().is_empty() {
        req = req.bearer_auth(api_key.trim());
    }

    let resp = req.send().map_err(|e| CoreError::Network {
        message: format!("请求 {endpoint} 失败：{e}"),
    })?;

    let status = resp.status();
    let resp_text = resp.text().map_err(|e| CoreError::Network {
        message: format!("读取响应体失败：{e}"),
    })?;

    if !status.is_success() {
        let preview = truncate_chars(&resp_text, 240);
        return Err(CoreError::ApiError {
            status_code: status.as_u16(),
            message: preview,
        });
    }

    let parsed: ChatCompletionResponse =
        serde_json::from_str(&resp_text).map_err(|e| CoreError::ParseError {
            message: format!("解析 OpenAI 兼容响应失败：{e}"),
        })?;

    let content = parsed
        .choices
        .into_iter()
        .find_map(|c| c.message.content)
        .unwrap_or_default();

    if content.trim().is_empty() {
        return Err(CoreError::ParseError {
            message: "AI 返回内容为空".to_string(),
        });
    }

    Ok(content)
}

/// 兼容纯 JSON、Markdown ```json 代码块以及带 `<think>...</think>` 思考链的模型响应，并做题型展示规范化。
pub fn parse_structured_answer(raw_content: &str, fallback_question: &str) -> ParsedAiAnswer {
    let without_think = strip_think_blocks(raw_content);
    let json_candidate = extract_json_object(&without_think);

    if let Some(json_str) = json_candidate {
        if let Ok(payload) = serde_json::from_str::<RawStructuredPayload>(json_str) {
            let qtype = payload
                .question_type
                .as_deref()
                .map(QuestionType::from_str_loose)
                .unwrap_or(QuestionType::Unknown);

            let extracted = payload
                .extracted_question
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| fallback_question.to_string());

            let raw_dock = payload
                .dock_label
                .or(payload.short_answer)
                .unwrap_or_default();
            let raw_menu = payload.menu_bar_label.unwrap_or_default();
            let explanation = payload
                .explanation
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| without_think.trim().to_string());

            let (dock_label, menu_bar_label) =
                normalize_display_labels(qtype, &raw_dock, &raw_menu, &explanation);

            return ParsedAiAnswer {
                question_type: qtype,
                extracted_question: extracted,
                dock_label,
                menu_bar_label,
                explanation,
            };
        }
    }

    // 兜底：若模型未严格返回 JSON，仍保证不会崩且有可读解析
    let cleaned = without_think.trim().to_string();
    let short_summary = truncate_chars(&cleaned.replace('\n', " "), 12);
    ParsedAiAnswer {
        question_type: QuestionType::ShortAnswer,
        extracted_question: fallback_question.to_string(),
        dock_label: "简".to_string(),
        menu_bar_label: format!("简: {short_summary}"),
        explanation: cleaned,
    }
}

fn normalize_display_labels(
    qtype: QuestionType,
    raw_dock: &str,
    raw_menu: &str,
    explanation: &str,
) -> (String, String) {
    let trimmed_dock = raw_dock.trim();
    let trimmed_menu = raw_menu.trim();

    match qtype {
        QuestionType::SingleChoice => {
            let letter = trimmed_dock
                .chars()
                .find(|c| c.is_ascii_alphabetic())
                .map(|c| c.to_ascii_uppercase().to_string())
                .unwrap_or_else(|| {
                    if trimmed_dock.is_empty() {
                        "?".to_string()
                    } else {
                        truncate_chars(trimmed_dock, 2)
                    }
                });
            let menu = if trimmed_menu.is_empty() {
                format!("答案: {letter}")
            } else {
                truncate_chars(trimmed_menu, 18)
            };
            (letter, menu)
        }
        QuestionType::MultipleChoice => {
            let letters: BTreeSet<char> = trimmed_dock
                .chars()
                .filter(|c| c.is_ascii_alphabetic())
                .map(|c| c.to_ascii_uppercase())
                .collect();
            let dock = if letters.is_empty() {
                if trimmed_dock.is_empty() {
                    "?".to_string()
                } else {
                    truncate_chars(trimmed_dock, 4)
                }
            } else {
                letters.into_iter().collect()
            };
            let menu = if trimmed_menu.is_empty() {
                format!("答案: {dock}")
            } else {
                truncate_chars(trimmed_menu, 18)
            };
            (dock, menu)
        }
        QuestionType::TrueFalse => {
            let lower = trimmed_dock.to_ascii_lowercase();
            let is_true = matches!(
                lower.as_str(),
                "✓" | "✔" | "√" | "t" | "true" | "yes" | "y" | "对" | "正确" | "是"
            ) || trimmed_dock.contains('对')
                || trimmed_dock.contains("正确")
                || trimmed_dock.contains('✓')
                || trimmed_dock.contains('√');
            let is_false = matches!(
                lower.as_str(),
                "✗" | "✘" | "×" | "x" | "f" | "false" | "no" | "n" | "错" | "错误" | "否"
            ) || trimmed_dock.contains('错')
                || trimmed_dock.contains('✗')
                || trimmed_dock.contains('×');

            let (dock, default_menu) = if is_true && !is_false {
                ("✓".to_string(), "答案: 正确 ✓".to_string())
            } else if is_false {
                ("✗".to_string(), "答案: 错误 ✗".to_string())
            } else {
                ("?".to_string(), "答案: 待确认".to_string())
            };
            let menu = if trimmed_menu.is_empty() {
                default_menu
            } else {
                truncate_chars(trimmed_menu, 18)
            };
            (dock, menu)
        }
        QuestionType::ShortAnswer => {
            let dock = if trimmed_dock.is_empty() {
                "简".to_string()
            } else if trimmed_dock.chars().count() <= 3 {
                trimmed_dock.to_string()
            } else {
                "简".to_string()
            };
            let menu = if !trimmed_menu.is_empty() {
                truncate_chars(trimmed_menu, 18)
            } else {
                let first_line = explanation.lines().next().unwrap_or("点击查看解析").trim();
                format!("简: {}", truncate_chars(first_line, 12))
            };
            (dock, menu)
        }
        QuestionType::Unknown => {
            let dock = if trimmed_dock.is_empty() {
                "?".to_string()
            } else {
                truncate_chars(trimmed_dock, 3)
            };
            let menu = if trimmed_menu.is_empty() {
                "QT · 未识别题型".to_string()
            } else {
                truncate_chars(trimmed_menu, 18)
            };
            (dock, menu)
        }
    }
}

fn strip_think_blocks(text: &str) -> String {
    let mut result = text.to_string();
    while let Some(start) = result.find("<think>") {
        if let Some(rel_end) = result[start..].find("</think>") {
            let end = start + rel_end + "</think>".len();
            result.replace_range(start..end, "");
        } else {
            break;
        }
    }
    result
}

fn extract_json_object(text: &str) -> Option<&str> {
    let trimmed = text.trim();
    if trimmed.starts_with('{') && trimmed.ends_with('}') {
        return Some(trimmed);
    }
    let start = trimmed.find('{')?;
    let end = trimmed.rfind('}')?;
    if end > start {
        Some(&trimmed[start..=end])
    } else {
        None
    }
}

fn truncate_chars(text: &str, max_chars: usize) -> String {
    let mut out = String::new();
    for (idx, ch) in text.chars().enumerate() {
        if idx >= max_chars {
            out.push('…');
            break;
        }
        out.push(ch);
    }
    out
}
