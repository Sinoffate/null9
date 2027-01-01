//! What was meant for someone since they last looked, from all their servers: mentions, replies
//! in threads they follow, and open polls that they have not answered. Ticking something off
//! here leaves its channel unread.

use std::collections::{BTreeMap, HashMap};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::{Duration, OffsetDateTime};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    deletion,
    error::{Result, invalid},
    events::{self, Personal},
    extract::{Json, Path, Query},
    messages::{self, Message},
    threads,
};

type State = axum::extract::State<App>;

/// How far back it goes. `events::clean_up_once` keeps the ticks for as long.
const REACH: Duration = Duration::days(30);

#[derive(Serialize)]
pub struct CatchUp {
    /// The newest first.
    entries: Vec<Entry>,
    has_more: bool,
    /// Every server the person is in.
    servers: HashMap<Uuid, Marks>,
}

#[derive(Serialize)]
struct Entry {
    kind: Kind,
    /// The newest one, when the entry stands for several replies.
    message: Message,
    /// How many more replies in the same thread it stands for. Stops at 99.
    more: i64,
    /// For replies: up to where the person ticked off this thread before.
    seen_seq: i64,
}

#[derive(Clone, Copy, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Kind {
    Mention,
    /// In a thread that the person started.
    Reply,
    /// In another thread that they follow.
    Thread,
    /// Still open, and not answered by the person. Reading it leaves it there.
    Poll,
}

/// For ticking off everything, and for taking that back.
#[derive(Serialize)]
struct Marks {
    /// The newest event when this was read.
    seq: i64,
    /// Up to where the person ticked off everything before.
    seen_seq: i64,
}

#[derive(Deserialize)]
pub struct Page {
    /// Entries older than the one with this message.
    before: Option<Uuid>,
    limit: Option<i64>,
}

#[derive(Deserialize)]
pub struct Tick {
    seen: bool,
}

#[derive(Clone, Copy, Deserialize)]
pub struct SeenTo {
    seq: i64,
    /// Takes back a tick: `seq` replaces this one, if it still stands. Without it, a mark never
    /// moves backwards.
    instead_of: Option<i64>,
}

impl SeenTo {
    fn check(self) -> Result<Self> {
        if self.instead_of.is_some_and(|newer| newer <= self.seq) {
            return invalid("instead_of must be higher than seq.");
        }
        Ok(self)
    }
}

#[derive(Deserialize)]
pub struct AllSeen {
    servers: BTreeMap<Uuid, SeenTo>,
}

#[derive(sqlx::FromRow)]
struct Row {
    kind: Kind,
    id: Uuid,
    more: i64,
    seen_seq: i64,
}

pub async fn list(app: State, caller: Caller, Query(page): Query<Page>) -> Result<Json<CatchUp>> {
    let mut db = app.db.acquire().await?;
    // Read before the entries, so that "All seen" never covers one that was left out here.
    let marks: Vec<(Uuid, i64, i64)> = sqlx::query_as(
        "SELECT s.id, s.last_event, coalesce(c.seq, 0) FROM members m
         JOIN servers s ON s.id = m.server_id
         LEFT JOIN caught_up_servers c ON c.server_id = m.server_id AND c.user_id = m.user_id
         WHERE m.user_id = $1",
    )
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let mut channels = Vec::new();
    for &(server_id, ..) in &marks {
        // None if they left just now.
        if let Some(access) = Access::find(&mut db, server_id, caller.user_id).await? {
            channels.extend(access.visible_channels(&mut db).await?);
        }
    }
    let limit = messages::page_size(page.limit);
    let mut rows = find(&mut db, caller.user_id, &channels, page.before, limit + 1).await?;
    let has_more = rows.len() as i64 > limit;
    rows.truncate(limit as usize);
    let ids: Vec<Uuid> = rows.iter().map(|row| row.id).collect();
    let mut found: HashMap<Uuid, Message> = messages::by_ids(&mut db, &ids, Some(caller.user_id))
        .await?
        .into_iter()
        // One may have been deleted since.
        .filter(|message| !message.deleted)
        .map(|message| (message.id, message))
        .collect();
    let entries = rows
        .into_iter()
        .filter_map(|Row { kind, id, more, seen_seq }| {
            Some(Entry { kind, message: found.remove(&id)?, more, seen_seq })
        })
        .collect();
    let servers =
        marks.into_iter().map(|(id, seq, seen_seq)| (id, Marks { seq, seen_seq })).collect();
    Ok(Json(CatchUp { entries, has_more, servers }))
}

