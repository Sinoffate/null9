//! What messages in channels said before their authors changed them. Whoever can read a message
//! can read these, and nobody else. Nothing but this module may read their words.

use axum::http::StatusCode;
use serde::Serialize;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    emoji,
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages,
    overrides::Place,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// How many of each message are kept.
const PER_MESSAGE: i64 = 20;
/// A change this soon after sending is for a typing mistake, and keeps nothing.
const GRACE_SECONDS: i32 = 60;

#[derive(Serialize)]
pub struct EarlierTexts {
    /// The newest first.
    texts: Vec<EarlierText>,
}

#[derive(Serialize, sqlx::FromRow)]
struct EarlierText {
    id: Uuid,
    /// Empty once it was taken out.
    body: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    emoji: Option<sqlx::types::Json<emoji::Names>>,
    /// When the message began to say this.
    #[serde(with = "time::serde::rfc3339")]
    written_at: OffsetDateTime,
    removed: bool,
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<EarlierTexts>> {
    let mut db = app.db.acquire().await?;
    let (message, _) = messages::find_visible(&mut db, message_id, caller.user_id).await?;
    if message.deleted {
        return Err(Error::NotFound);
    }
    let texts = sqlx::query_as(
        "SELECT id, coalesce(body, '') AS body, emoji, written_at, body IS NULL AS removed
         FROM earlier_texts WHERE message_id = $1 ORDER BY seq DESC",
    )
    .bind(message_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(EarlierTexts { texts }))
}

/// Erases one. That there was one stays.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((message_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    let is_own = message.author_id == caller.user_id;
    if !is_own {
        access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    let was_removed: bool = sqlx::query_scalar(
        "SELECT body IS NULL FROM earlier_texts WHERE id = $1 AND message_id = $2",
    )
    .bind(id)
    .bind(message_id)
    .fetch_one(&mut *tx)
    .await?;
    if was_removed {
        return Ok(StatusCode::NO_CONTENT);
    }
    sqlx::query("UPDATE earlier_texts SET body = NULL, emoji = NULL WHERE id = $1")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    // So that whoever has them open loads them again.
    let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
    events::emit(&mut tx, access.server_id, event).await?;
    if !is_own {
        Entry::new("earlier_text_removed")
            .place(Place::Channel(message.channel_id))
            .person(message.author_id)
            .detail("message_id", message_id)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Keeps what a message says now, if it is about to say `new`. Lock the server first.
pub async fn keep(db: &mut PgConnection, message_id: Uuid, new: &str) -> Result<()> {
    let kept = sqlx::query(
        "INSERT INTO earlier_texts (id, message_id, body, emoji, written_at)
         SELECT $2, m.id, m.body, m.emoji, coalesce(m.edited_at, m.created_at)
         FROM messages m JOIN channels c ON c.id = m.channel_id JOIN servers s ON s.id = c.server_id
         WHERE m.id = $1 AND m.deleted_at IS NULL AND m.body <> $3 AND s.earlier_texts_kept
             AND m.created_at < now() - make_interval(secs => $4)",
    )
    .bind(message_id)
    .bind(Uuid::now_v7())
    .bind(new)
    .bind(GRACE_SECONDS)
    .execute(&mut *db)
    .await?;
    if kept.rows_affected() > 0 {
        sqlx::query(
            "DELETE FROM earlier_texts WHERE id IN (
                 SELECT id FROM earlier_texts WHERE message_id = $1 ORDER BY seq DESC OFFSET $2)",
        )
        .bind(message_id)
        .bind(PER_MESSAGE)
        .execute(db)
        .await?;
    }
    Ok(())
}

/// Use it whenever the text of a message is erased.
pub async fn forget_messages(db: &mut PgConnection, message_ids: &[Uuid]) -> Result<()> {
    sqlx::query("DELETE FROM earlier_texts WHERE message_id = ANY($1)")
        .bind(message_ids)
        .execute(db)
        .await?;
    Ok(())
}

/// For a server that keeps none from now on. Lock it first.
pub async fn forget_server(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    sqlx::query(
        "DELETE FROM earlier_texts e USING messages m, channels c
         WHERE m.id = e.message_id AND c.id = m.channel_id AND c.server_id = $1",
    )
    .bind(server_id)
    .execute(db)
    .await?;
    Ok(())
}
