//! The locked backup: a sealed copy of someone's private messages, in parts, with an index of
//! them. Only the person's backup code opens it. This server never sees that code or anything
//! made from it, so there is nothing here that a guess could be tried on.

use axum::{
    extract::{DefaultBodyLimit, Request},
    http::StatusCode,
    response::Response,
};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{NOT_APPROVED, STALE, State, full};
use crate::{
    auth::Caller,
    deletion,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    files::{self, File, Kind, Place},
    keys::Bytes,
};

const LARGEST_INDEX: usize = 1_000_000;
/// Of all parts that the index names. Those that it doesn't name yet have the same limit of
/// their own, so that a new backup fits next to the old one.
pub const MOST_BYTES: i64 = 500_000_000;
pub const MOST_PARTS: i64 = 1_000;

/// An index in base64, and the ids of its parts.
pub fn body_limit() -> DefaultBodyLimit {
    DefaultBodyLimit::max(1_500_000)
}

async fn require_approved(db: &mut PgConnection, caller: Caller) -> Result<()> {
    let is_approved: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM direct_devices
             WHERE session_id = $1 AND user_id = $2 AND state = 'approved')",
    )
    .bind(caller.session_id)
    .bind(caller.user_id)
    .fetch_one(db)
    .await?;
    if is_approved { Ok(()) } else { Err(NOT_APPROVED) }
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Backup {
    version: i64,
    #[sqlx(try_from = "Vec<u8>")]
    index: Bytes,
    #[serde(with = "time::serde::rfc3339")]
    updated_at: OffsetDateTime,
    /// Of the index and all parts, as they are stored.
    size: i64,
}

pub async fn show(app: State, caller: Caller) -> Result<Json<Backup>> {
    let mut db = app.db.acquire().await?;
    require_approved(&mut db, caller).await?;
    let backup = sqlx::query_as(
        "SELECT version, index, updated_at,
             length(index) + (SELECT coalesce(sum(size), 0)::bigint FROM files
                 WHERE uploader_id = $1 AND in_backup) AS size
         FROM locked_backups WHERE user_id = $1 AND index IS NOT NULL",
    )
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    Ok(Json(backup))
}

#[derive(Deserialize)]
pub struct Announce {
    size: i64,
}

#[derive(Serialize)]
pub struct Announced {
    id: Uuid,
}

pub async fn announce(
    app: State,
    caller: Caller,
    Json(body): Json<Announce>,
) -> Result<(StatusCode, Json<Announced>)> {
    app.limits.file(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    require_approved(&mut tx, caller).await?;
    let File { id, .. } =
        files::reserve(&app, &mut tx, caller, Place::Backup, "", body.size).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(Announced { id })))
}

pub async fn upload(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    request: Request,
) -> Result<StatusCode> {
    require_approved(&mut *app.db.acquire().await?, caller).await?;
    files::take(&app, caller, id, Kind::BackupPart, request).await
}

pub async fn download(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    request: Request,
) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    require_approved(&mut db, caller).await?;
    let is_theirs: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM files
             WHERE id = $1 AND uploader_id = $2 AND in_backup IS NOT NULL AND uploaded)",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    drop(db);
    if !is_theirs {
        return Err(Error::NotFound);
    }
    files::serve(&app, id, "", request).await
}

#[derive(Deserialize)]
pub struct Replace {
    /// The version that the app saw, or 0 if there was no backup.
    replaces: i64,
    index: Bytes,
    /// All that the index names.
    parts: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Version {
    version: i64,
}

/// Puts a new index in place. Parts that only the last one named are deleted. Those that no
/// index has named yet stay, because another device may be about to use them.
pub async fn replace(
    app: State,
    caller: Caller,
    Json(body): Json<Replace>,
) -> Result<Json<Version>> {
    app.limits.backup(caller.user_id)?;
    if body.index.0.is_empty() || body.index.0.len() > LARGEST_INDEX {
        return invalid(format!("An index can have at most {LARGEST_INDEX} bytes."));
    }
    if body.parts.len() as i64 > MOST_PARTS {
        return Err(full("A backup can have at most 1,000 parts."));
    }
    let mut tx = app.db.begin().await?;
    require_approved(&mut tx, caller).await?;
    if body.replaces != lock(&mut tx, caller).await? {
        return Err(STALE);
    }
    // Locked, so that the tidying can't delete one of them before the index names it.
    let (found, bytes): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(size), 0)::bigint FROM (
             SELECT size FROM files
             WHERE id = ANY($1) AND uploader_id = $2 AND in_backup IS NOT NULL AND uploaded
             FOR UPDATE) parts",
    )
    .bind(&body.parts)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    // Also when one is there twice.
    if found != body.parts.len() as i64 {
        return invalid("One of the parts is not there, or named twice.");
    }
    if bytes > MOST_BYTES {
        return Err(full("That backup is too large."));
    }
    for query in [
        "DELETE FROM files WHERE uploader_id = $1 AND in_backup AND id <> ALL($2)",
        "UPDATE files SET in_backup = true
         WHERE uploader_id = $1 AND NOT in_backup AND id = ANY($2)",
    ] {
        sqlx::query(query).bind(caller.user_id).bind(&body.parts).execute(&mut *tx).await?;
    }
    let version = store(&mut tx, caller, Some(&body.index.0)).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(Json(Version { version }))
}

/// Deletes the backup and every part of it, also those that were only getting ready.
pub async fn delete(app: State, caller: Caller) -> Result<StatusCode> {
    app.limits.backup(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    require_approved(&mut tx, caller).await?;
    lock(&mut tx, caller).await?;
    sqlx::query("DELETE FROM files WHERE uploader_id = $1 AND in_backup IS NOT NULL")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    store(&mut tx, caller, None).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(StatusCode::NO_CONTENT)
}

/// One change at a time. Gives the version that `show` gives, or 0 without a backup.
async fn lock(db: &mut PgConnection, caller: Caller) -> Result<i64> {
    deletion::hold_off(db, caller.user_id).await?;
    sqlx::query("INSERT INTO locked_backups (user_id) VALUES ($1) ON CONFLICT DO NOTHING")
        .bind(caller.user_id)
        .execute(&mut *db)
        .await?;
    let shown = sqlx::query_scalar(
        "SELECT CASE WHEN index IS NULL THEN 0 ELSE version END FROM locked_backups
         WHERE user_id = $1 FOR UPDATE",
    )
    .bind(caller.user_id)
    .fetch_one(db)
    .await?;
    Ok(shown)
}

async fn store(db: &mut PgConnection, caller: Caller, index: Option<&[u8]>) -> Result<i64> {
    let version = sqlx::query_scalar(
        "UPDATE locked_backups SET version = version + 1, index = $2, updated_at = now()
         WHERE user_id = $1 RETURNING version",
    )
    .bind(caller.user_id)
    .bind(index)
    .fetch_one(db)
    .await?;
    Ok(version)
}

/// Whether one more part fits next to those that no index names yet. The space has to be
/// locked.
pub async fn check_space(db: &mut PgConnection, user: Uuid, size: i64) -> Result<()> {
    let (parts, bytes): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(size), 0)::bigint FROM files
         WHERE uploader_id = $1 AND NOT in_backup",
    )
    .bind(user)
    .fetch_one(db)
    .await?;
    if parts >= MOST_PARTS || bytes + size > MOST_BYTES {
        return Err(full("There is no space for another part of the backup."));
    }
    Ok(())
}
