//! What people stream, now and before, and where the chat of each stream hangs from. The
//! rules are in `docs/streams.md`. The picture never comes past here.

use std::{
    collections::{HashMap, HashSet},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use tokio::time::{self, MissedTickBehavior};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    counters,
    error::{Error, Result, is_duplicate},
    events::{self, Event},
    extract::{Json, Path, Query},
    keys,
    log::Entry,
    messages::{self, Message, NONCE_USED},
    overrides::Place,
    permissions::Permissions,
    planned, stream_follows, text,
};

type State = axum::extract::State<App>;

const EVERY: Duration = Duration::from_secs(5);
/// How long a stream goes on while its device shares nothing. Long enough to start, and to
/// come back after a restart of this server.
const LOST_FOR: Duration = Duration::from_secs(60);

#[derive(Deserialize)]
pub struct Create {
    /// Empty when the person gave none.
    #[serde(default)]
    title: String,
    /// As for a message.
    nonce: Uuid,
    /// Whether people who follow this person hear of it. An app that doesn't know of this
    /// never asked its user, so then nobody does.
    #[serde(default)]
    tell_followers: bool,
    /// False if it is not the one that this person planned in that channel.
    #[serde(default = "yes")]
    is_planned: bool,
}

fn yes() -> bool {
    true
}

#[derive(Serialize)]
pub struct Started {
    #[serde(flatten)]
    message: Message,
    /// What the server signs with in the stream's watch group. Someone in a call has it from
    /// there, but a stream does not need the call. `None` if calls have no keys here.
    server_key: Option<keys::Bytes>,
}

#[derive(Serialize)]
pub struct Streams {
    /// The newest first, as in `ended`.
    running: Vec<Message>,
    ended: Vec<Message>,
    /// Whether more have ended.
    has_more: bool,
}

#[derive(Deserialize)]
pub struct Page {
    /// Ended streams whose message is older than this `seq`.
    before: Option<i64>,
    limit: Option<i64>,
}

/// The text of the message is the title, so editing that message changes it.
pub fn title(value: &str) -> Result<String> {
    text::line("The title", value, 100)
}

/// Says that this device streams from now on. Another stream of the same device ends.
pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Started>)> {
    app.limits.message(caller.user_id)?;
    let title = title(&body.title)?;
    if app.config.calls.is_none() {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    }
    let server_key = app.keys.server_key();
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    if !access.channel(channel_id).contains(Permissions::STREAM) {
        return Err(Error::Forbidden("You may not stream in that channel."));
    }
    let new = New {
        channel_id,
        title,
        nonce: body.nonce,
        video_from: None,
        may_be_planned: body.is_planned,
    };
    let begun = begin(&mut tx, &access, caller, new).await?;
    if begun.is_new && body.is_planned {
        planned::stream_started(&mut tx, caller.user_id, channel_id, begun.id).await?;
    }
    let message = messages::by_id(&mut tx, begun.id, caller.user_id).await?;
    tx.commit().await?;
    app.keys.end_streams(&begun.ended);
    if begun.is_new && body.tell_followers {
        let stream = stream_follows::Started {
            streamer: caller.user_id,
            server_id: access.server_id,
            channel_id,
            message_id: begun.id,
        };
        stream_follows::tell(&app, stream);
    }
    let status = if begun.is_new { StatusCode::CREATED } else { StatusCode::OK };
    Ok((status, Json(Started { message, server_key })))
}

pub struct New {
    pub channel_id: Uuid,
    pub title: String,
    pub nonce: Uuid,
    /// For a video that people watch together: the service that has it. No device streams it.
    pub video_from: Option<&'static str>,
    /// Whether a stream that this person planned in that channel can begin with it.
    pub may_be_planned: bool,
}

pub struct Begun {
    pub id: Uuid,
    /// False if the same request came before.
    pub is_new: bool,
    /// What this one took the place of.
    pub ended: Vec<Uuid>,
}

