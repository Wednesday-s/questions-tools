use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use sha2::{Digest, Sha256};

use crate::error::CoreError;
use crate::models::{AiModelProfile, AppConfig};

pub struct ConfigStore {
    config_path: PathBuf,
}

impl ConfigStore {
    pub fn new(data_dir: &Path) -> Result<Self, CoreError> {
        fs::create_dir_all(data_dir).map_err(|e| CoreError::Config {
            message: format!("无法创建配置目录 {}：{e}", data_dir.display()),
        })?;
        Ok(Self {
            config_path: data_dir.join("config.json"),
        })
    }

    pub fn load_or_default(&self) -> Result<AppConfig, CoreError> {
        let mut parsed = if !self.config_path.exists() {
            AppConfig::default()
        } else {
            let raw = fs::read_to_string(&self.config_path).map_err(|e| CoreError::Config {
                message: format!("读取配置失败：{e}"),
            })?;
            serde_json::from_str::<AppConfig>(&raw).map_err(|e| CoreError::Config {
                message: format!("解析配置文件失败：{e}"),
            })?
        };

        // 兼容旧版单模型 config.json：无 ai_profiles 时自动迁移为主力模型
        if parsed.ai_profiles.is_empty() {
            parsed.ai_profiles = vec![AiModelProfile::from_ai_config(
                "default",
                "主力模型",
                &parsed.ai,
            )];
        } else {
            for (idx, profile) in parsed.ai_profiles.iter_mut().enumerate() {
                if profile.id.trim().is_empty() {
                    profile.id = if idx == 0 {
                        "default".to_string()
                    } else {
                        format!("model-{}", idx + 1)
                    };
                }
                if profile.name.trim().is_empty() {
                    profile.name = format!("模型 {}", idx + 1);
                }
            }
        }

        // 确保本地桥接鉴权 Token 存在且持久化
        if parsed.local_bridge_token.trim().is_empty() {
            parsed.local_bridge_token = generate_local_token();
            let _ = self.save(&parsed);
        }
        if parsed.local_bridge_port < 1024 {
            parsed.local_bridge_port = 17653;
        }
        Ok(parsed)
    }

    pub fn save(&self, config: &AppConfig) -> Result<(), CoreError> {
        let mut to_save = config.clone();
        if to_save.local_bridge_token.trim().is_empty() {
            to_save.local_bridge_token = generate_local_token();
        }
        let json = serde_json::to_string_pretty(&to_save).map_err(|e| CoreError::Config {
            message: format!("序列化配置失败：{e}"),
        })?;
        let tmp_path = self.config_path.with_extension("json.tmp");
        fs::write(&tmp_path, json).map_err(|e| CoreError::Config {
            message: format!("写入临时配置文件失败：{e}"),
        })?;
        fs::rename(&tmp_path, &self.config_path).map_err(|e| CoreError::Config {
            message: format!("替换配置文件失败：{e}"),
        })?;
        Ok(())
    }
}

pub fn generate_local_token() -> String {
    let mut entropy = [0u8; 24];
    if let Ok(mut file) = fs::File::open("/dev/urandom") {
        let _ = file.read_exact(&mut entropy);
    } else {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let pid = std::process::id();
        let fallback = format!("qt-{nanos}-{pid}");
        let digest = Sha256::digest(fallback.as_bytes());
        entropy.copy_from_slice(&digest[..24]);
    }

    let mut hex = String::with_capacity(32);
    for byte in &entropy[..16] {
        use std::fmt::Write;
        let _ = write!(&mut hex, "{byte:02x}");
    }
    hex
}
