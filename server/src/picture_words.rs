//! The words in a picture, which the sender's own device reads before sending, so that a search
//! finds the picture. This server never reads pictures. The words can say anything, because a
//! changed app can send others. So they are only for searching and for reading them out: they
//! are in no message, no notice and no log, and mention nobody.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path},
    messages, text,
};

type State = axum::extract::State<App>;

#[derive(Serialize, Deserialize)]
pub struct Words {
    words: String,
}

/// Keeps the words for a picture that is not sent yet. Empty ones take them out. Afterwards
/// they can only be taken out, so that nobody changes what a search finds behind people's backs.
pub async fn set(
    app: State,
    caller: Caller,
    Path(file_id): Path<Uuid>,
    Json(body): Json<Words>,
) -> Result<StatusCode> {
    app.limits.file(caller.user_id)?;
    let words = text::words_in_picture(&body.words)?;
    let mut tx = app.db.begin().await?;
    // Never for a private message, whose words belong inside of what is sealed. The lock keeps
    // the message from being sent in between.
    sqlx::query(
        "SELECT FROM files WHERE id = $1 AND uploader_id = $2 AND message_id IS NULL AND board_id IS NULL
             AND channel_id IS NOT NULL
         FOR UPDATE",
    )
    .bind(file_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if words.is_empty() {
        sqlx::query("DELETE FROM picture_words WHERE file_id = $1")
            .bind(file_id)
            .execute(&mut *tx)
            .await?;
    } else {
        sqlx::query(
            "INSERT INTO picture_words (file_id, words) VALUES ($1, $2)
             ON CONFLICT (file_id) DO UPDATE SET words = excluded.words",
        )
        .bind(file_id)
        .bind(&words)
        .execute(&mut *tx)
        .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes the words out, also once the picture is sent. Only for whoever sent it.
pub async fn remove(app: State, caller: Caller, Path(file_id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.file(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let message_id: Option<Uuid> = sqlx::query_scalar(
        "SELECT message_id FROM files WHERE id = $1 AND uploader_id = $2 AND channel_id IS NOT NULL",
    )
    .bind(file_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    let sent = match message_id {
        Some(id) => Some(messages::lock_message(&mut tx, id, caller.user_id).await?),
        None => None,
    };
    let removed = sqlx::query("DELETE FROM picture_words WHERE file_id = $1")
        .bind(file_id)
        .execute(&mut *tx)
        .await?;
    if let (Some((message, access)), 1..) = (sent, removed.rows_affected()) {
        let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
        events::emit(&mut tx, access.server_id, event).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// For anyone who can see the picture.
pub async fn show(app: State, caller: Caller, Path(file_id): Path<Uuid>) -> Result<Json<Words>> {
    let mut db = app.db.acquire().await?;
    let (channel_id, is_sent, uploader_id, words): (Uuid, bool, Uuid, String) = sqlx::query_as(
        "SELECT f.channel_id, f.message_id IS NOT NULL, f.uploader_id, w.words
         FROM picture_words w JOIN files f ON f.id = w.file_id
         WHERE w.file_id = $1 AND f.clearing_id IS NULL",
    )
    .bind(file_id)
    .fetch_one(&mut *db)
    .await?;
    if !is_sent && uploader_id != caller.user_id {
        return Err(Error::NotFound);
    }
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    Ok(Json(Words { words }))
}

/// Puts back the words of pictures that were hidden with their message. `kept` has an entry for
/// each, with its `id` and its `words`.
pub async fn bring_back(db: &mut PgConnection, files: &[Uuid], kept: &JsonValue) -> Result<()> {
    sqlx::query(
        "INSERT INTO picture_words (file_id, words)
         SELECT id, words FROM jsonb_to_recordset($2) AS k (id uuid, words text)
         WHERE id = ANY($1) AND words IS NOT NULL",
    )
    .bind(files)
    .bind(kept)
    .execute(db)
    .await?;
    Ok(())
}

/// Which pictures in these messages have words that match the search.
pub async fn matching(db: &mut PgConnection, messages: &[Uuid], query: &str) -> Result<Vec<Uuid>> {
    let files = sqlx::query_scalar(
        "SELECT f.id FROM files f JOIN picture_words w ON w.file_id = f.id
         WHERE f.message_id = ANY($1) AND f.clearing_id IS NULL
             AND f.replaced_at IS NULL
             AND w.search @@ websearch_to_tsquery('simple', $2)
         ORDER BY array_position($1, f.message_id), f.position",
    )
    .bind(messages)
    .bind(query)
    .fetch_all(db)
    .await?;
    Ok(files)
}
