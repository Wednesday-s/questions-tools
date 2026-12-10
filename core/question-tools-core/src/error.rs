use thiserror::Error;

#[derive(Debug, Error, uniffi::Error)]
pub enum CoreError {
    #[error("输入无效：{message}")]
    InvalidInput { message: String },

    #[error("配置读写错误：{message}")]
    Config { message: String },

    #[error("本地存储错误：{message}")]
    Storage { message: String },

    #[error("网络请求失败：{message}")]
    Network { message: String },

    #[error("AI 接口返回异常（HTTP {status_code}）：{message}")]
    ApiError { status_code: u16, message: String },

    #[error("响应解析失败：{message}")]
    ParseError { message: String },
}
