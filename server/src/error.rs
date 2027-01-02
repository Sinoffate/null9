use axum::{
    Json,
    extract::rejection::{JsonRejection, PathRejection, QueryRejection},
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde_json::json;
use tokio::task::JoinError;
use uuid::Uuid;

use crate::{forms, slow_mode};

pub type Result<T, E = Error> = std::result::Result<T, E>;

#[derive(Debug)]
pub enum Error {
    /// The request is malformed or breaks a rule. The text is shown to the caller.
    Invalid(String),
    Unauthorized(&'static str),
    Forbidden(&'static str),
    /// Like `Forbidden`, naming the role or person whose override stands in the way.
    Blocked {
        message: &'static str,
        role_id: Option<Uuid>,
        user_id: Option<Uuid>,
    },
    /// The password was right, but the account also asks for a second step. Says which kinds
    /// it has.
    TwoFactorNeeded(serde_json::Value),
    TwoFactorWrong,
    SecurityKeyWrong,
    CertificateWrong,
    /// Also used for things the caller may not know exist.
    NotFound,
    Conflict(&'static str),
    Gone(&'static str),
    /// A refusal that an app acts on by its code: that code, and the text for people.
    Refused(StatusCode, &'static str, &'static str),
    TooManyRequests,
    /// How many seconds the person still has to wait in this channel.
    SlowMode(i32),
    /// How many seconds someone who has just joined can still only read.
    NewHere(i64),
    /// How many seconds until the person can ask the AI again.
    AskedTooMuch(i32),
    /// Which answers in a form were refused.
    FormWrong(Vec<forms::Wrong>),
    /// How many seconds until this account may delete more messages at once.
    DeletionLimit(i64),
    Unavailable(&'static str),
    Internal(String),
}

pub fn invalid<T>(message: impl Into<String>) -> Result<T> {
    Err(Error::Invalid(message.into()))
}

impl IntoResponse for Error {
    fn into_response(self) -> Response {
        let mut about = (None, None);
        let mut second_step = None;
        let mut wait_seconds: Option<i64> = None;
        let mut fields = None;
        let (status, code, message) = match self {
            Error::Invalid(m) => (StatusCode::BAD_REQUEST, "invalid", m),
            Error::Unauthorized(m) => (StatusCode::UNAUTHORIZED, "unauthorized", m.into()),
            Error::Forbidden(m) => (StatusCode::FORBIDDEN, "forbidden", m.into()),
            Error::Blocked { message, role_id, user_id } => {
                about = (role_id, user_id);
                (StatusCode::FORBIDDEN, "forbidden", message.into())
            }
            Error::TwoFactorNeeded(kinds) => {
                second_step = Some(kinds);
                (
                    StatusCode::FORBIDDEN,
                    "two_factor_needed",
                    // Shown by apps from before this existed.
                    "This account also needs a security key or a code. If you can't use yours \
                     here, update Null9."
                        .into(),
                )
            }
            Error::TwoFactorWrong => (
                StatusCode::FORBIDDEN,
                "two_factor_wrong",
                "That code is not right, or it was already used.".into(),
            ),
            Error::SecurityKeyWrong => (
                StatusCode::FORBIDDEN,
                "security_key_wrong",
                "That security key was not accepted. Try again.".into(),
            ),
            Error::CertificateWrong => (
                StatusCode::FORBIDDEN,
                "certificate_wrong",
                "That certificate was not accepted. Try again.".into(),
            ),
            Error::NotFound => (StatusCode::NOT_FOUND, "not_found", "Not found.".into()),
            Error::Conflict(m) => (StatusCode::CONFLICT, "conflict", m.into()),
            Error::Gone(m) => (StatusCode::GONE, "gone", m.into()),
            Error::Refused(status, code, m) => (status, code, m.into()),
            Error::TooManyRequests => (
                StatusCode::TOO_MANY_REQUESTS,
                "too_many_requests",
                "Too many requests. Wait a moment and try again.".into(),
            ),
            // With a code of its own, because apps send again by themselves after
            // `too_many_requests`.
            Error::SlowMode(wait) => {
                wait_seconds = Some(wait.into());
                (StatusCode::TOO_MANY_REQUESTS, "slow_mode", slow_mode::message(wait))
            }
            Error::AskedTooMuch(wait) => {
                wait_seconds = Some(wait.into());
                let minutes = (wait + 59) / 60;
                let unit = if minutes == 1 { "minute" } else { "minutes" };
                (
                    StatusCode::TOO_MANY_REQUESTS,
                    "ai_too_many",
                    format!(
                        "You have asked 20 questions in the last hour. You can ask again in \
                         {minutes} {unit}."
                    ),
                )
            }
            Error::NewHere(seconds) => {
                wait_seconds = Some(seconds);
                let message = match (seconds + 59) / 60 {
                    1 => "You are new here. You can write and join calls in 1 minute.".into(),
                    m @ 2..=90 => {
                        format!("You are new here. You can write and join calls in {m} minutes.")
                    }
                    m => {
                        let hours = (m + 59) / 60;
                        format!("You are new here. You can write and join calls in {hours} hours.")
                    }
                };
                (StatusCode::FORBIDDEN, "new_here", message)
            }
            Error::FormWrong(wrong) => {
                fields = Some(wrong);
                let message = "Some fields of the form are missing or not right.";
                (StatusCode::BAD_REQUEST, "form_wrong", message.into())
            }
            Error::DeletionLimit(wait) => {
                wait_seconds = Some(wait);
                (
                    StatusCode::TOO_MANY_REQUESTS,
                    "deletion_limit",
                    "You have deleted as many messages as one person can in a day.".into(),
                )
            }
            Error::Unavailable(m) => (StatusCode::SERVICE_UNAVAILABLE, "unavailable", m.into()),
            Error::Internal(detail) => {
                tracing::error!(detail, "request failed");
                (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "internal",
                    "Something went wrong on the server.".into(),
                )
            }
        };
        let mut body = json!({ "error": { "code": code, "message": message } });
        for (name, id) in [("role_id", about.0), ("user_id", about.1)] {
            if let Some(id) = id {
                body["error"][name] = json!(id);
            }
        }
        if let Some(kinds) = second_step {
            body["error"]["second_step"] = kinds;
        }
        if let Some(wait) = wait_seconds {
            body["error"]["wait_seconds"] = json!(wait);
        }
        if let Some(fields) = fields {
            body["error"]["fields"] = json!(fields);
        }
        (status, Json(body)).into_response()
    }
}

impl From<sqlx::Error> for Error {
    fn from(error: sqlx::Error) -> Self {
        match &error {
            sqlx::Error::RowNotFound => Error::NotFound,
            sqlx::Error::PoolTimedOut => Error::Unavailable("The server is busy. Try again."),
            // PostgreSQL cannot store a zero character in text.
            sqlx::Error::Database(e) if e.code().as_deref() == Some("22021") => {
                Error::Invalid("The request contains characters that are not allowed.".into())
            }
            // A query ran into the time limit set in main.rs.
            sqlx::Error::Database(e) if e.code().as_deref() == Some("57014") => {
                Error::Unavailable("That took too long. Try again.")
            }
            // Only the summary: the details PostgreSQL attaches can hold user data.
            sqlx::Error::Database(e) => Error::Internal(format!(
                "database error {}: {}",
                e.code().unwrap_or_default(),
                e.message()
            )),
            _ => Error::Internal(error.to_string()),
        }
    }
}

impl From<JoinError> for Error {
    /// Its own text would quote the message of a panic, which can hold anything.
    fn from(error: JoinError) -> Self {
        let what = if error.is_panic() { "crashed" } else { "was stopped" };
        Error::Internal(format!("a part of the work {what}"))
    }
}

impl From<JsonRejection> for Error {
    fn from(rejection: JsonRejection) -> Self {
        Error::Invalid(rejection.body_text())
    }
}

impl From<PathRejection> for Error {
    fn from(_: PathRejection) -> Self {
        Error::NotFound
    }
}

impl From<QueryRejection> for Error {
    fn from(rejection: QueryRejection) -> Self {
        Error::Invalid(rejection.body_text())
    }
}

/// True when `error` is a broken UNIQUE constraint.
pub fn is_duplicate(error: &sqlx::Error) -> bool {
    matches!(error, sqlx::Error::Database(e) if e.is_unique_violation())
}
