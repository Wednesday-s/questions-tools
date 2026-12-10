use sha2::{Digest, Sha256};

/// 清洗并规范化 OCR 识别出的原始文本：
/// - 统一换行符
/// - 去除每行首尾空白、折叠行内连续空白
/// - 折叠连续空行，保留题干与选项的结构换行
pub fn clean_ocr_text(raw_text: &str) -> String {
    let mut cleaned_lines: Vec<String> = Vec::new();
    let mut previous_blank = false;

    for raw_line in raw_text.replace("\r\n", "\n").replace('\r', "\n").lines() {
        let trimmed = raw_line.trim();
        if trimmed.is_empty() {
            if !cleaned_lines.is_empty() && !previous_blank {
                cleaned_lines.push(String::new());
                previous_blank = true;
            }
        } else {
            let collapsed = trimmed.split_whitespace().collect::<Vec<_>>().join(" ");
            cleaned_lines.push(collapsed);
            previous_blank = false;
        }
    }

    while cleaned_lines.last().is_some_and(|l| l.is_empty()) {
        cleaned_lines.pop();
    }

    cleaned_lines.join("\n")
}

/// 生成用于同题去重缓存的归一化 SHA-256 哈希。
/// 会忽略空白差异及常见标点抖动（如全角/半角标点、空格换行），避免同一道题因 OCR 细微抖动重复消耗 AI Token。
pub fn compute_question_hash(cleaned_text: &str) -> String {
    let canonical: String = cleaned_text
        .chars()
        .filter(|c| !c.is_whitespace() && !is_ignorable_punctuation(*c))
        .flat_map(|c| c.to_lowercase())
        .collect();

    let mut hasher = Sha256::new();
    hasher.update(canonical.as_bytes());
    let digest = hasher.finalize();

    let mut hex = String::with_capacity(digest.len() * 2);
    for byte in digest {
        use std::fmt::Write;
        let _ = write!(&mut hex, "{byte:02x}");
    }
    hex
}

fn is_ignorable_punctuation(c: char) -> bool {
    matches!(
        c,
        '.' | '。'
            | ','
            | '，'
            | ':'
            | '：'
            | ';'
            | '；'
            | '?'
            | '？'
            | '!'
            | '！'
            | '('
            | ')'
            | '（'
            | '）'
            | '['
            | ']'
            | '【'
            | '】'
            | '"'
            | '\''
            | '“'
            | '”'
            | '‘'
            | '’'
            | '、'
            | '-'
            | '—'
            | '_'
    )
}
