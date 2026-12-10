use std::io::Read;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};

use base64::Engine as _;
use chrono::Utc;
use serde::{Deserialize, Serialize};
use tiny_http::{Header, Method, Request, Response, Server, StatusCode};

use crate::engine::QuestionEngine;
use crate::error::CoreError;
use crate::models::{QuestionRecord, SolveQuestionRequest};

#[uniffi::export(callback_interface)]
pub trait BridgeDelegate: Send + Sync {
    fn on_bridge_solving_started(&self, source_label: String, mode_label: String);
    fn on_bridge_record_solved(&self, record: QuestionRecord, mode_label: String);
    fn on_bridge_error(&self, message: String);
    fn on_chrome_heartbeat(&self, page_title: String, page_url: String);
    fn recognize_png_ocr(&self, png_bytes: Vec<u8>) -> Result<String, CoreError>;
}

pub struct BridgeRuntime {
    pub port: u16,
    stop_flag: Arc<AtomicBool>,
    server: Arc<Server>,
    thread: Option<JoinHandle<()>>,
}

impl BridgeRuntime {
    pub fn stop(&mut self) {
        self.stop_flag.store(true, Ordering::SeqCst);
        self.server.unblock();
        if let Some(handle) = self.thread.take() {
            let _ = handle.join();
        }
    }
}

impl Drop for BridgeRuntime {
    fn drop(&mut self) {
        self.stop();
    }
}

#[derive(Default)]
pub struct BridgeTelemetry {
    pub last_heartbeat_ms: AtomicI64,
    pub last_trigger_ms: AtomicI64,
    pub latest_record: Mutex<Option<QuestionRecord>>,
}

impl BridgeTelemetry {
    pub fn record_heartbeat(&self) {
        self.last_heartbeat_ms
            .store(Utc::now().timestamp_millis(), Ordering::SeqCst);
    }

    pub fn record_trigger(&self) {
        self.last_trigger_ms
            .store(Utc::now().timestamp_millis(), Ordering::SeqCst);
    }

    pub fn last_heartbeat(&self) -> Option<i64> {
        let v = self.last_heartbeat_ms.load(Ordering::SeqCst);
        if v > 0 { Some(v) } else { None }
    }

    pub fn last_trigger(&self) -> Option<i64> {
        let v = self.last_trigger_ms.load(Ordering::SeqCst);
        if v > 0 { Some(v) } else { None }
    }

    pub fn is_chrome_active(&self, max_age_secs: u64) -> bool {
        let Some(last) = self.last_heartbeat() else {
            return false;
        };
        let now = Utc::now().timestamp_millis();
        now >= last && (now - last) <= (max_age_secs as i64 * 1000)
    }

    pub fn has_recent_trigger(&self, window_ms: u64) -> bool {
        let Some(last) = self.last_trigger() else {
            return false;
        };
        let now = Utc::now().timestamp_millis();
        now >= last && (now - last) <= (window_ms as i64)
    }
}

#[derive(Debug, Deserialize)]
struct HeartbeatBody {
    page_title: Option<String>,
    page_url: Option<String>,
}

#[derive(Debug, Deserialize)]
struct SolveDomBody {
    text: String,
    page_title: Option<String>,
    page_url: Option<String>,
    #[serde(default)]
    force_refresh: bool,
}

#[derive(Debug, Deserialize)]
struct SolveScreenshotBody {
    image_base64: String,
    page_title: Option<String>,
    page_url: Option<String>,
    reason: Option<String>,
    #[serde(default)]
    force_refresh: bool,
}

#[derive(Debug, Serialize)]
struct HealthResponse {
    ok: bool,
    app: &'static str,
    version: &'static str,
    port: u16,
    auth_valid: bool,
}

#[derive(Debug, Serialize)]
struct TriggerSyncPayload {
    enabled: bool,
    button: String,
    clicks: u32,
    max_distance_px: f64,
    max_interval_ms: u32,
    cooldown_ms: u32,
}

#[derive(Debug, Serialize)]
struct StatusResponse {
    ok: bool,
    trigger: TriggerSyncPayload,
    latest_record: Option<QuestionRecord>,
}

