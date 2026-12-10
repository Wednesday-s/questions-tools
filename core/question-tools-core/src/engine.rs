use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use crate::ai_client::{solve_with_openai_compatible, test_openai_compatible_connection};
use crate::config_store::{generate_local_token, ConfigStore};
use crate::error::CoreError;
use crate::local_bridge::{start_bridge_server, BridgeDelegate, BridgeRuntime, BridgeTelemetry};
use crate::models::{
    AiModelConfig, AiModelProfile, AppConfig, BridgeStatus, ConnectionTestResult, QuestionRecord,
    SolveQuestionRequest,
};
use crate::ocr_clean::{clean_ocr_text, compute_question_hash};
use crate::storage::{NewQuestionRecord, Storage};

#[derive(uniffi::Object)]
pub struct QuestionEngine {
    config_store: ConfigStore,
    config: Mutex<AppConfig>,
    storage: Mutex<Storage>,
    runtime_api_key: Mutex<String>,
    runtime_api_keys: Mutex<HashMap<String, String>>,
    bridge_runtime: Mutex<Option<BridgeRuntime>>,
    bridge_telemetry: BridgeTelemetry,
}

impl QuestionEngine {
    pub(crate) fn runtime_api_key(&self) -> String {
        self.runtime_api_key
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }

    pub(crate) fn resolve_api_key_for_profile(
        &self,
        profile: &AiModelProfile,
        request_fallback_key: &str,
        is_primary: bool,
    ) -> String {
        if let Ok(guard) = self.runtime_api_keys.lock() {
            if let Some(found) = guard.get(&profile.id) {
                let trimmed = found.trim();
                if !trimmed.is_empty() {
                    return trimmed.to_string();
                }
            }
        }
        if profile.id == "default" || is_primary {
            let req_trimmed = request_fallback_key.trim();
            if !req_trimmed.is_empty() {
                return req_trimmed.to_string();
            }
            let legacy = self.runtime_api_key();
            if !legacy.trim().is_empty() {
                return legacy.trim().to_string();
            }
        }
        String::new()
    }

    pub(crate) fn bridge_telemetry(&self) -> &BridgeTelemetry {
        &self.bridge_telemetry
    }

    pub(crate) fn solve_question_with_mode(
        &self,
        request: SolveQuestionRequest,
        mode: &str,
    ) -> Result<QuestionRecord, CoreError> {
        let cleaned = clean_ocr_text(&request.raw_ocr_text);
        if cleaned.is_empty() {
            return Err(CoreError::InvalidInput {
                message: "识别到的题目文本为空".to_string(),
            });
        }

        let question_hash = compute_question_hash(&cleaned);
        let cfg = self.get_config();

        if cfg.enable_cache && !request.force_refresh {
            let guard = self.storage.lock().map_err(|_| CoreError::Storage {
                message: "数据库锁异常".to_string(),
            })?;
            if let Some(mut cached) = guard.find_cached_by_hash(&question_hash)? {
                cached.recognized_question = cleaned;
                self.bridge_telemetry
                    .publish_record_solved(cached.clone(), mode);
                return Ok(cached);
            }
        }

        // 按优先级顺序执行多模型调用与失败自动降级（A 失败 → B → C）
        let candidates: Vec<AiModelProfile> = if cfg.ai_profiles.is_empty() {
            vec![AiModelProfile::from_ai_config(
                "default",
                "主力模型",
                &cfg.ai,
            )]
        } else {
            cfg.ai_profiles
                .iter()
                .filter(|p| p.enabled)
                .cloned()
                .collect()
        };

        if candidates.is_empty() {
            return Err(CoreError::InvalidInput {
                message: "当前没有已启用的 AI 模型，请前往「AI 模型」页面至少启用一个模型。"
                    .to_string(),
            });
        }

        let mut failures: Vec<String> = Vec::new();
        let mut failed_names: Vec<String> = Vec::new();
        let mut solved: Option<(crate::ai_client::ParsedAiAnswer, String)> = None;

        for (idx, profile) in candidates.iter().enumerate() {
            let api_key =
                self.resolve_api_key_for_profile(profile, &request.api_key, idx == 0);
            let model_cfg = profile.to_ai_config();
            match solve_with_openai_compatible(&model_cfg, &api_key, &cleaned) {
                Ok(parsed) => {
                    let display_name = if profile.model.trim().is_empty() {
                        profile.name.trim().to_string()
                    } else {
                        profile.model.trim().to_string()
                    };
                    let model_used = if failed_names.is_empty() {
                        display_name
                    } else {
                        format!("{display_name} (降级自 {})", failed_names.join("→"))
                    };
                    solved = Some((parsed, model_used));
                    break;
                }
                Err(err) => {
                    let label = if profile.name.trim().is_empty() {
                        profile.model.trim().to_string()
                    } else {
                        profile.name.trim().to_string()
                    };
                    failed_names.push(label.clone());
                    failures.push(format!("• {label}（{}）：{err}", profile.model.trim()));
                }
            }
        }

        let (parsed, model_used) = match solved {
            Some(v) => v,
            None => {
                return Err(CoreError::Network {
                    message: format!(
                        "全部 {} 个已启用模型均调用失败：\n{}",
                        candidates.len(),
                        failures.join("\n")
                    ),
                });
            }
        };

        let guard = self.storage.lock().map_err(|_| CoreError::Storage {
            message: "数据库锁异常".to_string(),
        })?;
        let record = guard.insert(NewQuestionRecord {
            question_hash: &question_hash,
            question_type: parsed.question_type,
            recognized_question: &cleaned,
            extracted_question: &parsed.extracted_question,
            dock_label: &parsed.dock_label,
            menu_bar_label: &parsed.menu_bar_label,
            explanation: &parsed.explanation,
            model_used: &model_used,
            source_app: request.source_app.as_deref(),
        })?;
        self.bridge_telemetry
            .publish_record_solved(record.clone(), mode);
        Ok(record)
    }
}