/// Looks only in `channels`, which must be those that the person can see now.
async fn find(
    db: &mut PgConnection,
    user_id: Uuid,
    channels: &[Uuid],
    before: Option<Uuid>,
    limit: i64,
) -> Result<Vec<Row>> {
    let rows = sqlx::query_as(
        "WITH places AS (
             SELECT c.id AS channel_id, coalesce(r.seq, 0) AS read_seq,
                 greatest(m.joined_seq, s.seq) AS seen_seq,
                 coalesce(n.level, m.notify) = 'nothing' OR m.notify_muted OR n.muted IS TRUE
                     AS is_muted
             FROM channels c
             JOIN members m ON m.server_id = c.server_id AND m.user_id = $1
             LEFT JOIN caught_up_servers s ON s.server_id = c.server_id AND s.user_id = $1
             LEFT JOIN channel_notify n ON n.channel_id = c.id AND n.user_id = $1
             LEFT JOIN read_markers r ON r.channel_id = c.id AND r.user_id = $1
             WHERE c.id = ANY($2)),
         asked AS (
             SELECT po.message_id AS id
             FROM polls po
             JOIN messages m ON m.id = po.message_id
             JOIN places p ON p.channel_id = m.channel_id AND NOT p.is_muted
             WHERE po.ends_at > now() AND m.seq > p.seen_seq AND m.deleted_at IS NULL
                 AND m.author_id <> $1
                 AND NOT EXISTS (SELECT FROM poll_votes v
                     WHERE v.message_id = po.message_id AND v.user_id = $1)),
         mentioned AS (
             SELECT x.message_id AS id
             FROM mentions x
             JOIN places p ON p.channel_id = x.channel_id
             JOIN messages m ON m.id = x.message_id
             LEFT JOIN thread_follows f ON f.root_id = m.thread_root_id AND f.user_id = $1
             WHERE x.user_id = $1 AND x.message_id >= $3 AND x.message_id < $4
                 AND x.seq > p.seen_seq
                 -- Leaves out threads that the person does not follow any more.
                 AND x.seq > CASE WHEN m.thread_root_id IS NULL THEN p.read_seq ELSE f.seq END
                 AND NOT EXISTS (SELECT FROM caught_up_mentions c
                     WHERE c.message_id = x.message_id AND c.user_id = $1)
                 -- A poll is listed once, also when its question mentions the person.
                 AND x.message_id NOT IN (SELECT id FROM asked)
             ORDER BY x.message_id DESC LIMIT $5),
         replied AS (
             SELECT newest.id, f.root_id, root.author_id IS NOT DISTINCT FROM $1 AS is_own,
                 unseen.after, coalesce(t.seq, 0) AS seen_seq
             FROM thread_follows f
             JOIN messages root ON root.id = f.root_id
             JOIN places p ON p.channel_id = root.channel_id AND NOT p.is_muted
             LEFT JOIN caught_up_threads t ON t.root_id = f.root_id AND t.user_id = $1
             CROSS JOIN LATERAL (SELECT greatest(f.seq, p.seen_seq, t.seq) AS after) unseen
             CROSS JOIN LATERAL (
                 SELECT r.id FROM messages r
                 WHERE r.thread_root_id = f.root_id AND r.seq > unseen.after
                     AND r.deleted_at IS NULL AND r.author_id <> $1
                     -- Those have an entry of their own.
                     AND NOT EXISTS (SELECT FROM mentions x
                         WHERE x.message_id = r.id AND x.user_id = $1)
                     AND r.id NOT IN (SELECT id FROM asked)
                 ORDER BY r.seq DESC LIMIT 1) newest
             WHERE f.user_id = $1 AND newest.id >= $3 AND newest.id < $4
             ORDER BY newest.id DESC LIMIT $5)
         SELECT 'mention' AS kind, id, 0::bigint AS more, 0::bigint AS seen_seq FROM mentioned
         UNION ALL
         SELECT 'poll', id, 0, 0 FROM asked
         WHERE id >= $3 AND id < $4 AND NOT EXISTS (SELECT FROM caught_up_polls c
             WHERE c.message_id = asked.id AND c.user_id = $1)
         UNION ALL
         SELECT CASE WHEN is_own THEN 'reply' ELSE 'thread' END, id,
             (SELECT count(*) FROM (
                 SELECT FROM messages r
                 WHERE r.thread_root_id = replied.root_id AND r.seq > replied.after
                     AND r.id >= $3 AND r.id < replied.id
                     AND r.deleted_at IS NULL AND r.author_id <> $1
                     AND NOT EXISTS (SELECT FROM mentions x
                         WHERE x.message_id = r.id AND x.user_id = $1)
                     AND r.id NOT IN (SELECT id FROM asked)
                 LIMIT 99) few),
             seen_seq
         FROM replied
         ORDER BY id DESC LIMIT $5",
    )
    .bind(user_id)
    .bind(channels)
    .bind(first_id_at(OffsetDateTime::now_utc() - REACH))
    .bind(before.unwrap_or(Uuid::max()))
    .bind(limit)
    .fetch_all(db)
    .await?;
    Ok(rows)
}