#[derive(Debug, Serialize)]
struct SolveSuccessResponse {
    ok: bool,
    mode: &'static str,
    ocr_char_count: Option<usize>,
    record: QuestionRecord,
}

#[derive(Debug, Serialize)]
struct ErrorResponse {
    ok: bool,
    error: String,
}

pub fn start_bridge_server(
    engine: Arc<QuestionEngine>,
    port: u16,
    delegate: Arc<dyn BridgeDelegate>,
) -> Result<BridgeRuntime, CoreError> {
    let bind_addr = format!("127.0.0.1:{port}");
    let server = Server::http(&bind_addr).map_err(|e| CoreError::Network {
        message: format!("启动本地 Chrome 桥接服务失败（{bind_addr}）：{e}"),
    })?;
    let actual_port = server
        .server_addr()
        .to_ip()
        .map(|addr| addr.port())
        .unwrap_or(port);

    let server = Arc::new(server);
    let stop_flag = Arc::new(AtomicBool::new(false));

    let server_loop = Arc::clone(&server);
    let stop_loop = Arc::clone(&stop_flag);

    let handle = thread::spawn(move || {
        while !stop_loop.load(Ordering::SeqCst) {
            match server_loop.recv() {
                Ok(request) => {
                    if stop_loop.load(Ordering::SeqCst) {
                        break;
                    }
                    let eng = Arc::clone(&engine);
                    let del = Arc::clone(&delegate);
                    thread::spawn(move || {
                        handle_http_request(request, eng, del, actual_port);
                    });
                }
                Err(_) => break,
            }
        }
    });

    Ok(BridgeRuntime {
        port: actual_port,
        stop_flag,
        server,
        thread: Some(handle),
    })
}