/// Makes the message and the stream. A device has one stream at a time, and a person one video.
/// Lock the server and check the permissions first.
pub async fn begin(
    db: &mut PgConnection,
    access: &Access,
    caller: Caller,
    new: New,
) -> Result<Begun> {
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(new.channel_id)
        .fetch_one(&mut *db)
        .await?;
    if kind != Kind::Voice {
        return Err(Error::Forbidden("Text channels do not hold streams."));
    }

    let made: Option<(Uuid, Uuid, bool)> = sqlx::query_as(
        "SELECT m.id, m.channel_id,
             s.message_id IS NOT NULL AND s.video_from IS NOT DISTINCT FROM $3
         FROM messages m LEFT JOIN streams s ON s.message_id = m.id
         WHERE m.author_id = $1 AND m.nonce = $2",
    )
    .bind(caller.user_id)
    .bind(new.nonce)
    .bind(new.video_from)
    .fetch_optional(&mut *db)
    .await?;
    if let Some((id, made_in, is_same_kind)) = made {
        if made_in != new.channel_id || !is_same_kind {
            return Err(NONCE_USED);
        }
        return Ok(Begun { id, is_new: false, ended: Vec::new() });
    }
    // Its title is a message that everyone in the channel sees.
    access.require_open(new.channel_id)?;

    let session = new.video_from.is_none().then_some(caller.session_id);
    let ended: Vec<Uuid> = match session {
        Some(session) => {
            sqlx::query_scalar(
                "SELECT message_id FROM streams WHERE session_id = $1 AND ended_at IS NULL",
            )
            .bind(session)
            .fetch_all(&mut *db)
            .await?
        }
        None => {
            sqlx::query_scalar(
                "SELECT m.id FROM videos v JOIN messages m ON m.id = v.message_id
                 WHERE m.author_id = $1",
            )
            .bind(caller.user_id)
            .fetch_all(&mut *db)
            .await?
        }
    };
    for id in &ended {
        end_one(db, *id).await?;
    }
    let id = Uuid::now_v7();
    let event = Event::MessageCreated { channel: new.channel_id, message: id };
    let seq = events::emit(db, access.server_id, event).await?;
    let inserted = sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(id)
    .bind(new.channel_id)
    .bind(seq)
    .bind(caller.user_id)
    .bind(new.title)
    .bind(new.nonce)
    .execute(&mut *db)
    .await;
    match inserted {
        Err(e) if is_duplicate(&e) => return Err(NONCE_USED),
        other => other?,
    };
    let inserted = sqlx::query(
        "INSERT INTO streams (message_id, channel_id, session_id, video_from, may_be_planned)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(id)
    .bind(new.channel_id)
    .bind(session)
    .bind(new.video_from)
    .bind(new.may_be_planned)
    .execute(&mut *db)
    .await;
    match inserted {
        // The same device started one in another server at this very moment.
        Err(e) if is_duplicate(&e) => {
            return Err(Error::Conflict("This device has just started another stream."));
        }
        other => other?,
    };
    Ok(Begun { id, is_new: true, ended })
}

/// Only for the person who streams. A video can also be ended by whoever may take that person out
/// of the channel. It does no harm to one that has ended.
pub async fn end(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, id, caller.user_id).await?;
    if !message.is_stream {
        return Err(Error::NotFound);
    }
    let is_own = message.author_id == caller.user_id;
    if !is_own {
        // Taking them out ends a stream too, but a video would go on for a moment.
        if message.video_from.is_none() {
            return Err(Error::Forbidden("Only the person who streams can end a stream."));
        }
        access.require_in(message.channel_id, Permissions::TAKE_OUT_MEMBERS)?;
        access.require_above_member(&mut tx, message.author_id).await?;
    }
    let has_ended = end_one(&mut tx, id).await?;
    if has_ended && !is_own {
        Entry::new("video_ended")
            .place(Place::Channel(message.channel_id))
            .person(message.author_id)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    app.keys.end_streams(&[id]);
    app.videos.tell([id]);
    Ok(StatusCode::NO_CONTENT)
}

/// The streams in the channels that the person can see.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Streams>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let limit = messages::page_size(page.limit);
    let running: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.id FROM streams s JOIN messages m ON m.id = s.message_id
         WHERE s.channel_id = ANY($1) AND s.ended_at IS NULL",
    )
    .bind(&channels)
    .fetch_all(&mut *db)
    .await?;
    // Like a channel's messages: a deleted one still shows while there is a chat.
    let mut ended: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.id FROM streams s JOIN messages m ON m.id = s.message_id
         WHERE s.channel_id = ANY($1) AND s.ended_at IS NOT NULL AND m.seq < $2
             AND (m.deleted_at IS NULL OR EXISTS (SELECT FROM messages r
                 WHERE r.thread_root_id = m.id AND r.deleted_at IS NULL))
         ORDER BY m.seq DESC LIMIT $3",
    )
    .bind(&channels)
    .bind(page.before.unwrap_or(i64::MAX))
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = ended.len() as i64 > limit;
    ended.truncate(limit as usize);
    let mut newest_first = async |ids: &[Uuid]| {
        let mut found = messages::by_ids(&mut db, ids, Some(caller.user_id)).await?;
        found.sort_by_key(|message| std::cmp::Reverse(message.seq));
        Ok::<_, Error>(found)
    };
    let (running, ended) = (newest_first(&running).await?, newest_first(&ended).await?);
    Ok(Json(Streams { running, ended, has_more }))
}

