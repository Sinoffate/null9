//! Sealed files in a conversation. They have no name here, and this server can't open them.

use axum::http::StatusCode;
use serde::Deserialize;
use sqlx::PgConnection;
use uuid::Uuid;

use super::{Kind, Locked, NOT_ACCEPTED, NOT_APPROVED, NOT_REACHABLE, State, people};
use crate::{
    auth::Caller,
    error::{Result, invalid},
    extract::{Json, Path},
    files::{self, File, Place},
};

#[derive(Deserialize)]
pub struct Announce {
    size: i64,
}

pub async fn announce(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Announce>,
) -> Result<(StatusCode, Json<File>)> {
    app.limits.file(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let here = Locked::open(&mut tx, caller, id).await?;
    if here.kind == Kind::Own && !here.is_approved {
        return Err(NOT_APPROVED);
    }
    if people::is_closed(&mut tx, id).await? {
        return Err(NOT_REACHABLE);
    }
    let waits_for_an_answer: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM conversation_people
             WHERE conversation_id = $1 AND user_id <> $2 AND NOT accepted)",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if here.kind == Kind::Pair && waits_for_an_answer {
        return Err(NOT_ACCEPTED);
    }
    let file =
        files::reserve(&app, &mut tx, caller, Place::Conversation(id), "", body.size).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(file)))
}

/// Notes that these files were sent, so that others can load them.
pub async fn attach(
    db: &mut PgConnection,
    caller: Caller,
    conversation: Uuid,
    ids: &[Uuid],
) -> Result<()> {
    if ids.is_empty() {
        return Ok(());
    }
    let sent = sqlx::query(
        "UPDATE files SET sent_direct = true
         WHERE id = ANY($1) AND conversation_id = $2 AND uploader_id = $3
             AND uploaded AND NOT sent_direct",
    )
    .bind(ids)
    .bind(conversation)
    .bind(caller.user_id)
    .execute(db)
    .await?;
    if sent.rows_affected() != ids.len() as u64 {
        return invalid("One of the files is not ready, or was already sent.");
    }
    Ok(())
}

/// Whether this person is in the conversation that a file belongs to.
pub async fn may_load(db: &mut PgConnection, caller: Caller, conversation: Uuid) -> Result<bool> {
    let may = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM conversation_people
             WHERE conversation_id = $1 AND user_id = $2 AND NOT declined)",
    )
    .bind(conversation)
    .bind(caller.user_id)
    .fetch_one(db)
    .await?;
    Ok(may)
}