fn handle_http_request(
    mut request: Request,
    engine: Arc<QuestionEngine>,
    delegate: Arc<dyn BridgeDelegate>,
    port: u16,
) {
    let origin = header_value(&request, "Origin");

    if *request.method() == Method::Options {
        let resp = with_cors(Response::empty(StatusCode(204)), origin.as_deref());
        let _ = request.respond(resp);
        return;
    }

    let url_path = request.url().split('?').next().unwrap_or("/").to_string();
    let method = request.method().clone();
    let cfg = engine.get_config();
    let supplied_token = header_value(&request, "X-QT-Token").unwrap_or_default();
    let auth_valid = !cfg.local_bridge_token.is_empty() && supplied_token == cfg.local_bridge_token;

    if method == Method::Get && url_path == "/health" {
        let payload = HealthResponse {
            ok: true,
            app: "QuestionTools",
            version: env!("CARGO_PKG_VERSION"),
            port,
            auth_valid,
        };
        respond_json(request, 200, &payload, origin.as_deref());
        return;
    }

    if !auth_valid {
        respond_json(
            request,
            401,
            &ErrorResponse {
                ok: false,
                error: "本地桥接 Token 校验失败，请在 QuestionTools 设置页复制本地 Token 到 Chrome 插件。"
                    .to_string(),
            },
            origin.as_deref(),
        );
        return;
    }

    match (method, url_path.as_str()) {
        (Method::Get, "/v1/status") => {
            engine.bridge_telemetry().record_heartbeat();
            let latest = engine
                .bridge_telemetry()
                .latest_record
                .lock()
                .ok()
                .and_then(|g| g.clone());
            let payload = StatusResponse {
                ok: true,
                trigger: TriggerSyncPayload {
                    enabled: cfg.trigger_enabled,
                    button: cfg.trigger_button,
                    clicks: cfg.trigger_clicks,
                    max_distance_px: cfg.trigger_max_distance_px,
                    max_interval_ms: cfg.trigger_max_interval_ms,
                    cooldown_ms: cfg.trigger_cooldown_ms,
                },
                latest_record: latest,
            };
            respond_json(request, 200, &payload, origin.as_deref());
        }
        (Method::Post, "/v1/chrome/heartbeat") => {
            engine.bridge_telemetry().record_heartbeat();
            let body: HeartbeatBody = read_json_body(&mut request, 64 * 1024).unwrap_or(HeartbeatBody {
                page_title: None,
                page_url: None,
            });
            delegate.on_chrome_heartbeat(
                body.page_title.unwrap_or_default(),
                body.page_url.unwrap_or_default(),
            );
            respond_json(
                request,
                200,
                &serde_json::json!({ "ok": true }),
                origin.as_deref(),
            );
        }
        (Method::Post, "/v1/solve-dom") => {
            engine.bridge_telemetry().record_heartbeat();
            engine.bridge_telemetry().record_trigger();

            let body: SolveDomBody = match read_json_body(&mut request, 2 * 1024 * 1024) {
                Ok(b) => b,
                Err(msg) => {
                    respond_json(request, 400, &ErrorResponse { ok: false, error: msg }, origin.as_deref());
                    return;
                }
            };

            let source_label = build_chrome_source_label(body.page_title.as_deref(), body.page_url.as_deref(), "DOM");
            delegate.on_bridge_solving_started(source_label.clone(), "Chrome DOM 直取".to_string());

            let api_key = engine.runtime_api_key();
            match engine.solve_question(SolveQuestionRequest {
                raw_ocr_text: body.text,
                source_app: Some(source_label),
                api_key,
                force_refresh: body.force_refresh,
            }) {
                Ok(record) => {
                    if let Ok(mut guard) = engine.bridge_telemetry().latest_record.lock() {
                        *guard = Some(record.clone());
                    }
                    delegate.on_bridge_record_solved(record.clone(), "Chrome DOM 直取".to_string());
                    respond_json(
                        request,
                        200,
                        &SolveSuccessResponse {
                            ok: true,
                            mode: "dom",
                            ocr_char_count: None,
                            record,
                        },
                        origin.as_deref(),
                    );
                }
                Err(err) => {
                    let msg = err.to_string();
                    delegate.on_bridge_error(msg.clone());
                    respond_json(
                        request,
                        500,
                        &ErrorResponse { ok: false, error: msg },
                        origin.as_deref(),
                    );
                }
            }
        }
        (Method::Post, "/v1/solve-screenshot") => {
            engine.bridge_telemetry().record_heartbeat();
            engine.bridge_telemetry().record_trigger();

            // 允许最多 20MB 的 Retina 截屏 PNG base64
            let body: SolveScreenshotBody = match read_json_body(&mut request, 20 * 1024 * 1024) {
                Ok(b) => b,
                Err(msg) => {
                    respond_json(request, 400, &ErrorResponse { ok: false, error: msg }, origin.as_deref());
                    return;
                }
            };

            let png_bytes = match decode_base64_image(&body.image_base64) {
                Ok(bytes) => bytes,
                Err(msg) => {
                    delegate.on_bridge_error(msg.clone());
                    respond_json(request, 400, &ErrorResponse { ok: false, error: msg }, origin.as_deref());
                    return;
                }
            };

            let reason_tag = body.reason.as_deref().unwrap_or("OCR回退");
            let source_label = build_chrome_source_label(body.page_title.as_deref(), body.page_url.as_deref(), reason_tag);
            let mode_label = format!("Chrome 截图 OCR（{reason_tag}）");
            delegate.on_bridge_solving_started(source_label.clone(), mode_label.clone());

            let ocr_text = match delegate.recognize_png_ocr(png_bytes) {
                Ok(text) => text,
                Err(err) => {
                    let msg = err.to_string();
                    delegate.on_bridge_error(msg.clone());
                    respond_json(request, 500, &ErrorResponse { ok: false, error: msg }, origin.as_deref());
                    return;
                }
            };

            let ocr_len = ocr_text.chars().count();
            let api_key = engine.runtime_api_key();
            match engine.solve_question(SolveQuestionRequest {
                raw_ocr_text: ocr_text,
                source_app: Some(source_label),
                api_key,
                force_refresh: body.force_refresh,
            }) {
                Ok(record) => {
                    if let Ok(mut guard) = engine.bridge_telemetry().latest_record.lock() {
                        *guard = Some(record.clone());
                    }
                    delegate.on_bridge_record_solved(record.clone(), mode_label);
                    respond_json(
                        request,
                        200,
                        &SolveSuccessResponse {
                            ok: true,
                            mode: "ocr_fallback",
                            ocr_char_count: Some(ocr_len),
                            record,
                        },
                        origin.as_deref(),
                    );
                }
                Err(err) => {
                    let msg = err.to_string();
                    delegate.on_bridge_error(msg.clone());
                    respond_json(request, 500, &ErrorResponse { ok: false, error: msg }, origin.as_deref());
                }
            }
        }
        _ => {
            respond_json(
                request,
                404,
                &ErrorResponse {
                    ok: false,
                    error: "未找到对应本地桥接接口".to_string(),
                },
                origin.as_deref(),
            );
        }
    }
}