/// Answers false if it had ended already. What was watched is forgotten.
pub async fn end_one(db: &mut PgConnection, id: Uuid) -> Result<bool> {
    let server: Option<Uuid> = sqlx::query_scalar(
        "SELECT c.server_id FROM streams s JOIN channels c ON c.id = s.channel_id
         WHERE s.message_id = $1 AND s.ended_at IS NULL",
    )
    .bind(id)
    .fetch_optional(&mut *db)
    .await?;
    let Some(server) = server else { return Ok(false) };
    // Before the rows, as whoever pauses a video does. Otherwise each could wait for the other.
    events::lock_server(db, server).await?;
    let ended: Option<(Uuid, Uuid)> = sqlx::query_as(
        "UPDATE streams s SET ended_at = now() FROM channels c
         WHERE s.message_id = $1 AND s.ended_at IS NULL AND c.id = s.channel_id
         RETURNING c.id, c.server_id",
    )
    .bind(id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((channel, server_id)) = ended else { return Ok(false) };
    sqlx::query("DELETE FROM videos WHERE message_id = $1").bind(id).execute(&mut *db).await?;
    counters::take_off_stream(db, id).await?;
    events::emit(db, server_id, Event::MessageUpdated { channel, message: id }).await?;
    Ok(true)
}

/// True if this device started that stream in that channel, and it has not ended.
pub async fn is_running(
    db: &PgPool,
    id: Uuid,
    (user, session): (Uuid, Uuid),
    channel_id: Uuid,
) -> Result<bool> {
    let found = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM streams s JOIN sessions o ON o.id = s.session_id
             WHERE s.message_id = $1 AND s.channel_id = $2 AND s.ended_at IS NULL
                 AND o.id = $3 AND o.user_id = $4)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(session)
    .bind(user)
    .fetch_one(db)
    .await?;
    Ok(found)
}

/// Which of these have not ended.
pub async fn still_running(db: &PgPool, ids: &[Uuid]) -> Result<HashSet<Uuid>> {
    if ids.is_empty() {
        return Ok(HashSet::new());
    }
    let running: Vec<Uuid> = sqlx::query_scalar(
        "SELECT message_id FROM streams WHERE message_id = ANY($1) AND ended_at IS NULL",
    )
    .bind(ids)
    .fetch_all(db)
    .await?;
    Ok(running.into_iter().collect())
}

