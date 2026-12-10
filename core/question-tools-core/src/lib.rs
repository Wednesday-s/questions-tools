mod ai_client;
mod config_store;
mod engine;
mod error;
mod local_bridge;
mod models;
mod ocr_clean;
mod storage;

uniffi::setup_scaffolding!();

pub use engine::QuestionEngine;
pub use error::CoreError;
pub use local_bridge::BridgeDelegate;
pub use models::{
    AiModelConfig, AiModelProfile, AppConfig, BridgeStatus, ConnectionTestResult, CoreHealth,
    QuestionRecord, QuestionType, SolveQuestionRequest,
};

#[uniffi::export]
pub fn core_health_check() -> CoreHealth {
    CoreHealth {
        version: env!("CARGO_PKG_VERSION").to_string(),
        status: "ok".to_string(),
        message: "Rust core connected via UniFFI".to_string(),
    }
}

#[uniffi::export]
pub fn normalize_ocr_text(raw_text: String) -> String {
    ocr_clean::clean_ocr_text(&raw_text)
}

#[uniffi::export]
pub fn hash_question_text(raw_text: String) -> String {
    let cleaned = ocr_clean::clean_ocr_text(&raw_text);
    ocr_clean::compute_question_hash(&cleaned)
}

#[uniffi::export]
pub fn default_app_config() -> AppConfig {
    AppConfig::default()
}

