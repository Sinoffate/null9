//! Messages that someone keeps to answer later. Nobody else learns of it, also not whoever
//! wrote the message.

use std::collections::{HashMap, HashSet};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result},
    events::{self, Personal},
    extract::{Json, Path, Query},
    messages::{self, Message, page_size},
    shared::not_closed,
    tasks,
};

type State = axum::extract::State<App>;

const MOST: i64 = 200;

#[derive(Serialize)]
pub struct Later {
    /// The last one kept comes first.
    entries: Vec<Entry>,
    has_more: bool,
    /// All of them, also those on other pages, so that an app knows which messages are kept.
    message_ids: Vec<Uuid>,
    /// How many left the list because they were deleted or are out of sight, since the person
    /// was last told. Never which ones.
    gone: i64,
}

#[derive(Serialize)]
pub struct Entry {
    /// Use it to page.
    number: i64,
    server_id: Uuid,
    message: Message,
}

#[derive(Deserialize)]
pub struct Page {
    before: Option<i64>,
    limit: Option<i64>,
}

#[derive(sqlx::FromRow)]
struct Kept {
    message_id: Uuid,
    number: i64,
    server_id: Uuid,
    channel_id: Uuid,
    /// False in a talk of a game club that is closed for the person.
    is_open: bool,
}

pub async fn list(app: State, caller: Caller, Query(page): Query<Page>) -> Result<Json<Later>> {
    let mut db = app.db.acquire().await?;
    let kept = still_visible(&mut db, caller.user_id).await?;
    let gone =
        sqlx::query_scalar("SELECT count(*) FROM later WHERE user_id = $1 AND message_id IS NULL")
            .bind(caller.user_id)
            .fetch_one(&mut *db)
            .await?;
    let message_ids = kept.iter().map(|kept| kept.message_id).collect();
    let limit = page_size(page.limit) as usize;
    let before = page.before.unwrap_or(i64::MAX);
    let mut rest = kept.into_iter().filter(|kept| kept.number < before);
    let shown: Vec<Kept> = rest.by_ref().take(limit).collect();
    let has_more = rest.next().is_some();

    let ids: Vec<Uuid> = shown.iter().map(|kept| kept.message_id).collect();
    let loaded = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    // One may have been deleted between the two queries.
    let mut loaded: HashMap<Uuid, Message> =
        loaded.into_iter().filter(|m| !m.deleted).map(|m| (m.id, m)).collect();
    let entries = shown.into_iter().filter_map(|Kept { message_id, number, server_id, .. }| {
        Some(Entry { number, server_id, message: loaded.remove(&message_id)? })
    });
    Ok(Json(Later { entries: entries.collect(), has_more, message_ids, gone }))
}

/// Keeping a message again changes nothing, also not its place.
pub async fn keep(app: State, caller: Caller, Path(message_id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    // Read now that nothing can change: it may have just been deleted.
    let message = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    if message.deleted {
        return Err(Error::NotFound);
    }
    if message.is_closed() {
        return Err(Error::Conflict("Open this talk first, to keep something from it."));
    }
    // One at a time for each person, or two devices could go past the limit.
    sqlx::query("SELECT FROM users WHERE id = $1 FOR NO KEY UPDATE")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    let is_kept: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM later WHERE user_id = $1 AND message_id = $2)",
    )
    .bind(caller.user_id)
    .bind(message_id)
    .fetch_one(&mut *tx)
    .await?;
    if is_kept {
        return Ok(StatusCode::NO_CONTENT);
    }
    let count: i64 = sqlx::query_scalar("SELECT count(message_id) FROM later WHERE user_id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
    // What they can't see any more must not take up a place.
    if count >= MOST && still_visible(&mut tx, caller.user_id).await?.len() as i64 >= MOST {
        return Err(Error::Conflict(
            "You can keep 200 messages for later. Take one off the list first.",
        ));
    }
    sqlx::query(
        "INSERT INTO later (user_id, message_id, number)
         SELECT $1, $2, coalesce(max(number), 0) + 1 FROM later WHERE user_id = $1",
    )
    .bind(caller.user_id)
    .bind(message_id)
    .execute(&mut *tx)
    .await?;
    events::tell_person(&mut tx, caller.user_id, Personal::LaterChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Needs no look at the message, so the answer says nothing about it.
pub async fn done(app: State, caller: Caller, Path(message_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let gone = sqlx::query("DELETE FROM later WHERE user_id = $1 AND message_id = $2")
        .bind(caller.user_id)
        .bind(message_id)
        .execute(&mut *tx)
        .await?;
    if gone.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::LaterChanged).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// The person was told how many are gone, so this starts at none again.
pub async fn saw_gone(app: State, caller: Caller) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let seen = sqlx::query("DELETE FROM later WHERE user_id = $1 AND message_id IS NULL")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    if seen.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::LaterChanged).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Takes these messages off every list, and returns whose lists they were on. Use it whenever
/// the text of a message is erased.
pub async fn forget_messages(db: &mut PgConnection, message_ids: &[Uuid]) -> Result<HashSet<Uuid>> {
    let people: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE later SET message_id = NULL WHERE message_id = ANY($1) RETURNING user_id",
    )
    .bind(message_ids)
    .fetch_all(db)
    .await?;
    Ok(people.into_iter().collect())
}

/// Takes everything in a server off the list of someone who leaves it.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let gone = sqlx::query(
        "UPDATE later l SET message_id = NULL FROM messages m, channels c
         WHERE l.user_id = $1 AND m.id = l.message_id AND c.id = m.channel_id
             AND c.server_id = $2",
    )
    .bind(user_id)
    .bind(server_id)
    .execute(&mut *db)
    .await?;
    if gone.rows_affected() > 0 {
        events::tell_person(db, user_id, Personal::LaterChanged).await?;
    }
    Ok(())
}

/// Someone's list, the last one kept first. What they can't see any more leaves it for good.
async fn still_visible(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Kept>> {
    let mut kept: Vec<Kept> = sqlx::query_as(concat!(
        "SELECT l.message_id, l.number, c.server_id, m.channel_id, coalesce(",
        not_closed!(1),
        ", false) AS is_open
         FROM later l JOIN messages m ON m.id = l.message_id JOIN channels c ON c.id = m.channel_id
         WHERE l.user_id = $1 ORDER BY l.number DESC",
    ))
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let places: Vec<_> = kept.iter().map(|kept| (kept.server_id, kept.channel_id)).collect();
    let mut visible = tasks::which_visible(&mut *db, user_id, &places).await?.into_iter();
    let hidden: Vec<Uuid> = kept
        .extract_if(.., |kept| visible.next() != Some(true) || !kept.is_open)
        .map(|kept| kept.message_id)
        .collect();
    if !hidden.is_empty() {
        // Whoever holds one of these is taking it off already. Waiting for them could go round
        // in a circle.
        sqlx::query(
            "UPDATE later SET message_id = NULL WHERE ctid = ANY(ARRAY(
                 SELECT ctid FROM later WHERE user_id = $1 AND message_id = ANY($2)
                 FOR UPDATE SKIP LOCKED))",
        )
        .bind(user_id)
        .bind(hidden)
        .execute(db)
        .await?;
    }
    Ok(kept)
}
