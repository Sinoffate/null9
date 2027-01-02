//! Threads that people follow. Someone follows a thread once they start it, reply in
//! it or are mentioned in it, until they choose not to.

use std::collections::HashMap;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::{Json, Path, Query},
    messages::{self, Message},
};

type State = axum::extract::State<App>;

/// Followed threads with something new, for the badge on the list of threads.
#[derive(Default, Serialize, sqlx::FromRow)]
pub struct Summary {
    /// Threads with unread replies.
    unread: i64,
    /// Threads with an unread mention.
    mentioned: i64,
}

#[derive(Serialize)]
pub struct Thread {
    root: Message,
    /// The newest reply. Page with it.
    last_seq: i64,
    read_seq: i64,
    unread: i64,
    mentions: i64,
}

#[derive(Serialize)]
pub struct Threads {
    /// The one with the newest reply first.
    threads: Vec<Thread>,
    has_more: bool,
}

#[derive(Deserialize)]
pub struct Page {
    /// Threads whose newest reply is older than this `seq`.
    before: Option<i64>,
    limit: Option<i64>,
}

#[derive(Deserialize)]
pub struct Follow {
    following: bool,
}

#[derive(Deserialize)]
pub struct Read {
    seq: i64,
}

#[derive(sqlx::FromRow)]
struct Row {
    root_id: Uuid,
    last_seq: i64,
    read_seq: i64,
    unread: i64,
    mentions: i64,
}

/// Followed threads in the channels `$2`, for person `$1`.
macro_rules! followed {
    ($select:literal, $rest:literal) => {
        concat!(
            $select,
            " FROM thread_follows f
             JOIN messages root ON root.id = f.root_id
             CROSS JOIN LATERAL (
                 SELECT max(r.seq) AS seq FROM messages r
                 WHERE r.thread_root_id = root.id AND r.deleted_at IS NULL) last
             CROSS JOIN LATERAL (
                 SELECT count(*) AS count FROM (
                     SELECT FROM messages r
                     WHERE r.thread_root_id = root.id AND r.seq > f.seq
                         AND r.deleted_at IS NULL
                         AND (r.author_id <> f.user_id
                             -- An answer of the AI is only for whoever asked.
                             OR r.kind = 'ai_answer' AND r.by_id = f.user_id)
                     LIMIT 100) few) unread
             CROSS JOIN LATERAL (
                 SELECT count(*) AS count FROM mentions x
                 JOIN messages r ON r.id = x.message_id
                 WHERE r.thread_root_id = root.id AND r.seq > f.seq
                     AND x.user_id = f.user_id) mentioned
             WHERE f.user_id = $1 AND root.channel_id = ANY($2) AND last.seq IS NOT NULL ",
            $rest
        )
    };
}

pub async fn summary(db: &mut PgConnection, user_id: Uuid, channels: &[Uuid]) -> Result<Summary> {
    let summary = sqlx::query_as(followed!(
        "SELECT count(*) FILTER (WHERE unread.count > 0) AS unread,
             count(*) FILTER (WHERE mentioned.count > 0) AS mentioned",
        ""
    ))
    .bind(user_id)
    .bind(channels)
    .fetch_one(db)
    .await?;
    Ok(summary)
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Threads>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let limit = messages::page_size(page.limit);
    let mut rows: Vec<Row> = sqlx::query_as(followed!(
        "SELECT f.root_id, last.seq AS last_seq, f.seq AS read_seq, unread.count AS unread,
             mentioned.count AS mentions",
        "AND last.seq < $3 ORDER BY last.seq DESC LIMIT $4"
    ))
    .bind(caller.user_id)
    .bind(&channels)
    .bind(page.before.unwrap_or(i64::MAX))
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = rows.len() as i64 > limit;
    rows.truncate(limit as usize);
    let ids: Vec<Uuid> = rows.iter().map(|row| row.root_id).collect();
    let mut roots: HashMap<Uuid, Message> = messages::by_ids(&mut db, &ids, Some(caller.user_id))
        .await?
        .into_iter()
        .map(|m| (m.id, m))
        .collect();
    let threads = rows
        .into_iter()
        .filter_map(|row| {
            Some(Thread {
                root: roots.remove(&row.root_id)?,
                last_seq: row.last_seq,
                read_seq: row.read_seq,
                unread: row.unread,
                mentions: row.mentions,
            })
        })
        .collect();
    Ok(Json(Threads { threads, has_more }))
}

