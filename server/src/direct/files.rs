//! Sealed files in a conversation. They have no name here, and this server can't open them.

use axum::http::StatusCode;
use serde::Deserialize;
use sqlx::PgConnection;
use uuid::Uuid;

use super::{Kind, Locked, NOT_ACCEPTED, NOT_APPROVED, NOT_REACHABLE, News, State, news, people};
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
    go_directly: bool,
) -> Result<()> {
    if ids.is_empty() {
        return Ok(());
    }
    let sent = sqlx::query(
        "UPDATE files SET sent_direct = true
         WHERE id = ANY($1) AND conversation_id = $2 AND uploader_id = $3
             AND (uploaded OR $4) AND NOT sent_direct",
    )
    .bind(ids)
    .bind(conversation)
    .bind(caller.user_id)
    .bind(go_directly)
    .execute(&mut *db)
    .await?;
    if sent.rows_affected() != ids.len() as u64 {
        return invalid("One of the files is not ready, or was already sent.");
    }
    sqlx::query(
        "INSERT INTO file_waits (file_id, session_id)
         SELECT f.id, s.id FROM unnest($1::uuid[]) AS f (id), direct_members m
         JOIN sessions s ON s.id = m.session_id
         WHERE m.conversation_id = $2 AND s.id <> $3",
    )
    .bind(ids)
    .bind(conversation)
    .bind(caller.session_id)
    .execute(db)
    .await?;
    Ok(())
}

/// Undoes `attach`, for a message that has to be sent again.
pub async fn detach(db: &mut PgConnection, ids: &[Uuid]) -> Result<()> {
    for query in [
        "UPDATE files SET sent_direct = false WHERE id = ANY($1)",
        "DELETE FROM file_waits WHERE file_id = ANY($1)",
    ] {
        sqlx::query(query).bind(ids).execute(&mut *db).await?;
    }
    Ok(())
}

/// Tells the others that the contents of a file are here now, after its message.
pub async fn tell_uploaded(db: &mut PgConnection, conversation: Uuid, file_id: Uuid) -> Result<()> {
    news::tell_all(db, conversation, News::File { conversation_id: conversation, file_id }).await
}

/// This device has a file, or doesn't want it. The last one makes the server delete it. The
/// answer is the same for a file that is gone or never was.
pub async fn has_file(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    // One at a time, or two at once could both take the other for the last.
    sqlx::query("SELECT FROM files WHERE id = $1 AND sent_direct FOR UPDATE")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    let changed = sqlx::query("DELETE FROM file_waits WHERE file_id = $1 AND session_id = $2")
        .bind(id)
        .bind(caller.session_id)
        .execute(&mut *tx)
        .await?;
    if changed.rows_affected() > 0 {
        let query = concat!("DELETE FROM files f WHERE f.id = $1 AND NOT ", is_waited_for!());
        sqlx::query(query).bind(id).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(StatusCode::NO_CONTENT)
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
