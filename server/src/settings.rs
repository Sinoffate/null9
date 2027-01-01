//! What a person chose in the app, kept so that all of their devices can be alike. The server
//! never uses what is in it, and nobody else gets it.

use std::collections::BTreeMap;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::Json,
};

type State = axum::extract::State<App>;

const NAME_BYTES: usize = 100;
/// Enough for a text as long as a message.
const VALUE_BYTES: usize = 32 * 1024;
const MOST: i64 = 1000;
/// Enough for 50 such texts in any language.
const MOST_BYTES: i64 = 1536 * 1024;
/// How many settings that are back to normal to remember, so that a device that was away for
/// a while still hears of them.
const MOST_NORMAL: i64 = 200;

/// By name. `null` for one that is back to normal.
#[derive(Serialize, Deserialize)]
pub struct Settings {
    settings: BTreeMap<String, Value>,
}

pub async fn get(app: State, caller: Caller) -> Result<Json<Settings>> {
    let rows: Vec<(String, String)> =
        sqlx::query_as("SELECT name, value FROM settings WHERE user_id = $1")
            .bind(caller.user_id)
            .fetch_all(&app.db)
            .await?;
    let settings = rows
        .into_iter()
        .map(|(name, value)| Ok((name, serde_json::from_str(&value)?)))
        .collect::<serde_json::Result<_>>()
        .map_err(|_| Error::Internal("a stored setting is not valid JSON".into()))?;
    Ok(Json(Settings { settings }))
}

/// Changes the settings that are named, and leaves the others as they are.
pub async fn change(app: State, caller: Caller, Json(body): Json<Settings>) -> Result<StatusCode> {
    app.limits.settings(caller.user_id)?;
    let mut names = Vec::new();
    let mut values = Vec::new();
    for (name, value) in body.settings {
        if !is_name(&name) {
            return invalid("That is not the name of a setting.");
        }
        let value = value.to_string();
        if value.len() > VALUE_BYTES {
            return invalid(format!("A setting can have at most {VALUE_BYTES} bytes."));
        }
        names.push(name);
        values.push(value);
    }

    let mut tx = app.db.begin().await?;
    // One change at a time for each person, so that the limits below hold. An account that is
    // being deleted gets no new settings.
    sqlx::query_scalar::<_, i32>(
        "SELECT 1 FROM users WHERE id = $1 AND NOT being_deleted FOR NO KEY UPDATE",
    )
    .bind(caller.user_id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or(Error::Unauthorized("This account was deleted."))?;
    let changed = sqlx::query(
        "INSERT INTO settings AS old (user_id, name, value)
         SELECT $1, * FROM unnest($2::text[], $3::text[])
         ON CONFLICT (user_id, name) DO UPDATE SET value = excluded.value, change = DEFAULT
         WHERE old.value <> excluded.value",
    )
    .bind(caller.user_id)
    .bind(names)
    .bind(values)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Ok(StatusCode::NO_CONTENT);
    }
    sqlx::query(
        "DELETE FROM settings WHERE user_id = $1 AND name IN (
             SELECT name FROM settings WHERE user_id = $1 AND value = 'null'
             ORDER BY change DESC OFFSET $2)",
    )
    .bind(caller.user_id)
    .bind(MOST_NORMAL)
    .execute(&mut *tx)
    .await?;
    let (count, bytes): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(octet_length(name) + octet_length(value)), 0)
         FROM settings WHERE user_id = $1",
    )
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if count > MOST || bytes > MOST_BYTES {
        return Err(Error::Conflict("This server keeps no more settings for you."));
    }
    events::tell_person(&mut tx, caller.user_id, Personal::SettingsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

fn is_name(name: &str) -> bool {
    (1..=NAME_BYTES).contains(&name.len())
        && name.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}
