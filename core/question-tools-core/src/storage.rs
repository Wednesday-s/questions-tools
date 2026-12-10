use std::fs;
use std::path::Path;

use chrono::Utc;
use rusqlite::{params, Connection, OptionalExtension, Row};

use crate::error::CoreError;
use crate::models::{QuestionRecord, QuestionType};

pub struct NewQuestionRecord<'a> {
    pub question_hash: &'a str,
    pub question_type: QuestionType,
    pub recognized_question: &'a str,
    pub extracted_question: &'a str,
    pub dock_label: &'a str,
    pub menu_bar_label: &'a str,
    pub explanation: &'a str,
    pub model_used: &'a str,
    pub source_app: Option<&'a str>,
}

pub struct Storage {
    conn: Connection,
}

impl Storage {
    pub fn open(data_dir: &Path) -> Result<Self, CoreError> {
        fs::create_dir_all(data_dir).map_err(|e| CoreError::Storage {
            message: format!("无法创建数据目录 {}：{e}", data_dir.display()),
        })?;
        let db_path = data_dir.join("history.sqlite");
        let conn = Connection::open(&db_path).map_err(|e| CoreError::Storage {
            message: format!("打开 SQLite 数据库失败：{e}"),
        })?;

        let storage = Self { conn };
        storage.init_schema()?;
        Ok(storage)
    }

    fn init_schema(&self) -> Result<(), CoreError> {
        self.conn
            .execute_batch(
                "
                PRAGMA journal_mode = WAL;
                PRAGMA synchronous = NORMAL;

                CREATE TABLE IF NOT EXISTS questions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    question_hash TEXT NOT NULL,
                    question_type TEXT NOT NULL,
                    recognized_question TEXT NOT NULL,
                    extracted_question TEXT NOT NULL,
                    dock_label TEXT NOT NULL,
                    menu_bar_label TEXT NOT NULL,
                    explanation TEXT NOT NULL,
                    model_used TEXT NOT NULL,
                    source_app TEXT,
                    is_favorite INTEGER NOT NULL DEFAULT 0,
                    created_at_epoch_ms INTEGER NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_questions_hash ON questions(question_hash);
                CREATE INDEX IF NOT EXISTS idx_questions_created_at ON questions(created_at_epoch_ms DESC);
                ",
            )
            .map_err(|e| CoreError::Storage {
                message: format!("初始化历史记录表失败：{e}"),
            })?;
        Ok(())
    }

    pub fn find_cached_by_hash(&self, hash: &str) -> Result<Option<QuestionRecord>, CoreError> {
        let mut stmt = self
            .conn
            .prepare(
                "
                SELECT id, question_hash, question_type, recognized_question, extracted_question,
                       dock_label, menu_bar_label, explanation, model_used, source_app,
                       is_favorite, created_at_epoch_ms
                FROM questions
                WHERE question_hash = ?1
                ORDER BY created_at_epoch_ms DESC
                LIMIT 1
                ",
            )
            .map_err(map_db_err)?;

        let record = stmt
            .query_row(params![hash], |row| Self::row_to_record(row, true))
            .optional()
            .map_err(map_db_err)?;

        Ok(record)
    }

    pub fn insert(&self, input: NewQuestionRecord<'_>) -> Result<QuestionRecord, CoreError> {
        let now_ms = Utc::now().timestamp_millis();
        self.conn
            .execute(
                "
                INSERT INTO questions (
                    question_hash, question_type, recognized_question, extracted_question,
                    dock_label, menu_bar_label, explanation, model_used, source_app,
                    is_favorite, created_at_epoch_ms
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, 0, ?10)
                ",
                params![
                    input.question_hash,
                    input.question_type.as_db_str(),
                    input.recognized_question,
                    input.extracted_question,
                    input.dock_label,
                    input.menu_bar_label,
                    input.explanation,
                    input.model_used,
                    input.source_app,
                    now_ms,
                ],
            )
            .map_err(map_db_err)?;

        let id = self.conn.last_insert_rowid();
        Ok(QuestionRecord {
            id,
            question_hash: input.question_hash.to_string(),
            question_type: input.question_type,
            recognized_question: input.recognized_question.to_string(),
            extracted_question: input.extracted_question.to_string(),
            dock_label: input.dock_label.to_string(),
            menu_bar_label: input.menu_bar_label.to_string(),
            explanation: input.explanation.to_string(),
            model_used: input.model_used.to_string(),
            source_app: input.source_app.map(str::to_string),
            from_cache: false,
            is_favorite: false,
            created_at_epoch_ms: now_ms,
        })
    }

