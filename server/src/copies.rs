//! Saving a copy of a text channel. The app reads the messages and files as it always does, and
//! makes the copy on the person's device. Here it asks how much that is, and tells the channel
//! and the log before it begins. That is a promise of our app: whoever can read a channel can
//! copy it in other ways too.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    error::{Error, Result, is_duplicate},
    events::{self, Event},
    extract::{Json, Path, Query},
    log::Entry,
    messages::{self, Message, NONCE_USED},
    overrides::Place,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// What apps show that don't know such lines. The name of whoever saved it stands above.
const LINE: &str = "Saved a copy of this channel";

#[derive(Deserialize)]
pub struct Wanted {
    #[serde(default, with = "time::serde::rfc3339::option")]
    since: Option<OffsetDateTime>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    until: Option<OffsetDateTime>,
    /// Files with more bytes are left out.
    largest: Option<i64>,
}

/// What a copy would hold. A thread belongs to the moment when it began.
#[derive(Serialize, sqlx::FromRow)]
pub struct Size {
    messages: i64,
    /// By the endings of their names, as apps do before they load a file.
    pictures: i64,
    others: i64,
    /// Of all these files.
    bytes: i64,
    left_out: i64,
    left_out_bytes: i64,
    /// The first and last message outside of threads, so that an app reads no others.
    first_seq: Option<i64>,
    last_seq: Option<i64>,
}

#[derive(Deserialize)]
pub struct Create {
    nonce: Uuid,
}

pub async fn size(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Size>> {
    app.limits.search(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    require(&mut db, &access, channel_id).await?;
    let size = sqlx::query_as(
        "WITH found AS (
             SELECT m.id, root.seq, m.deleted_at IS NOT NULL AS deleted
             FROM messages m JOIN messages root ON root.id = coalesce(m.thread_root_id, m.id)
             -- The app leaves out the talks of game clubs, which can be closed for the person.
             WHERE m.channel_id = $1
                 AND NOT EXISTS (SELECT FROM club_parts p WHERE p.root_id = root.id)
                 AND ($2::timestamptz IS NULL OR root.created_at >= $2)
                 AND ($3::timestamptz IS NULL OR root.created_at < $3)),
         shared AS (
             SELECT f.size, $4::bigint IS NULL OR f.size <= $4 AS fits,
                 f.name ~* '\\.(jpe?g|png|gif|webp)$' AS is_picture
             FROM files f JOIN found ON found.id = f.message_id
             WHERE f.clearing_id IS NULL AND f.replaced_at IS NULL)
         SELECT m.*, f.* FROM
             (SELECT count(*) FILTER (WHERE NOT deleted) AS messages,
                 min(seq) FILTER (WHERE NOT deleted) AS first_seq,
                 max(seq) FILTER (WHERE NOT deleted) AS last_seq FROM found) m,
             (SELECT count(*) FILTER (WHERE fits AND is_picture) AS pictures,
                 count(*) FILTER (WHERE fits AND NOT is_picture) AS others,
                 coalesce(sum(size) FILTER (WHERE fits), 0)::bigint AS bytes,
                 count(*) FILTER (WHERE NOT fits) AS left_out,
                 coalesce(sum(size) FILTER (WHERE NOT fits), 0)::bigint AS left_out_bytes
             FROM shared) f",
    )
    .bind(channel_id)
    .bind(wanted.since)
    .bind(wanted.until)
    .bind(wanted.largest)
    .fetch_one(&mut *db)
    .await?;
    Ok(Json(size))
}

/// Tells the channel and the log. The app saves nothing until this has worked. As with a
/// message, sending the same nonce again changes nothing.
pub async fn announce(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Message>)> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    require(&mut tx, &access, channel_id).await?;
    let sent: Option<(Uuid, Uuid, bool)> = sqlx::query_as(
        "SELECT id, channel_id, saved_copy AND deleted_at IS NULL FROM messages
         WHERE author_id = $1 AND nonce = $2",
    )
    .bind(caller.user_id)
    .bind(body.nonce)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((id, sent_to, is_line)) = sent {
        if sent_to != channel_id || !is_line {
            return Err(NONCE_USED);
        }
        let message = messages::by_id(&mut tx, id, caller.user_id).await?;
        return Ok((StatusCode::OK, Json(message)));
    }
    let id = Uuid::now_v7();
    let event = Event::MessageCreated { channel: channel_id, message: id };
    let seq = events::emit(&mut tx, access.server_id, event).await?;
    // Without `send_messages`, slow mode and a lockdown: the channel has to learn of it anyway.
    let inserted = sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, author_id, body, nonce, saved_copy)
         VALUES ($1, $2, $3, $4, $5, $6, true)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(seq)
    .bind(caller.user_id)
    .bind(LINE)
    .bind(body.nonce)
    .execute(&mut *tx)
    .await;
    match inserted {
        Err(e) if is_duplicate(&e) => return Err(NONCE_USED),
        other => other?,
    };
    Entry::new("channel_copied").place(Place::Channel(channel_id)).add(&mut tx, &access).await?;
    let message = messages::by_id(&mut tx, id, caller.user_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(message)))
}

async fn require(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<()> {
    access.require_in(channel_id, Permissions::SAVE_COPIES)?;
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(db)
        .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only text channels can be saved."));
    }
    Ok(())
}

/// Fails for a line that tells of a copy, also for whoever saved it.
pub fn refuse_change(message: &Message) -> Result<()> {
    if message.saved_copy {
        return Err(Error::Forbidden("Nobody can change or remove the line about a saved copy."));
    }
    Ok(())
}
