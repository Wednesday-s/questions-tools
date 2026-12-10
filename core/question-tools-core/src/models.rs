use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CoreHealth {
    pub version: String,
    pub status: String,
    pub message: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum)]
#[serde(rename_all = "snake_case")]
pub enum QuestionType {
    SingleChoice,
    MultipleChoice,
    TrueFalse,
    ShortAnswer,
    Unknown,
}

impl QuestionType {
    pub fn as_db_str(self) -> &'static str {
        match self {
            QuestionType::SingleChoice => "single_choice",
            QuestionType::MultipleChoice => "multiple_choice",
            QuestionType::TrueFalse => "true_false",
            QuestionType::ShortAnswer => "short_answer",
            QuestionType::Unknown => "unknown",
        }
    }

    pub fn from_str_loose(raw: &str) -> Self {
        let normalized = raw.trim().to_ascii_lowercase();
        match normalized.as_str() {
            "single_choice" | "single" | "单选" | "单选题" => QuestionType::SingleChoice,
            "multiple_choice" | "multiple" | "multi" | "多选" | "多选题" => {
                QuestionType::MultipleChoice
            }
            "true_false" | "boolean" | "judge" | "判断" | "判断题" => QuestionType::TrueFalse,
            "short_answer" | "short" | "essay" | "subjective" | "简答" | "简答题" => {
                QuestionType::ShortAnswer
            }
            _ => QuestionType::Unknown,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
#[serde(default)]
pub struct AiModelConfig {
    pub base_url: String,
    pub model: String,
    pub system_prompt: String,
    pub timeout_secs: u32,
    pub temperature: f32,
}

impl Default for AiModelConfig {
    fn default() -> Self {
        Self {
            base_url: "https://api.deepseek.com".to_string(),
            model: "deepseek-chat".to_string(),
            system_prompt: String::new(),
            timeout_secs: 30,
            temperature: 0.1,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
#[serde(default)]
pub struct AiModelProfile {
    pub id: String,
    pub name: String,
    pub enabled: bool,
    pub base_url: String,
    pub model: String,
    pub system_prompt: String,
    pub timeout_secs: u32,
    pub temperature: f32,
}

impl Default for AiModelProfile {
    fn default() -> Self {
        let base = AiModelConfig::default();
        Self {
            id: "default".to_string(),
            name: "主力模型（DeepSeek）".to_string(),
            enabled: true,
            base_url: base.base_url,
            model: base.model,
            system_prompt: base.system_prompt,
            timeout_secs: base.timeout_secs,
            temperature: base.temperature,
        }
    }
}

impl AiModelProfile {
    pub fn from_ai_config(id: impl Into<String>, name: impl Into<String>, ai: &AiModelConfig) -> Self {
        Self {
            id: id.into(),
            name: name.into(),
            enabled: true,
            base_url: ai.base_url.clone(),
            model: ai.model.clone(),
            system_prompt: ai.system_prompt.clone(),
            timeout_secs: ai.timeout_secs,
            temperature: ai.temperature,
        }
    }

    pub fn to_ai_config(&self) -> AiModelConfig {
        AiModelConfig {
            base_url: self.base_url.clone(),
            model: self.model.clone(),
            system_prompt: self.system_prompt.clone(),
            timeout_secs: self.timeout_secs,
            temperature: self.temperature,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
#[serde(default)]
pub struct AppConfig {
    pub ai: AiModelConfig,
    /// 多 AI 模型列表（按数组顺序作为优先级，前一个失败时自动降级到下一个已启用模型）
    pub ai_profiles: Vec<AiModelProfile>,
    pub trigger_enabled: bool,
    /// 同位置连点触发独立开关（可与免按键手势同时开启或单独使用）
    pub click_trigger_enabled: bool,
    /// "left" | "right" | "other"
    pub trigger_button: String,
    pub trigger_clicks: u32,
    pub trigger_max_distance_px: f64,
    pub trigger_max_interval_ms: u32,
    pub trigger_cooldown_ms: u32,
    /// 免按键鼠标轨迹手势触发配置（左右键均不按下时画圆/五角星/三角形/Z字）
    pub gesture_trigger_enabled: bool,
    /// 启用的手势类型列表："circle" | "star" | "triangle" | "z_shape"
    pub gesture_types: Vec<String>,
    pub gesture_min_size_px: f64,
    pub gesture_max_duration_ms: u32,
    /// "activeWindow" | "fullScreen" | "customRegion"
    pub capture_mode: String,
    pub enable_cache: bool,
    pub custom_region_x: Option<f64>,
    pub custom_region_y: Option<f64>,
    pub custom_region_w: Option<f64>,
    pub custom_region_h: Option<f64>,
    /// Phase 2: Chrome 插件本地 HTTP 协同桥接服务配置（仅监听 127.0.0.1）
    pub local_bridge_enabled: bool,
    pub local_bridge_port: u16,
    pub local_bridge_token: String,
}

impl Default for AppConfig {
    fn default() -> Self {
        let ai = AiModelConfig::default();
        Self {
            ai_profiles: vec![AiModelProfile::from_ai_config(
                "default",
                "主力模型（DeepSeek）",
                &ai,
            )],
            ai,
            trigger_enabled: true,
            click_trigger_enabled: true,
            trigger_button: "left".to_string(),
            trigger_clicks: 3,
            trigger_max_distance_px: 18.0,
            trigger_max_interval_ms: 550,
            trigger_cooldown_ms: 1200,
            gesture_trigger_enabled: true,
            gesture_types: vec!["circle".to_string(), "star".to_string()],
            gesture_min_size_px: 60.0,
            gesture_max_duration_ms: 2200,
            capture_mode: "activeWindow".to_string(),
            enable_cache: true,
            custom_region_x: None,
            custom_region_y: None,
            custom_region_w: None,
            custom_region_h: None,
            local_bridge_enabled: true,
            local_bridge_port: 17653,
            local_bridge_token: String::new(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SolveQuestionRequest {
    pub raw_ocr_text: String,
    pub source_app: Option<String>,
    /// 由 Swift 侧从 macOS Keychain 读取后按次传入，Rust 不将 API Key 写入普通配置文件
    pub api_key: String,
    pub force_refresh: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct QuestionRecord {
    pub id: i64,
    pub question_hash: String,
    pub question_type: QuestionType,
    /// 清洗后的完整 OCR / DOM 原文（供历史复盘与校验识别准确性）
    pub recognized_question: String,
    /// AI 提炼整理后的标准题干与选项
    pub extracted_question: String,
    /// Dock 图标大号展示文本：如 "A"、"ABD"、"✓"、"✗"、"简" 或 2-3 字核心词
    pub dock_label: String,
    /// 顶部菜单栏同步显示文本（简答题附带简短要点）
    pub menu_bar_label: String,
    /// 完整解析与核心知识点
    pub explanation: String,
    pub model_used: String,
    pub source_app: Option<String>,
    pub from_cache: bool,
    pub is_favorite: bool,
    pub created_at_epoch_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ConnectionTestResult {
    pub ok: bool,
    pub latency_ms: u64,
    pub model_reply: String,
    pub message: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BridgeStatus {
    pub running: bool,
    pub port: u16,
    pub token: String,
    pub chrome_connected: bool,
    pub last_chrome_heartbeat_epoch_ms: Option<i64>,
    pub last_chrome_trigger_epoch_ms: Option<i64>,
}