#[uniffi::export]
impl QuestionEngine {
    #[uniffi::constructor]
    pub fn new(data_dir: String) -> Result<Arc<Self>, CoreError> {
        let dir = PathBuf::from(data_dir.trim());
        if dir.as_os_str().is_empty() {
            return Err(CoreError::InvalidInput {
                message: "data_dir 不能为空".to_string(),
            });
        }

        let config_store = ConfigStore::new(&dir)?;
        let loaded_config = config_store.load_or_default()?;
        let storage = Storage::open(&dir)?;

        Ok(Arc::new(Self {
            config_store,
            config: Mutex::new(loaded_config),
            storage: Mutex::new(storage),
            runtime_api_key: Mutex::new(String::new()),
            runtime_api_keys: Mutex::new(HashMap::new()),
            bridge_runtime: Mutex::new(None),
            bridge_telemetry: BridgeTelemetry::default(),
        }))
    }

    pub fn get_config(&self) -> AppConfig {
        self.config
            .lock()
            .map(|guard| guard.clone())
            .unwrap_or_default()
    }

    pub fn save_config(&self, config: AppConfig) -> Result<(), CoreError> {
        let old_cfg = self.get_config();
        let mut normalized = config;

        if normalized.ai_profiles.is_empty() {
            normalized.ai_profiles = vec![AiModelProfile::from_ai_config(
                "default",
                "主力模型",
                &normalized.ai,
            )];
        } else if normalized.ai_profiles == old_cfg.ai_profiles && normalized.ai != old_cfg.ai {
            // 兼容旧调用方直接修改 cfg.ai 的场景
            if let Some(first) = normalized.ai_profiles.first_mut() {
                first.base_url = normalized.ai.base_url.clone();
                first.model = normalized.ai.model.clone();
                first.system_prompt = normalized.ai.system_prompt.clone();
                first.timeout_secs = normalized.ai.timeout_secs;
                first.temperature = normalized.ai.temperature;
            }
        } else if let Some(primary) = normalized
            .ai_profiles
            .iter()
            .find(|p| p.enabled)
            .or_else(|| normalized.ai_profiles.first())
        {
            normalized.ai = primary.to_ai_config();
        }

        if normalized.local_bridge_token.trim().is_empty() {
            normalized.local_bridge_token = old_cfg.local_bridge_token;
            if normalized.local_bridge_token.trim().is_empty() {
                normalized.local_bridge_token = generate_local_token();
            }
        }
        self.config_store.save(&normalized)?;
        let mut guard = self.config.lock().map_err(|_| CoreError::Config {
            message: "配置锁异常".to_string(),
        })?;
        *guard = normalized;
        Ok(())
    }

    /// 将 Swift Keychain 中读取的默认 API Key 缓存在内存中（绝不写入配置文件）。
    pub fn set_runtime_api_key(&self, api_key: String) {
        let trimmed = api_key.trim().to_string();
        if let Ok(mut guard) = self.runtime_api_key.lock() {
            *guard = trimmed.clone();
        }
        if let Ok(mut map) = self.runtime_api_keys.lock() {
            if !trimmed.is_empty() {
                map.entry("default".to_string()).or_insert(trimmed);
            }
        }
    }