    pub fn list_history(
        &self,
        limit: u32,
        offset: u32,
        search_query: Option<&str>,
        favorites_only: bool,
    ) -> Result<Vec<QuestionRecord>, CoreError> {
        let limit = limit.clamp(1, 500) as i64;
        let offset = offset as i64;
        let keyword = search_query
            .map(str::trim)
            .filter(|q| !q.is_empty())
            .map(|q| format!("%{q}%"));

        let mut records = Vec::new();
        match (keyword, favorites_only) {
            (Some(pattern), true) => {
                let mut stmt = self
                    .conn
                    .prepare(
                        "
                        SELECT id, question_hash, question_type, recognized_question, extracted_question,
                               dock_label, menu_bar_label, explanation, model_used, source_app,
                               is_favorite, created_at_epoch_ms
                        FROM questions
                        WHERE is_favorite = 1
                          AND (recognized_question LIKE ?1 OR extracted_question LIKE ?1 OR explanation LIKE ?1 OR dock_label LIKE ?1)
                        ORDER BY created_at_epoch_ms DESC
                        LIMIT ?2 OFFSET ?3
                        ",
                    )
                    .map_err(map_db_err)?;
                let rows = stmt
                    .query_map(params![pattern, limit, offset], |row| {
                        Self::row_to_record(row, false)
                    })
                    .map_err(map_db_err)?;
                for item in rows {
                    records.push(item.map_err(map_db_err)?);
                }
            }
            (Some(pattern), false) => {
                let mut stmt = self
                    .conn
                    .prepare(
                        "
                        SELECT id, question_hash, question_type, recognized_question, extracted_question,
                               dock_label, menu_bar_label, explanation, model_used, source_app,
                               is_favorite, created_at_epoch_ms
                        FROM questions
                        WHERE recognized_question LIKE ?1 OR extracted_question LIKE ?1 OR explanation LIKE ?1 OR dock_label LIKE ?1
                        ORDER BY created_at_epoch_ms DESC
                        LIMIT ?2 OFFSET ?3
                        ",
                    )
                    .map_err(map_db_err)?;
                let rows = stmt
                    .query_map(params![pattern, limit, offset], |row| {
                        Self::row_to_record(row, false)
                    })
                    .map_err(map_db_err)?;
                for item in rows {
                    records.push(item.map_err(map_db_err)?);
                }
            }
            (None, true) => {
                let mut stmt = self
                    .conn
                    .prepare(
                        "
                        SELECT id, question_hash, question_type, recognized_question, extracted_question,
                               dock_label, menu_bar_label, explanation, model_used, source_app,
                               is_favorite, created_at_epoch_ms
                        FROM questions
                        WHERE is_favorite = 1
                        ORDER BY created_at_epoch_ms DESC
                        LIMIT ?1 OFFSET ?2
                        ",
                    )
                    .map_err(map_db_err)?;
                let rows = stmt
                    .query_map(params![limit, offset], |row| Self::row_to_record(row, false))
                    .map_err(map_db_err)?;
                for item in rows {
                    records.push(item.map_err(map_db_err)?);
                }
            }
            (None, false) => {
                let mut stmt = self
                    .conn
                    .prepare(
                        "
                        SELECT id, question_hash, question_type, recognized_question, extracted_question,
                               dock_label, menu_bar_label, explanation, model_used, source_app,
                               is_favorite, created_at_epoch_ms
                        FROM questions
                        ORDER BY created_at_epoch_ms DESC
                        LIMIT ?1 OFFSET ?2
                        ",
                    )
                    .map_err(map_db_err)?;
                let rows = stmt
                    .query_map(params![limit, offset], |row| Self::row_to_record(row, false))
                    .map_err(map_db_err)?;
                for item in rows {
                    records.push(item.map_err(map_db_err)?);
                }
            }
        }

        Ok(records)
    }

    pub fn set_favorite(&self, id: i64, is_favorite: bool) -> Result<(), CoreError> {
        self.conn
            .execute(
                "UPDATE questions SET is_favorite = ?1 WHERE id = ?2",
                params![if is_favorite { 1 } else { 0 }, id],
            )
            .map_err(map_db_err)?;
        Ok(())
    }

    pub fn delete(&self, id: i64) -> Result<(), CoreError> {
        self.conn
            .execute("DELETE FROM questions WHERE id = ?1", params![id])
            .map_err(map_db_err)?;
        Ok(())
    }

    pub fn clear(&self, keep_favorites: bool) -> Result<u64, CoreError> {
        let affected = if keep_favorites {
            self.conn
                .execute("DELETE FROM questions WHERE is_favorite = 0", [])
                .map_err(map_db_err)?
        } else {
            self.conn
                .execute("DELETE FROM questions", [])
                .map_err(map_db_err)?
        };
        Ok(affected as u64)
    }

    fn row_to_record(row: &Row<'_>, from_cache: bool) -> rusqlite::Result<QuestionRecord> {
        let qtype_raw: String = row.get(2)?;
        let fav_int: i64 = row.get(10)?;
        Ok(QuestionRecord {
            id: row.get(0)?,
            question_hash: row.get(1)?,
            question_type: QuestionType::from_str_loose(&qtype_raw),
            recognized_question: row.get(3)?,
            extracted_question: row.get(4)?,
            dock_label: row.get(5)?,
            menu_bar_label: row.get(6)?,
            explanation: row.get(7)?,
            model_used: row.get(8)?,
            source_app: row.get(9)?,
            from_cache,
            is_favorite: fav_int != 0,
            created_at_epoch_ms: row.get(11)?,
        })
    }
}

fn map_db_err(err: rusqlite::Error) -> CoreError {
    CoreError::Storage {
        message: err.to_string(),
    }
}
