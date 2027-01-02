//! Messages that people keep easy to find in a channel.

use std::collections::HashMap;

use serde::Serialize;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App, access,
    access::Access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages::{self, Message},
    overrides::Place,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// How many messages can be pinned in one channel. Also what `list` has to load at once.
const PINS_PER_CHANNEL: i64 = 100;

#[derive(Serialize)]
pub struct Pins {
    /// The newest pin first.
    pins: Vec<Pin>,
}

#[derive(Serialize)]
struct Pin {
    message: Message,
    #[serde(flatten)]
    by: By,
}

#[derive(Serialize, sqlx::FromRow)]
struct By {
    #[serde(skip)]
    message_id: Uuid,
    /// The nil id if they deleted their account.
    pinned_by: Uuid,
    pinned_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    pinned_at: OffsetDateTime,
}

/// What is pinned in a channel.
pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Pins>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let found: Vec<By> = sqlx::query_as(
        "SELECT p.message_id, p.pinned_at,
             coalesce(p.pinned_by, '00000000-0000-0000-0000-000000000000') AS pinned_by,
             coalesce(u.display_name, 'Deleted account') AS pinned_by_name
         FROM pins p LEFT JOIN users u ON u.id = p.pinned_by
         WHERE p.channel_id = $1 ORDER BY p.seq DESC",
    )
    .bind(channel_id)
    .fetch_all(&mut *db)
    .await?;
    let ids: Vec<Uuid> = found.iter().map(|by| by.message_id).collect();
    let loaded = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    let mut loaded: HashMap<Uuid, Message> = loaded.into_iter().map(|m| (m.id, m)).collect();
    // One that was deleted or unpinned between the two queries is left out.
    let pins = found
        .into_iter()
        .filter_map(|by| Some(Pin { message: loaded.remove(&by.message_id)?, by }))
        .filter(|pin| pin.message.pinned)
        .collect();
    Ok(Json(Pins { pins }))
}

/// Pinning a message twice is the same as pinning it once.
pub async fn pin(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (channel_id, access) = lock(&mut tx, id, caller.user_id).await?;
    // Read now that nothing can change: the message may have just been deleted.
    let (is_pinned, count, kind, is_by_person): (bool, i64, Kind, bool) = sqlx::query_as(
        "SELECT EXISTS (SELECT FROM pins WHERE message_id = m.id),
             (SELECT count(*) FROM pins WHERE channel_id = m.channel_id), c.kind,
             m.kind = 'message'
         FROM messages m JOIN channels c ON c.id = m.channel_id
         WHERE m.id = $1 AND m.deleted_at IS NULL",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only messages in text channels can be pinned."));
    }
    if !is_by_person {
        return Err(Error::Conflict("Only messages that a person wrote can be pinned."));
    }
    if !is_pinned {
        if count >= PINS_PER_CHANNEL {
            return Err(Error::Conflict(
                "This channel has 100 pins, which is the most. Unpin one first.",
            ));
        }
        let event = Event::MessageUpdated { channel: channel_id, message: id };
        let seq = events::emit(&mut tx, access.server_id, event).await?;
        sqlx::query(
            "INSERT INTO pins (message_id, channel_id, seq, pinned_by) VALUES ($1, $2, $3, $4)",
        )
        .bind(id)
        .bind(channel_id)
        .bind(seq)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
        log(&mut tx, "message_pinned", id, channel_id, &access).await?;
    }
    let message = messages::by_id(&mut tx, id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(message))
}

pub async fn unpin(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (channel_id, access) = lock(&mut tx, id, caller.user_id).await?;
    if remove(&mut tx, id).await? {
        let event = Event::MessageUpdated { channel: channel_id, message: id };
        events::emit(&mut tx, access.server_id, event).await?;
        log(&mut tx, "message_unpinned", id, channel_id, &access).await?;
    }
    let message = messages::by_id(&mut tx, id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(message))
}

/// Takes away the pin of a message, and says whether it had one.
pub async fn remove(db: &mut PgConnection, message_id: Uuid) -> Result<bool> {
    let removed =
        sqlx::query("DELETE FROM pins WHERE message_id = $1").bind(message_id).execute(db).await?;
    Ok(removed.rows_affected() > 0)
}

/// Finds the channel of a message, for someone who may pin there.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Uuid, Access)> {
    let (message, access) = messages::lock_message(db, id, user_id).await?;
    access.require_in(message.channel_id, Permissions::PIN_MESSAGES)?;
    Ok((message.channel_id, access))
}

async fn log(
    db: &mut PgConnection,
    action: &'static str,
    message_id: Uuid,
    channel_id: Uuid,
    access: &Access,
) -> Result<()> {
    let author: Option<Uuid> = sqlx::query_scalar("SELECT author_id FROM messages WHERE id = $1")
        .bind(message_id)
        .fetch_one(&mut *db)
        .await?;
    let entry = Entry::new(action).place(Place::Channel(channel_id)).person(author);
    entry.detail("message_id", message_id).add(db, access).await
}