    /// 批量更新多模型运行时 API Key 映射（profile_id -> api_key），仅驻留内存不落盘。
    pub fn set_runtime_api_keys(&self, api_keys: HashMap<String, String>) {
        let cleaned: HashMap<String, String> = api_keys
            .into_iter()
            .map(|(k, v)| (k, v.trim().to_string()))
            .collect();
        if let Some(default_key) = cleaned.get("default") {
            if let Ok(mut guard) = self.runtime_api_key.lock() {
                *guard = default_key.clone();
            }
        }
        if let Ok(mut map) = self.runtime_api_keys.lock() {
            *map = cleaned;
        }
    }

    pub fn start_local_bridge(
        self: Arc<Self>,
        delegate: Box<dyn BridgeDelegate>,
    ) -> Result<BridgeStatus, CoreError> {
        self.stop_local_bridge();
        let cfg = self.get_config();
        let delegate_arc: Arc<dyn BridgeDelegate> = Arc::from(delegate);
        let runtime = start_bridge_server(Arc::clone(&self), cfg.local_bridge_port, delegate_arc)?;
        let actual_port = runtime.port;

        if let Ok(mut guard) = self.bridge_runtime.lock() {
            *guard = Some(runtime);
        }

        Ok(BridgeStatus {
            running: true,
            port: actual_port,
            token: cfg.local_bridge_token,
            chrome_connected: self.bridge_telemetry.is_chrome_active(35),
            last_chrome_heartbeat_epoch_ms: self.bridge_telemetry.last_heartbeat(),
            last_chrome_trigger_epoch_ms: self.bridge_telemetry.last_trigger(),
        })
    }

    pub fn stop_local_bridge(&self) {
        if let Ok(mut guard) = self.bridge_runtime.lock() {
            if let Some(mut runtime) = guard.take() {
                runtime.stop();
            }
        }
    }

    pub fn get_bridge_status(&self) -> BridgeStatus {
        let cfg = self.get_config();
        let (running, port) = self
            .bridge_runtime
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|r| (true, r.port)))
            .unwrap_or((false, cfg.local_bridge_port));

        BridgeStatus {
            running,
            port,
            token: cfg.local_bridge_token,
            chrome_connected: self.bridge_telemetry.is_chrome_active(35),
            last_chrome_heartbeat_epoch_ms: self.bridge_telemetry.last_heartbeat(),
            last_chrome_trigger_epoch_ms: self.bridge_telemetry.last_trigger(),
        }
    }

    pub fn regenerate_bridge_token(&self) -> Result<String, CoreError> {
        let mut cfg = self.get_config();
        let new_token = generate_local_token();
        cfg.local_bridge_token = new_token.clone();
        self.save_config(cfg)?;
        Ok(new_token)
    }

    pub fn is_chrome_extension_active(&self, max_age_secs: u64) -> bool {
        self.bridge_telemetry.is_chrome_active(max_age_secs)
    }

    pub fn has_recent_chrome_trigger(&self, window_ms: u64) -> bool {
        self.bridge_telemetry.has_recent_trigger(window_ms)
    }

    pub fn notify_solving_started(&self, mode: String) {
        self.bridge_telemetry.publish_solving_started(&mode);
    }

    pub fn notify_solving_error(&self, message: String) {
        self.bridge_telemetry.publish_error(&message);
    }

    pub fn solve_question(&self, request: SolveQuestionRequest) -> Result<QuestionRecord, CoreError> {
        self.solve_question_with_mode(request, "macos_sync")
    }

    pub fn test_ai_connection(
        &self,
        ai_config: AiModelConfig,
        api_key: String,
    ) -> Result<ConnectionTestResult, CoreError> {
        test_openai_compatible_connection(&ai_config, &api_key)
    }

    pub fn list_history(
        &self,
        limit: u32,
        offset: u32,
        search_query: Option<String>,
        favorites_only: bool,
    ) -> Result<Vec<QuestionRecord>, CoreError> {
        let guard = self.storage.lock().map_err(|_| CoreError::Storage {
            message: "数据库锁异常".to_string(),
        })?;
        guard.list_history(limit, offset, search_query.as_deref(), favorites_only)
    }

    pub fn set_favorite(&self, id: i64, is_favorite: bool) -> Result<(), CoreError> {
        let guard = self.storage.lock().map_err(|_| CoreError::Storage {
            message: "数据库锁异常".to_string(),
        })?;
        guard.set_favorite(id, is_favorite)
    }

    pub fn delete_history_item(&self, id: i64) -> Result<(), CoreError> {
        let guard = self.storage.lock().map_err(|_| CoreError::Storage {
            message: "数据库锁异常".to_string(),
        })?;
        guard.delete(id)
    }

    pub fn clear_history(&self, keep_favorites: bool) -> Result<u64, CoreError> {
        let guard = self.storage.lock().map_err(|_| CoreError::Storage {
            message: "数据库锁异常".to_string(),
        })?;
        guard.clear(keep_favorites)
    }
}