/// The lowest id that a message sent at this moment could have. Within a server, ids are in
/// the order of `seq`, because they are made while the server is locked.
fn first_id_at(moment: OffsetDateTime) -> Uuid {
    let millis = (moment.unix_timestamp_nanos() / 1_000_000) as u64;
    uuid::Builder::from_unix_timestamp_millis(millis, &[0; 10]).into_uuid()
}

/// Ticks off one mention, or takes that back.
pub async fn set_mention(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Tick>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    messages::find_visible(&mut tx, message_id, caller.user_id).await?;
    let changed = sqlx::query(if body.seen {
        // Locked, or the message could be deleted just before this is saved.
        "INSERT INTO caught_up_mentions (message_id, user_id)
         SELECT message_id, user_id FROM mentions
         WHERE message_id = $1 AND user_id = $2 FOR KEY SHARE
         ON CONFLICT DO NOTHING"
    } else {
        "DELETE FROM caught_up_mentions WHERE message_id = $1 AND user_id = $2"
    })
    .bind(message_id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        tell(&mut tx, caller).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Ticks off a poll without answering it, or takes that back.
pub async fn set_poll(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Tick>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    messages::find_visible(&mut tx, message_id, caller.user_id).await?;
    deletion::hold_off(&mut tx, caller.user_id).await?;
    let changed = sqlx::query(if body.seen {
        "INSERT INTO caught_up_polls (message_id, user_id)
         SELECT message_id, $2 FROM polls WHERE message_id = $1 FOR KEY SHARE
         ON CONFLICT DO NOTHING"
    } else {
        "DELETE FROM caught_up_polls WHERE message_id = $1 AND user_id = $2"
    })
    .bind(message_id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        tell(&mut tx, caller).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Ticks off the replies in a thread up to one of them, or takes that back. Mentions among
/// them stay. Does nothing in a thread that the person does not follow.
pub async fn set_thread(
    app: State,
    caller: Caller,
    Path(root_id): Path<Uuid>,
    Json(body): Json<SeenTo>,
) -> Result<StatusCode> {
    let body = body.check()?;
    let mut tx = app.db.begin().await?;
    let access = threads::find_root(&mut tx, root_id, caller.user_id).await?;
    let changed = if let Some(newer) = body.instead_of {
        sqlx::query(
            "UPDATE caught_up_threads SET seq = $3
             WHERE root_id = $1 AND user_id = $2 AND seq = $4",
        )
        .bind(root_id)
        .bind(caller.user_id)
        .bind(body.seq)
        .bind(newer)
    } else {
        sqlx::query(
            "INSERT INTO caught_up_threads (root_id, user_id, seq)
             SELECT f.root_id, f.user_id, least($3, s.last_event)
             FROM thread_follows f JOIN servers s ON s.id = $4
             WHERE f.root_id = $1 AND f.user_id = $2
             FOR KEY SHARE OF f
             ON CONFLICT (user_id, root_id) DO UPDATE SET seq = excluded.seq, at = now()
                 WHERE caught_up_threads.seq < excluded.seq",
        )
        .bind(root_id)
        .bind(caller.user_id)
        .bind(body.seq)
        .bind(access.server_id)
    }
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        tell(&mut tx, caller).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Ticks off everything up to an event in each of these servers, or takes that back. Leaves
/// out servers that the person is not in.
pub async fn set_servers(
    app: State,
    caller: Caller,
    Json(body): Json<AllSeen>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let mut changed = 0;
    // In the order of their ids, so that two devices never wait for each other.
    for (server_id, to) in body.servers {
        let to = to.check()?;
        let done = if let Some(newer) = to.instead_of {
            sqlx::query(
                "UPDATE caught_up_servers SET seq = $3
                 WHERE server_id = $1 AND user_id = $2 AND seq = $4",
            )
            .bind(server_id)
            .bind(caller.user_id)
            .bind(to.seq)
            .bind(newer)
        } else {
            sqlx::query(
                "INSERT INTO caught_up_servers (server_id, user_id, seq)
                 SELECT m.server_id, m.user_id, least($3, s.last_event)
                 FROM members m JOIN servers s ON s.id = m.server_id
                 WHERE m.server_id = $1 AND m.user_id = $2
                 FOR KEY SHARE OF m
                 ON CONFLICT (server_id, user_id) DO UPDATE SET seq = excluded.seq, at = now()
                     WHERE caught_up_servers.seq < excluded.seq",
            )
            .bind(server_id)
            .bind(caller.user_id)
            .bind(to.seq)
        }
        .execute(&mut *tx)
        .await?;
        changed += done.rows_affected();
    }
    if changed > 0 {
        tell(&mut tx, caller).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

async fn tell(db: &mut PgConnection, caller: Caller) -> Result<()> {
    events::tell_person(db, caller.user_id, Personal::CatchUpChanged).await
}
