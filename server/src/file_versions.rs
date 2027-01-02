//! New versions of a file that was sent in a channel. Its message shows the newest one. Nothing
//! is swapped in secret: each new version comes with a line in the channel, which whoever put it
//! in can't take back.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event},
    extract::{Json, Path},
    files, forms,
    messages::{self, Message, NONCE_USED},
    permissions::Permissions,
    slow_mode, threads,
};

type State = axum::extract::State<App>;

/// When a file `f` of a message `m` was put in.
macro_rules! put_in_at {
    () => {
        "CASE WHEN f.version IS NULL THEN m.created_at ELSE f.created_at END"
    };
}
pub(crate) use put_in_at;

/// How many of a file stay, with the newest.
const KEPT: i64 = 10;

/// On the line about a new version. The body then says the same.
#[derive(Clone, Serialize, Deserialize)]
pub struct Notice {
    /// The message with the file.
    message_id: Uuid,
    version: i32,
    name: String,
}

#[derive(Deserialize)]
pub struct Add {
    /// Uploaded to the same channel beforehand, like any other file.
    file_id: Uuid,
    nonce: Uuid,
}

#[derive(Serialize, sqlx::FromRow)]
struct Version {
    id: Uuid,
    version: i32,
    name: String,
    size: i64,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    /// As in `File`.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    cleared: bool,
}

#[derive(Serialize)]
pub struct Versions {
    versions: Vec<Version>,
}

/// All that are left, the newest first. The id of any of them leads here.
pub async fn list(app: State, caller: Caller, Path(file_id): Path<Uuid>) -> Result<Json<Versions>> {
    let mut db = app.db.acquire().await?;
    let message_id: Uuid = sqlx::query_scalar(
        "SELECT message_id FROM files
         WHERE id = $1 AND message_id IS NOT NULL AND channel_id IS NOT NULL",
    )
    .bind(file_id)
    .fetch_one(&mut *db)
    .await?;
    let (message, _) = messages::find_visible(&mut db, message_id, caller.user_id).await?;
    if message.is_closed() {
        return Err(Error::NotFound);
    }
    let versions = sqlx::query_as(concat!(
        "SELECT f.id, coalesce(f.version, 1) AS version, f.name, f.size, ",
        put_in_at!(),
        " AS created_at, f.clearing_id IS NOT NULL AS cleared
         FROM files this JOIN files f ON f.message_id = this.message_id
             AND f.position = this.position
         JOIN messages m ON m.id = f.message_id
         WHERE this.id = $1 ORDER BY f.version DESC NULLS LAST"
    ))
    .bind(file_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Versions { versions }))
}

/// Puts an uploaded file in the place of one in a message, and says so in the channel. Sending
/// the same nonce again returns the first line, as with any message.
pub async fn add(
    app: State,
    caller: Caller,
    Path(old_id): Path<Uuid>,
    Json(body): Json<Add>,
) -> Result<(StatusCode, Json<Message>)> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let holder: Option<Uuid> = sqlx::query_scalar(
        "SELECT message_id FROM files
         WHERE id = $1 AND message_id IS NOT NULL AND channel_id IS NOT NULL",
    )
    .bind(old_id)
    .fetch_optional(&mut *tx)
    .await?;
    let found = match holder {
        Some(id) => Some(messages::lock_message(&mut tx, id, caller.user_id).await?),
        None => None,
    };
    // After the lock, for the same request twice at once. Also if the old one is gone since.
    let sent: Option<(Uuid, bool)> = sqlx::query_as(
        "SELECT id, new_version IS NOT NULL FROM messages WHERE author_id = $1 AND nonce = $2",
    )
    .bind(caller.user_id)
    .bind(body.nonce)
    .fetch_optional(&mut *tx)
    .await?;
    match sent {
        Some((id, true)) => {
            let (line, _) = messages::find_visible(&mut tx, id, caller.user_id).await?;
            return Ok((StatusCode::OK, Json(line)));
        }
        Some((_, false)) => return Err(NONCE_USED),
        None => {}
    }
    let (message, access) = found.ok_or(Error::NotFound)?;
    let channel_id = message.channel_id;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the person who sent a file can add a version of it."));
    }
    // The file is one of its answers.
    forms::refuse_edit(&message)?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES | Permissions::ATTACH_FILES)?;
    may_add_line(&mut tx, &message).await?;

    let (position, version, is_gif, is_replaced): (i32, i32, bool, bool) = sqlx::query_as(
        "SELECT position, coalesce(version, 1) + 1, gif_id IS NOT NULL, replaced_at IS NOT NULL
         FROM files WHERE id = $1",
    )
    .bind(old_id)
    .fetch_one(&mut *tx)
    .await?;
    if is_gif {
        return Err(Error::Conflict("A GIF of the server has no versions."));
    }
    if is_replaced {
        return Err(Error::Conflict("There is a newer version of this file already."));
    }
    let slow_mode_seconds: i32 =
        sqlx::query_scalar("SELECT slow_mode_seconds FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_one(&mut *tx)
            .await?;
    slow_mode::write(&mut tx, &access, channel_id, slow_mode_seconds).await?;
    // From now on, `created_at` is when it was put in.
    let name: Option<String> = sqlx::query_scalar(
        "UPDATE files SET message_id = $2, position = $3, version = $4, created_at = now()
         WHERE id = $1 AND channel_id = $5 AND uploader_id = $6
             AND uploaded AND message_id IS NULL AND board_id IS NULL AND gif_id IS NULL
         RETURNING name",
    )
    .bind(body.file_id)
    .bind(message.id)
    .bind(position)
    .bind(version)
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(name) = name else {
        return invalid("That file is not ready, or was already sent.");
    };
    sqlx::query("UPDATE files SET replaced_at = now() WHERE id = $1")
        .bind(old_id)
        .execute(&mut *tx)
        .await?;
    // The older one stays on the photo wall. Whoever wanted it off the wall gets the same for this.
    sqlx::query(
        "INSERT INTO wall (file_id, stays_off, for_good)
         SELECT $2, true, for_good FROM wall WHERE file_id = $1 AND stays_off",
    )
    .bind(old_id)
    .bind(body.file_id)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "DELETE FROM files WHERE id IN (
             SELECT id FROM files WHERE message_id = $1 AND position = $2
             ORDER BY version DESC NULLS LAST OFFSET $3)",
    )
    .bind(message.id)
    .bind(position)
    .bind(KEPT)
    .execute(&mut *tx)
    .await?;

    let id = Uuid::now_v7();
    let event = Event::MessageCreated { channel: channel_id, message: id };
    let seq = events::emit(&mut tx, access.server_id, event).await?;
    let inserted = sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, author_id, thread_root_id, body, nonce,
             new_version)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(seq)
    .bind(caller.user_id)
    .bind(message.thread_root_id)
    .bind(format!("Put in version {version} of {name}"))
    .bind(body.nonce)
    .bind(sqlx::types::Json(Notice { message_id: message.id, version, name }))
    .execute(&mut *tx)
    .await;
    match inserted {
        // Sent to another server at the same moment, with the same nonce.
        Err(e) if is_duplicate(&e) => return Err(NONCE_USED),
        other => other?,
    };
    if let Some(root_id) = message.thread_root_id {
        let reply = threads::Reply { root_id, channel_id, seq };
        threads::follow_after_reply(&mut tx, reply, &access, vec![]).await?;
    }
    let event = Event::MessageUpdated { channel: channel_id, message: message.id };
    events::emit(&mut tx, access.server_id, event).await?;
    let line = messages::by_id(&mut tx, id, caller.user_id).await?;
    tx.commit().await?;
    // The oldest may have gone.
    files::wake_remover(&app);
    Ok((StatusCode::CREATED, Json(line)))
}