fn build_chrome_source_label(title: Option<&str>, url: Option<&str>, tag: &str) -> String {
    let clean_title = title.map(str::trim).filter(|s| !s.is_empty());
    let clean_url = url.map(str::trim).filter(|s| !s.is_empty());
    match clean_title {
        Some(t) => {
            let short_t: String = t.chars().take(28).collect();
            format!("Chrome({tag}) · {short_t}")
        }
        None => match clean_url {
            Some(u) => {
                let short_u: String = u.chars().take(32).collect();
                format!("Chrome({tag}) · {short_u}")
            }
            None => format!("Chrome({tag})"),
        },
    }
}

fn decode_base64_image(raw: &str) -> Result<Vec<u8>, String> {
    let trimmed = raw.trim();
    let payload = match trimmed.find(",") {
        Some(idx) if trimmed[..idx].contains("base64") => &trimmed[idx + 1..],
        _ => trimmed,
    };
    base64::engine::general_purpose::STANDARD
        .decode(payload)
        .map_err(|e| format!("解码 Chrome 截图 Base64 失败：{e}"))
}

fn read_json_body<T: for<'de> Deserialize<'de>>(
    request: &mut Request,
    max_bytes: usize,
) -> Result<T, String> {
    let mut buf = Vec::new();
    request
        .as_reader()
        .take((max_bytes + 1) as u64)
        .read_to_end(&mut buf)
        .map_err(|e| format!("读取请求体失败：{e}"))?;

    if buf.len() > max_bytes {
        return Err("请求体超过大小限制".to_string());
    }

    serde_json::from_slice(&buf).map_err(|e| format!("解析 JSON 请求体失败：{e}"))
}

fn header_value(request: &Request, name: &str) -> Option<String> {
    request
        .headers()
        .iter()
        .find(|h| h.field.as_str().as_str().eq_ignore_ascii_case(name))
        .map(|h| h.value.as_str().trim().to_string())
}

fn respond_json<T: Serialize>(request: Request, status: u16, payload: &T, origin: Option<&str>) {
    let body = serde_json::to_string(payload).unwrap_or_else(|_| "{\"ok\":false}".to_string());
    let mut resp = Response::from_string(body).with_status_code(StatusCode(status));
    if let Ok(ct) = Header::from_bytes("Content-Type", "application/json; charset=utf-8") {
        resp.add_header(ct);
    }
    resp = with_cors(resp, origin);
    let _ = request.respond(resp);
}

fn with_cors<R: Read>(mut resp: Response<R>, origin: Option<&str>) -> Response<R> {
    let allow_origin = match origin {
        Some(o) if o.starts_with("chrome-extension://") || o.starts_with("http://127.0.0.1") => o,
        _ => "*",
    };
    if let Ok(h) = Header::from_bytes("Access-Control-Allow-Origin", allow_origin) {
        resp.add_header(h);
    }
    if let Ok(h) = Header::from_bytes("Access-Control-Allow-Headers", "Content-Type, X-QT-Token") {
        resp.add_header(h);
    }
    if let Ok(h) = Header::from_bytes("Access-Control-Allow-Methods", "GET, POST, OPTIONS") {
        resp.add_header(h);
    }
    resp
}