#[cfg(test)]
mod tests {
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex};
    use std::thread;

    use base64::Engine as _;
    use tempfile::tempdir;

    use super::*;
    use crate::ai_client::{build_chat_completions_url, parse_structured_answer};

    #[test]
    fn health_check_returns_ok() {
        let health = core_health_check();
        assert_eq!(health.status, "ok");
        assert_eq!(health.version, "0.1.0");
    }

    #[test]
    fn normalize_ocr_text_preserves_question_lines() {
        let raw = "  \n  1. 下列关于 Rust 所有权的说法，正确的是？  \r\n\r\n\r\n  A.   每个值都有一个所有者 \n  B. 同一时刻可以有多个可变引用 \n  ";
        let normalized = normalize_ocr_text(raw.to_string());
        assert_eq!(
            normalized,
            "1. 下列关于 Rust 所有权的说法，正确的是？\n\nA. 每个值都有一个所有者\nB. 同一时刻可以有多个可变引用"
        );
    }

    #[test]
    fn question_hash_ignores_punctuation_and_whitespace_jitter() {
        let h1 = hash_question_text("1. 什么是所有权？\nA. 唯一所有者\nB. 共享可变".to_string());
        let h2 = hash_question_text("1、什么是所有权?\n  A: 唯一所有者   B，共享可变 ".to_string());
        assert_eq!(h1, h2);
        assert_eq!(h1.len(), 64);
    }

    #[test]
    fn chat_completions_url_handles_variants() {
        assert_eq!(
            build_chat_completions_url("https://api.deepseek.com").unwrap(),
            "https://api.deepseek.com/v1/chat/completions"
        );
        assert_eq!(
            build_chat_completions_url("https://api.deepseek.com/v1/").unwrap(),
            "https://api.deepseek.com/v1/chat/completions"
        );
        assert_eq!(
            build_chat_completions_url("https://proxy.example.com/v1/chat/completions").unwrap(),
            "https://proxy.example.com/v1/chat/completions"
        );
        assert!(build_chat_completions_url("invalid-url").is_err());
    }

    #[test]
    fn parse_structured_answer_handles_fenced_and_think_tags() {
        let raw = r#"<think>分析题干中多选题选项...</think>
```json
{
  "question_type": "multiple_choice",
  "extracted_question": "多选测试题",
  "dock_label": "d, a, b",
  "menu_bar_label": "",
  "explanation": "A、B、D 均正确。"
}
```"#;
        let parsed = parse_structured_answer(raw, "fallback");
        assert_eq!(parsed.question_type, QuestionType::MultipleChoice);
        assert_eq!(parsed.dock_label, "ABD");
        assert_eq!(parsed.menu_bar_label, "答案: ABD");
        assert_eq!(parsed.extracted_question, "多选测试题");

        let tf_raw = r#"{"question_type":"true_false","dock_label":"错误","explanation":"表述有误"}"#;
        let tf = parse_structured_answer(tf_raw, "判断题");
        assert_eq!(tf.question_type, QuestionType::TrueFalse);
        assert_eq!(tf.dock_label, "✗");
        assert_eq!(tf.menu_bar_label, "答案: 错误 ✗");

        let sa_raw = r#"{"question_type":"short_answer","dock_label":"很长的一段简答题结论","menu_bar_label":"简: RAII自动释放内存","explanation":"详细解释..."}"#;
        let sa = parse_structured_answer(sa_raw, "简答题");
        assert_eq!(sa.question_type, QuestionType::ShortAnswer);
        assert_eq!(sa.dock_label, "简");
        assert_eq!(sa.menu_bar_label, "简: RAII自动释放内存");
    }

    #[test]
    fn engine_persists_config_and_caches_mock_ai_responses_and_history_crud() {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind mock server");
        let addr = listener.local_addr().unwrap();
        let hit_count = Arc::new(AtomicUsize::new(0));
        let hit_count_server = Arc::clone(&hit_count);

        let server = thread::spawn(move || {
            for stream in listener.incoming().take(2) {
                let mut stream = stream.expect("accept");
                let mut buf = [0u8; 4096];
                let _ = stream.read(&mut buf);
                hit_count_server.fetch_add(1, Ordering::SeqCst);

                let body = serde_json::json!({
                    "choices": [{
                        "message": {
                            "content": "{\"question_type\":\"single_choice\",\"extracted_question\":\"1. Rust 中默认变量是？ A. 不可变 B. 可变\",\"dock_label\":\"a\",\"menu_bar_label\":\"答案: A\",\"explanation\":\"Rust 变量默认不可变，需要加 mut 才可变。\"}"
                        }
                    }]
                })
                .to_string();

                let response = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body.len(),
                    body
                );
                stream.write_all(response.as_bytes()).unwrap();
                stream.flush().unwrap();
            }
        });

        let dir = tempdir().unwrap();
        let dir_str = dir.path().to_string_lossy().to_string();
        let engine = QuestionEngine::new(dir_str.clone()).unwrap();

        let mut cfg = engine.get_config();
        cfg.ai.base_url = format!("http://{addr}");
        cfg.ai.model = "deepseek-chat".to_string();
        cfg.trigger_clicks = 3;
        engine.save_config(cfg.clone()).unwrap();

        let reloaded = QuestionEngine::new(dir_str).unwrap();
        assert_eq!(reloaded.get_config().ai.base_url, format!("http://{addr}"));
        assert_eq!(reloaded.get_config().trigger_clicks, 3);
        assert!(!reloaded.get_config().local_bridge_token.is_empty());

        let r1 = reloaded
            .solve_question(SolveQuestionRequest {
                raw_ocr_text: "1. Rust 中默认变量是？\nA. 不可变\nB. 可变".to_string(),
                source_app: Some("Chrome".to_string()),
                api_key: "sk-test".to_string(),
                force_refresh: false,
            })
            .unwrap();
        assert!(!r1.from_cache);
        assert_eq!(r1.dock_label, "A");
        assert_eq!(r1.menu_bar_label, "答案: A");
        assert_eq!(hit_count.load(Ordering::SeqCst), 1);

        let r2 = reloaded
            .solve_question(SolveQuestionRequest {
                raw_ocr_text: "1、Rust 中默认变量是?\nA: 不可变 B: 可变".to_string(),
                source_app: Some("Chrome".to_string()),
                api_key: "sk-test".to_string(),
                force_refresh: false,
            })
            .unwrap();
        assert!(r2.from_cache);
        assert_eq!(r2.dock_label, "A");
        assert_eq!(hit_count.load(Ordering::SeqCst), 1);

        let r3 = reloaded
            .solve_question(SolveQuestionRequest {
                raw_ocr_text: "1. Rust 中默认变量是？\nA. 不可变\nB. 可变".to_string(),
                source_app: Some("Chrome".to_string()),
                api_key: "sk-test".to_string(),
                force_refresh: true,
            })
            .unwrap();
        assert!(!r3.from_cache);
        assert_eq!(hit_count.load(Ordering::SeqCst), 2);

        reloaded.set_favorite(r1.id, true).unwrap();
        let favs = reloaded.list_history(20, 0, None, true).unwrap();
        assert_eq!(favs.len(), 1);
        assert_eq!(favs[0].id, r1.id);

        let searched = reloaded
            .list_history(20, 0, Some("不可变".to_string()), false)
            .unwrap();
        assert_eq!(searched.len(), 2);

        let deleted = reloaded.clear_history(true).unwrap();
        assert_eq!(deleted, 1);
        let remaining = reloaded.list_history(20, 0, None, false).unwrap();
        assert_eq!(remaining.len(), 1);
        assert!(remaining[0].is_favorite);

        server.join().unwrap();
    }

    struct MockBridgeDelegate {
        solved_labels: Arc<Mutex<Vec<String>>>,
        ocr_calls: Arc<AtomicUsize>,
    }

    impl BridgeDelegate for MockBridgeDelegate {
        fn on_bridge_solving_started(&self, _source_label: String, _mode_label: String) {}
        fn on_bridge_record_solved(&self, record: QuestionRecord, _mode_label: String) {
            self.solved_labels.lock().unwrap().push(record.dock_label);
        }
        fn on_bridge_error(&self, _message: String) {}
        fn on_chrome_heartbeat(&self, _page_title: String, _page_url: String) {}
        fn recognize_png_ocr(&self, png_bytes: Vec<u8>) -> Result<String, CoreError> {
            assert_eq!(png_bytes, b"fake-png-bytes");
            self.ocr_calls.fetch_add(1, Ordering::SeqCst);
            Ok("2. 判断题：TCP 是无连接协议？".to_string())
        }
    }

    #[test]
    fn local_http_bridge_handles_auth_dom_and_ocr_fallback() {
        let ai_listener = TcpListener::bind("127.0.0.1:0").expect("bind mock ai");
        let ai_addr = ai_listener.local_addr().unwrap();

        let ai_server = thread::spawn(move || {
            for (idx, stream) in ai_listener.incoming().take(2).enumerate() {
                let mut stream = stream.expect("accept");
                let mut buf = [0u8; 4096];
                let _ = stream.read(&mut buf);

                let content = if idx == 0 {
                    "{\"question_type\":\"single_choice\",\"extracted_question\":\"1. DOM 题\",\"dock_label\":\"C\",\"menu_bar_label\":\"答案: C\",\"explanation\":\"DOM直取解析\"}"
                } else {
                    "{\"question_type\":\"true_false\",\"extracted_question\":\"2. TCP 是无连接协议？\",\"dock_label\":\"错误\",\"menu_bar_label\":\"答案: 错误 ✗\",\"explanation\":\"TCP 是面向连接的可靠传输协议。\"}"
                };

                let body = serde_json::json!({
                    "choices": [{ "message": { "content": content } }]
                })
                .to_string();
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body.len(),
                    body
                );
                stream.write_all(resp.as_bytes()).unwrap();
                stream.flush().unwrap();
            }
        });

        let dir = tempdir().unwrap();
        let engine = QuestionEngine::new(dir.path().to_string_lossy().to_string()).unwrap();
        let mut cfg = engine.get_config();
        cfg.ai.base_url = format!("http://{ai_addr}");
        cfg.local_bridge_port = 0; // 让操作系统分配空闲测试端口
        engine.save_config(cfg).unwrap();
        engine.set_runtime_api_key("sk-bridge-test".to_string());

        let solved_labels = Arc::new(Mutex::new(Vec::new()));
        let ocr_calls = Arc::new(AtomicUsize::new(0));
        let status = Arc::clone(&engine)
            .start_local_bridge(Box::new(MockBridgeDelegate {
                solved_labels: Arc::clone(&solved_labels),
                ocr_calls: Arc::clone(&ocr_calls),
            }))
            .unwrap();

        assert!(status.running);
        assert!(status.port > 0);
        let base = format!("http://127.0.0.1:{}", status.port);
        let client = reqwest::blocking::Client::new();

        // 1. 错误 Token 必须被 401 拒绝
        let unauth = client
            .get(format!("{base}/v1/status"))
            .header("X-QT-Token", "wrong-token")
            .send()
            .unwrap();
        assert_eq!(unauth.status().as_u16(), 401);

        // 2. /health 校验 Token 有效
        let health: serde_json::Value = client
            .get(format!("{base}/health"))
            .header("X-QT-Token", &status.token)
            .send()
            .unwrap()
            .json()
            .unwrap();
        assert_eq!(health["auth_valid"], true);

        // 3. 心跳激活 Chrome 连接态
        let hb = client
            .post(format!("{base}/v1/chrome/heartbeat"))
            .header("X-QT-Token", &status.token)
            .json(&serde_json::json!({"page_title": "在线测验", "page_url": "https://example.com/quiz"}))
            .send()
            .unwrap();
        assert_eq!(hb.status().as_u16(), 200);
        assert!(engine.is_chrome_extension_active(30));

        // 4. DOM 直取求解
        let dom_resp: serde_json::Value = client
            .post(format!("{base}/v1/solve-dom"))
            .header("X-QT-Token", &status.token)
            .json(&serde_json::json!({
                "text": "1. DOM 题目 A. 1 B. 2 C. 3",
                "page_title": "刷题页",
                "page_url": "https://example.com/q1"
            }))
            .send()
            .unwrap()
            .json()
            .unwrap();
        assert_eq!(dom_resp["ok"], true);
        assert_eq!(dom_resp["mode"], "dom");
        assert_eq!(dom_resp["record"]["dock_label"], "C");
        assert!(engine.has_recent_chrome_trigger(5000));

        // 5. Canvas/PDF 截图回退 OCR 求解
        let encoded = format!(
            "data:image/png;base64,{}",
            base64::engine::general_purpose::STANDARD.encode(b"fake-png-bytes")
        );
        let ocr_resp: serde_json::Value = client
            .post(format!("{base}/v1/solve-screenshot"))
            .header("X-QT-Token", &status.token)
            .json(&serde_json::json!({
                "image_base64": encoded,
                "page_title": "PDF 试卷",
                "reason": "pdf_document"
            }))
            .send()
            .unwrap()
            .json()
            .unwrap();
        assert_eq!(ocr_resp["ok"], true);
        assert_eq!(ocr_resp["mode"], "ocr_fallback");
        assert_eq!(ocr_resp["record"]["dock_label"], "✗");
        assert_eq!(ocr_calls.load(Ordering::SeqCst), 1);

        assert_eq!(*solved_labels.lock().unwrap(), vec!["C".to_string(), "✗".to_string()]);

        // 6. 验证 /v1/events/wait 长轮询在状态变化时毫秒级立即唤醒（而非等超时）
        let current_rev = ocr_resp["revision"].as_u64().unwrap();
        let wait_url = format!("{base}/v1/events/wait?since={current_rev}&timeout_ms=5000");
        let token_clone = status.token.clone();
        let waiter = thread::spawn(move || {
            let started = std::time::Instant::now();
            let resp: serde_json::Value = reqwest::blocking::Client::new()
                .get(wait_url)
                .header("X-QT-Token", token_clone)
                .send()
                .unwrap()
                .json()
                .unwrap();
            (started.elapsed(), resp)
        });

        thread::sleep(std::time::Duration::from_millis(60));
        engine.notify_solving_started("macos_sync".to_string());

        let (elapsed, event_resp) = waiter.join().unwrap();
        assert!(elapsed.as_millis() < 2000, "long-poll should wake immediately, took {:?}", elapsed);
        assert_eq!(event_resp["is_solving"], true);
        assert!(event_resp["revision"].as_u64().unwrap() > current_rev);

        engine.stop_local_bridge();
        ai_server.join().unwrap();
    }

    #[test]
    fn multi_model_fallback_switches_from_failed_primary_to_backup() {
        // 模型 A 返回 503 服务不可用
        let primary_listener = TcpListener::bind("127.0.0.1:0").expect("bind primary mock");
        let primary_addr = primary_listener.local_addr().unwrap();
        let primary_hits = Arc::new(AtomicUsize::new(0));
        let primary_hits_clone = Arc::clone(&primary_hits);

        let primary_server = thread::spawn(move || {
            if let Ok((mut stream, _)) = primary_listener.accept() {
                primary_hits_clone.fetch_add(1, Ordering::SeqCst);
                let mut buf = [0u8; 4096];
                let _ = stream.read(&mut buf);
                let body = r#"{"error":"rate limit exceeded"}"#;
                let resp = format!(
                    "HTTP/1.1 503 Service Unavailable\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body.len(),
                    body
                );
                stream.write_all(resp.as_bytes()).unwrap();
                stream.flush().unwrap();
            }
        });

        // 模型 B 正常返回答案 B
        let backup_listener = TcpListener::bind("127.0.0.1:0").expect("bind backup mock");
        let backup_addr = backup_listener.local_addr().unwrap();
        let backup_hits = Arc::new(AtomicUsize::new(0));
        let backup_hits_clone = Arc::clone(&backup_hits);

        let backup_server = thread::spawn(move || {
            if let Ok((mut stream, _)) = backup_listener.accept() {
                backup_hits_clone.fetch_add(1, Ordering::SeqCst);
                let mut buf = [0u8; 4096];
                let _ = stream.read(&mut buf);
                let body = serde_json::json!({
                    "choices": [{
                        "message": {
                            "content": "{\"question_type\":\"single_choice\",\"extracted_question\":\"1. 备选模型测试题\",\"dock_label\":\"B\",\"menu_bar_label\":\"答案: B\",\"explanation\":\"由备用模型 B 降级解析完成。\"}"
                        }
                    }]
                })
                .to_string();
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body.len(),
                    body
                );
                stream.write_all(resp.as_bytes()).unwrap();
                stream.flush().unwrap();
            }
        });

        let dir = tempdir().unwrap();
        let engine = QuestionEngine::new(dir.path().to_string_lossy().to_string()).unwrap();
        let mut cfg = engine.get_config();
        cfg.ai_profiles = vec![
            AiModelProfile {
                id: "model-a".to_string(),
                name: "模型A".to_string(),
                enabled: true,
                base_url: format!("http://{primary_addr}"),
                model: "primary-model".to_string(),
                system_prompt: String::new(),
                timeout_secs: 10,
                temperature: 0.1,
            },
            AiModelProfile {
                id: "model-disabled".to_string(),
                name: "已禁用模型".to_string(),
                enabled: false,
                base_url: "http://127.0.0.1:1".to_string(),
                model: "disabled-model".to_string(),
                system_prompt: String::new(),
                timeout_secs: 5,
                temperature: 0.1,
            },
            AiModelProfile {
                id: "model-b".to_string(),
                name: "模型B".to_string(),
                enabled: true,
                base_url: format!("http://{backup_addr}"),
                model: "backup-model".to_string(),
                system_prompt: String::new(),
                timeout_secs: 10,
                temperature: 0.1,
            },
        ];
        engine.save_config(cfg).unwrap();

        let mut keys = std::collections::HashMap::new();
        keys.insert("model-a".to_string(), "sk-a".to_string());
        keys.insert("model-b".to_string(), "sk-b".to_string());
        engine.set_runtime_api_keys(keys);

        let record = engine
            .solve_question(SolveQuestionRequest {
                raw_ocr_text: "1. 测试多模型失败自动降级\nA. 一\nB. 二".to_string(),
                source_app: Some("Chrome".to_string()),
                api_key: String::new(),
                force_refresh: true,
            })
            .expect("should succeed via backup model B");

        assert_eq!(primary_hits.load(Ordering::SeqCst), 1);
        assert_eq!(backup_hits.load(Ordering::SeqCst), 1);
        assert_eq!(record.dock_label, "B");
        assert!(
            record.model_used.contains("backup-model") && record.model_used.contains("降级自 模型A"),
            "unexpected model_used: {}",
            record.model_used
        );

        primary_server.join().unwrap();
        backup_server.join().unwrap();
    }
}