pub async fn set_following(
    app: State,
    caller: Caller,
    Path(root_id): Path<Uuid>,
    Json(body): Json<Follow>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = find_root(&mut tx, root_id, caller.user_id).await?;
    if body.following {
        // Everything already there counts as read.
        sqlx::query(
            "INSERT INTO thread_follows (user_id, root_id, seq)
             SELECT $1, $2, last_event FROM servers WHERE id = $3 ON CONFLICT DO NOTHING",
        )
        .bind(caller.user_id)
        .bind(root_id)
        .bind(access.server_id)
        .execute(&mut *tx)
        .await?;
    } else {
        sqlx::query("DELETE FROM thread_follows WHERE user_id = $1 AND root_id = $2")
            .bind(caller.user_id)
            .bind(root_id)
            .execute(&mut *tx)
            .await?;
    }
    let change = Personal::ThreadFollowed { root_id, following: body.following };
    events::tell_person(&mut tx, caller.user_id, change).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Like reading a channel: never moves backwards. Does nothing in a thread that the
/// person does not follow.
pub async fn mark_read(
    app: State,
    caller: Caller,
    Path(root_id): Path<Uuid>,
    Json(body): Json<Read>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = find_root(&mut tx, root_id, caller.user_id).await?;
    let read: Option<i64> = sqlx::query_scalar(
        "UPDATE thread_follows SET seq = least($3, s.last_event) FROM servers s
         WHERE user_id = $1 AND root_id = $2 AND s.id = $4
             AND thread_follows.seq < least($3, s.last_event)
         RETURNING thread_follows.seq",
    )
    .bind(caller.user_id)
    .bind(root_id)
    .bind(body.seq)
    .bind(access.server_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(seq) = read {
        let change = Personal::ThreadRead { root_id, seq };
        events::tell_person(&mut tx, caller.user_id, change).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Sets how far someone has read a thread back to `before`. Makes them follow it, because
/// nothing is ever unread in other threads.
pub async fn mark_unread(
    db: &mut PgConnection,
    access: &Access,
    root_id: Uuid,
    before: i64,
) -> Result<()> {
    let followed = sqlx::query(
        "INSERT INTO thread_follows (user_id, root_id, seq, seen_seq)
         SELECT $1, $2, $3, last_event FROM servers WHERE id = $4 ON CONFLICT DO NOTHING",
    )
    .bind(access.user_id)
    .bind(root_id)
    .bind(before)
    .bind(access.server_id)
    .execute(&mut *db)
    .await?;
    let change = if followed.rows_affected() > 0 {
        Personal::ThreadFollowed { root_id, following: true }
    } else {
        let moved = sqlx::query(
            "UPDATE thread_follows SET seq = $3, seen_seq = greatest(seq, seen_seq)
             WHERE user_id = $1 AND root_id = $2 AND seq > $3",
        )
        .bind(access.user_id)
        .bind(root_id)
        .bind(before)
        .execute(&mut *db)
        .await?;
        if moved.rows_affected() == 0 {
            return Ok(());
        }
        Personal::ThreadRead { root_id, seq: before }
    };
    events::tell_person(db, access.user_id, change).await
}

#[derive(Clone, Copy)]
pub struct Reply {
    pub root_id: Uuid,
    pub channel_id: Uuid,
    pub seq: i64,
}

/// Makes everyone involved in a new reply follow its thread.
pub async fn follow_after_reply(
    db: &mut PgConnection,
    reply: Reply,
    author: &Access,
    mentioned: Vec<Uuid>,
) -> Result<()> {
    // The person who started the thread, on its first reply only: after that they may
    // have stopped following it. Nobody did if the server wrote its first message, or for the
    // talk of a game club.
    let starter: Option<Uuid> = sqlx::query_scalar(
        "SELECT root.author_id FROM messages root
         WHERE root.id = $1 AND root.author_id IS NOT NULL AND NOT EXISTS (
             SELECT FROM messages r WHERE r.thread_root_id = $1 AND r.seq < $2)",
    )
    .bind(reply.root_id)
    .bind(reply.seq)
    .fetch_optional(&mut *db)
    .await?;
    let people = [author.user_id].into_iter().chain(starter).chain(mentioned).collect();
    follow(db, reply, author, people).await
}

/// Makes whoever asked the AI follow the thread that its answer started. They followed any other
/// when they asked in it, and may have stopped since.
pub async fn follow_after_answer(db: &mut PgConnection, answer: Reply, asker: Uuid) -> Result<()> {
    let is_first: bool = sqlx::query_scalar(
        "SELECT NOT EXISTS (SELECT FROM messages r WHERE r.thread_root_id = $1 AND r.seq < $2)",
    )
    .bind(answer.root_id)
    .bind(answer.seq)
    .fetch_one(&mut *db)
    .await?;
    if is_first { start(db, asker, answer.root_id, answer.seq - 1).await } else { Ok(()) }
}

/// Makes people follow a thread because of a reply. What came before the reply counts
/// as read for those who are new to it, and the reply itself for whoever wrote it.
/// Leaves out anyone who cannot see the channel, so that they hear nothing about it.
pub async fn follow(
    db: &mut PgConnection,
    reply: Reply,
    author: &Access,
    people: Vec<Uuid>,
) -> Result<()> {
    let new: Vec<Uuid> = sqlx::query_scalar(
        "SELECT DISTINCT id FROM unnest($1) AS people (id) WHERE NOT EXISTS (
             SELECT FROM thread_follows f WHERE f.user_id = id AND f.root_id = $2)",
    )
    .bind(people)
    .bind(reply.root_id)
    .fetch_all(&mut *db)
    .await?;
    for user_id in new {
        let is_author = user_id == author.user_id;
        if !is_author {
            let access = Access::find(db, author.server_id, user_id).await?;
            if !access.is_some_and(|access| access.can_view(reply.channel_id)) {
                continue;
            }
        }
        let read = if is_author { reply.seq } else { reply.seq - 1 };
        start(db, user_id, reply.root_id, read).await?;
    }
    Ok(())
}

/// `read` is the last reply that counts as read.
async fn start(db: &mut PgConnection, user_id: Uuid, root_id: Uuid, read: i64) -> Result<()> {
    sqlx::query(
        "INSERT INTO thread_follows (user_id, root_id, seq) VALUES ($1, $2, $3)
         ON CONFLICT DO NOTHING",
    )
    .bind(user_id)
    .bind(root_id)
    .bind(read)
    .execute(&mut *db)
    .await?;
    events::tell_person(db, user_id, Personal::ThreadFollowed { root_id, following: true }).await
}

pub async fn find_root(db: &mut PgConnection, root_id: Uuid, user_id: Uuid) -> Result<Access> {
    let (message, access) = messages::find_visible(db, root_id, user_id).await?;
    if message.thread_root_id.is_some() {
        return invalid("Use the message that started the thread.");
    }
    if message.deleted && message.reply_count == 0 {
        return Err(Error::NotFound);
    }
    Ok(access)
}