/// Ends what is still shared of streams that have ended, such as one that was ended while its
/// app was about to share.
async fn end_shares(app: &App) -> Result<()> {
    let shared: Vec<Uuid> = app.keys.running_streams().into_iter().map(|s| s.1).collect();
    if shared.is_empty() {
        return Ok(());
    }
    let ended: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM unnest($1::uuid[]) id WHERE NOT EXISTS
             (SELECT FROM streams s WHERE s.message_id = id AND s.ended_at IS NULL)",
    )
    .bind(shared)
    .fetch_all(&app.db)
    .await?;
    app.keys.end_streams(&ended);
    Ok(())
}

/// Ends the streams whose device is gone, for ever. `videos::watch` looks after videos.
pub async fn watch(app: App) {
    let mut ticks = time::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut seen = Seen::default();
    loop {
        ticks.tick().await;
        let is_sharing = |device, channel| app.keys.is_sharer(device, channel);
        let done = seen.end_lost(&app.db, Instant::now(), is_sharing).await;
        if let Err(error) = done.and(end_shares(&app).await) {
            tracing::warn!(?error, "could not look for streams that have ended");
        }
    }
}

/// When each running stream was last known to go on.
#[derive(Default)]
struct Seen(HashMap<Uuid, Instant>);

impl Seen {
    async fn end_lost(
        &mut self,
        db: &PgPool,
        now: Instant,
        is_sharing: impl Fn((Uuid, Uuid), Uuid) -> bool,
    ) -> Result<()> {
        let running: Vec<(Uuid, Uuid, Option<Uuid>, Option<Uuid>)> = sqlx::query_as(
            "SELECT s.message_id, s.channel_id, m.author_id, s.session_id
             FROM streams s JOIN messages m ON m.id = s.message_id
             WHERE s.ended_at IS NULL AND s.video_from IS NULL",
        )
        .fetch_all(db)
        .await?;
        self.0.retain(|id, _| running.iter().any(|stream| stream.0 == *id));
        for (id, channel, user, session) in running {
            let last = self.0.entry(id).or_insert(now);
            // Without a session, they signed out or deleted their account.
            let device = user.zip(session);
            if device.is_some_and(|device| is_sharing(device, channel)) {
                *last = now;
            }
            if device.is_none() || now.duration_since(*last) >= LOST_FOR {
                let mut tx = db.begin().await?;
                end_one(&mut tx, id).await?;
                tx.commit().await?;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[sqlx::test]
    async fn a_stream_ends_once_its_device_is_gone(db: PgPool) {
        let [server, user, channel, here, lost, out] = std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 VALUES ('{channel}', '{server}', 'c', '', 0, 'voice');
             INSERT INTO sessions (id, user_id, token_hash, device_name, expires_at)
                 SELECT id::uuid, '{user}', decode(replace(id, '-', ''), 'hex'), '',
                     now() + interval '1 day'
                 FROM unnest(ARRAY['{here}', '{lost}']) id;
             INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
                 SELECT id::uuid, '{channel}', 0, '{user}', '', gen_random_uuid()
                 FROM unnest(ARRAY['{here}', '{lost}', '{out}']) id;
             INSERT INTO streams (message_id, channel_id, session_id) VALUES
                 ('{here}', '{channel}', '{here}'), ('{lost}', '{channel}', '{lost}'),
                 ('{out}', '{channel}', NULL)"
        )))
        .execute(&db)
        .await
        .unwrap();
        let left = async || -> Vec<Uuid> {
            let running = "SELECT message_id FROM streams WHERE ended_at IS NULL ORDER BY 1";
            sqlx::query_scalar(running).fetch_all(&db).await.unwrap()
        };
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let is_sharing = |device, place| (device, place) == ((user, here), channel);
        let mut seen = Seen::default();
        // After a restart this server does not know yet who shares.
        seen.end_lost(&db, at(0), |_, _| false).await.unwrap();
        assert_eq!(left().await, [here, lost]);
        seen.end_lost(&db, at(59), is_sharing).await.unwrap();
        assert_eq!(left().await, [here, lost]);
        seen.end_lost(&db, at(60), is_sharing).await.unwrap();
        assert_eq!(left().await, [here]);
    }
}