/// Checks that the channel or thread still takes a line beside this message.
async fn may_add_line(db: &mut PgConnection, message: &Message) -> Result<()> {
    if let Some(root_id) = message.thread_root_id {
        let root = messages::by_ids(db, &[root_id], None).await?.pop().ok_or(Error::NotFound)?;
        if root.deleted {
            return Err(Error::Conflict("The message that started this thread was deleted."));
        }
        return Ok(());
    }
    let form_only: bool = sqlx::query_scalar("SELECT form_only FROM channels WHERE id = $1")
        .bind(message.channel_id)
        .fetch_one(db)
        .await?;
    if form_only { Err(forms::NEEDED) } else { Ok(()) }
}

/// Deletes one older version, for whoever sent it. The newest goes only with its message, or an
/// older one would come back without a word.
pub async fn remove(app: &App, caller: Caller, file_id: Uuid) -> Result<()> {
    let mut tx = app.db.begin().await?;
    let message_id: Uuid = sqlx::query_scalar(
        "SELECT message_id FROM files
         WHERE id = $1 AND uploader_id = $2 AND replaced_at IS NOT NULL",
    )
    .bind(file_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    let removed = sqlx::query("DELETE FROM files WHERE id = $1 AND replaced_at IS NOT NULL")
        .bind(file_id)
        .execute(&mut *tx)
        .await?;
    if removed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
    events::emit(&mut tx, access.server_id, event).await?;
    tx.commit().await?;
    Ok(())
}

/// Nobody can change such a line.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.new_version.is_some() {
        return Err(Error::Forbidden("Nobody can change what it says about a new version."));
    }
    Ok(())
}

/// Nor can whoever put in the version delete it alone.
pub fn refuse_own_deletion(message: &Message, user_id: Uuid) -> Result<()> {
    if message.new_version.is_some() && message.author_id == user_id {
        return Err(Error::Forbidden("This line goes when you delete the message with the file."));
    }
    Ok(())
}

/// The lines about the files of these messages, which go with them. One that is hidden because of
/// a report can't be shown again after this.
pub async fn line_ids(db: &mut PgConnection, messages: &[Uuid]) -> Result<Vec<Uuid>> {
    let messages: Vec<String> = messages.iter().map(Uuid::to_string).collect();
    sqlx::query("DELETE FROM hidden_messages WHERE new_version->>'message_id' = ANY($1)")
        .bind(&messages)
        .execute(&mut *db)
        .await?;
    Ok(sqlx::query_scalar(
        "SELECT id FROM messages WHERE new_version->>'message_id' = ANY($1) ORDER BY seq",
    )
    .bind(&messages)
    .fetch_all(db)
    .await?)
}

/// The same for one message, with all that is in the lines.
pub async fn lines_to_erase(db: &mut PgConnection, message_id: Uuid) -> Result<Vec<Message>> {
    let ids = line_ids(db, &[message_id]).await?;
    if ids.is_empty() { Ok(vec![]) } else { messages::by_ids(db, &ids, None).await }
}

/// Shows the lines again that were hidden with a message, and returns their ids. `lines` has the
/// `id`, `body` and `new_version` of each.
pub async fn bring_back(db: &mut PgConnection, lines: &serde_json::Value) -> Result<Vec<Uuid>> {
    Ok(sqlx::query_scalar(
        "UPDATE messages m SET body = l.body, new_version = l.new_version, deleted_at = NULL
         FROM jsonb_to_recordset($1) AS l (id uuid, body text, new_version jsonb)
         WHERE m.id = l.id AND m.author_id IS NOT NULL RETURNING m.id",
    )
    .bind(lines)
    .fetch_all(db)
    .await?)
}
