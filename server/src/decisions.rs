//! Messages that say what the people in a channel decided.

use std::collections::HashMap;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path, Query},
    log::Entry,
    messages::{self, Message, page_size},
    overrides::Place,
    permissions::Permissions,
    tasks, text,
};

type State = axum::extract::State<App>;

const LINE_CHARS: usize = 200;

/// What a message says about the decision that it is.
#[derive(Clone, Serialize, Deserialize)]
pub struct Mark {
    id: Uuid,
    line: String,
    marked_by: Uuid,
    marked_by_name: String,
    replaced_by: Option<Uuid>,
}

#[derive(Serialize)]
pub struct Decisions {
    /// The newest first.
    decisions: Vec<Decision>,
    has_more: bool,
}

#[derive(Serialize)]
pub struct Decision {
    #[serde(flatten)]
    about: About,
    /// Null once it is deleted.
    message: Option<Message>,
}

#[derive(Serialize, sqlx::FromRow)]
struct About {
    id: Uuid,
    #[serde(skip)]
    message_id: Option<Uuid>,
    /// Use it to page.
    seq: i64,
    /// Empty if there was none, or if it was erased with the message or account that it came
    /// from.
    line: String,
    /// The nil id if they deleted their account.
    marked_by: Uuid,
    marked_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    marked_at: OffsetDateTime,
    replaces: Option<Uuid>,
    replaced_by: Option<Uuid>,
}

/// Selects `About`. The argument completes the query.
macro_rules! select_decisions {
    ($rest:literal) => {
        concat!(
            "SELECT d.id, d.message_id, d.seq, d.line, d.marked_at, d.replaced_by,
                 coalesce(d.marked_by, '00000000-0000-0000-0000-000000000000') AS marked_by,
                 coalesce(u.display_name, 'Deleted account') AS marked_by_name,
                 old.id AS replaces
             FROM decisions d LEFT JOIN users u ON u.id = d.marked_by
             LEFT JOIN decisions old ON old.replaced_by = d.id ",
            $rest
        )
    };
}

#[derive(Deserialize)]
pub struct Page {
    before: Option<i64>,
    limit: Option<i64>,
}

#[derive(Deserialize)]
pub struct Set {
    #[serde(default)]
    line: String,
    /// An older decision that does not hold any more.
    replaces: Option<Uuid>,
}

/// What a change has to know about a decision.
#[derive(sqlx::FromRow)]
struct Stored {
    id: Uuid,
    seq: i64,
    line: String,
    is_copied: bool,
    marked_by: Option<Uuid>,
    replaces: Option<Uuid>,
}

/// What was decided in a channel.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Decisions>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let limit = page_size(page.limit);
    let mut found: Vec<About> = sqlx::query_as(select_decisions!(
        "WHERE d.channel_id = $1 AND d.seq < $2 ORDER BY d.seq DESC LIMIT $3"
    ))
    .bind(channel_id)
    .bind(page.before.unwrap_or(i64::MAX))
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = found.len() as i64 > limit;
    found.truncate(limit as usize);
    let decisions = with_messages(&mut db, found, caller.user_id).await?;
    Ok(Json(Decisions { decisions, has_more }))
}

/// Marks a message as a decision. Whoever marked it can send this again to change what they
/// said about it.
pub async fn set(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Set>,
) -> Result<Json<Decision>> {
    app.limits.reaction(caller.user_id)?;
    let line = text::line("The line", &body.line, LINE_CHARS)?;
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    let channel_id = message.channel_id;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only messages in text channels can be decisions."));
    }
    // Everyone sees a decision, and the talk is closed for some of them.
    if message.talk.is_some() {
        return Err(Error::Conflict("Messages in the talks of a game club can't be decisions."));
    }
    if message.kind.is_some() {
        return Err(Error::Conflict("Only messages that a person wrote can be decisions."));
    }
    // Read now that nothing can change: the message may have just been deleted.
    let words = tasks::words_of(&mut tx, message_id, channel_id).await?.ok_or(Error::NotFound)?;
    let old: Option<Stored> = sqlx::query_as(
        "SELECT d.id, d.seq, d.line, d.is_copied, d.marked_by, o.id AS replaces
         FROM decisions d LEFT JOIN decisions o ON o.replaced_by = d.id WHERE d.message_id = $1",
    )
    .bind(message_id)
    .fetch_optional(&mut *tx)
    .await?;
    if old.as_ref().is_some_and(|old| old.marked_by != Some(caller.user_id)) {
        return Err(Error::Conflict("Someone else already marked this as decided."));
    }
    if let Some(old) = &old
        && old.line == line
        && old.replaces == body.replaces
    {
        return Ok(Json(by_id(&mut tx, old.id, caller.user_id).await?));
    }

    let event = Event::MessageUpdated { channel: channel_id, message: message_id };
    let now = events::emit(&mut tx, access.server_id, event).await?;
    // The message may have been edited, so words can also come from it by way of the old line.
    let is_copied = words.iter().any(|words| tasks::shares_text(&line, words))
        || old.as_ref().is_some_and(|old| old.is_copied && tasks::shares_text(&line, &old.line));
    let id = old.as_ref().map_or_else(Uuid::now_v7, |old| old.id);
    let seq = old.as_ref().map_or(now, |old| old.seq);
    sqlx::query(
        "INSERT INTO decisions (id, channel_id, seq, message_id, line, is_copied, marked_by)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         ON CONFLICT (id) DO UPDATE SET line = excluded.line, is_copied = excluded.is_copied",
    )
    .bind(id)
    .bind(channel_id)
    .bind(seq)
    .bind(message_id)
    .bind(line)
    .bind(is_copied)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;

    let replaced = old.and_then(|old| old.replaces);
    if replaced != body.replaces {
        let mut changed = Vec::new();
        if let Some(replaced) = replaced {
            changed.push(set_replaced_by(&mut tx, replaced, None).await?);
        }
        if let Some(older) = body.replaces {
            // Only an older one, so that they can never replace each other in a circle.
            let fits: Option<bool> = sqlx::query_scalar(
                "SELECT replaced_by IS NULL AND seq < $3 FROM decisions
                 WHERE id = $1 AND channel_id = $2",
            )
            .bind(older)
            .bind(channel_id)
            .bind(seq)
            .fetch_optional(&mut *tx)
            .await?;
            match fits {
                Some(true) => {}
                Some(false) => {
                    return Err(Error::Conflict(
                        "That decision is newer, or another one already replaced it.",
                    ));
                }
                None => {
                    return Err(Error::Conflict("That decision is not in this channel any more."));
                }
            }
            changed.push(set_replaced_by(&mut tx, older, Some(id)).await?);
        }
        for message in changed.into_iter().flatten() {
            let event = Event::MessageUpdated { channel: channel_id, message };
            events::emit(&mut tx, access.server_id, event).await?;
        }
    }
    let event = Event::DecisionsChanged { channel: channel_id };
    events::emit(&mut tx, access.server_id, event).await?;
    let decision = by_id(&mut tx, id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(decision))
}

/// Takes a decision off the list. If it replaced one, that holds again, or is replaced by
/// whatever replaced this one.
pub async fn remove(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let channel_id: Uuid = sqlx::query_scalar("SELECT channel_id FROM decisions WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let marked_by: Option<Uuid> =
        sqlx::query_scalar("SELECT marked_by FROM decisions WHERE id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    let is_own = marked_by == Some(caller.user_id);
    if !is_own {
        access.require_in(channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    let older: Option<Uuid> = sqlx::query_scalar("SELECT id FROM decisions WHERE replaced_by = $1")
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?;
    // The one that this replaced forgets it by itself.
    let (message_id, newer): (Option<Uuid>, Option<Uuid>) =
        sqlx::query_as("DELETE FROM decisions WHERE id = $1 RETURNING message_id, replaced_by")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    let older_message = match older {
        Some(older) => set_replaced_by(&mut tx, older, newer).await?,
        None => None,
    };
    for message in message_id.into_iter().chain(older_message) {
        let event = Event::MessageUpdated { channel: channel_id, message };
        events::emit(&mut tx, access.server_id, event).await?;
    }
    let event = Event::DecisionsChanged { channel: channel_id };
    events::emit(&mut tx, access.server_id, event).await?;
    if !is_own {
        Entry::new("decision_removed")
            .place(Place::Channel(channel_id))
            .person(marked_by)
            .detail_if("message_id", message_id)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes the link to these messages, and whatever was copied from them, out of all decisions.
/// Says whether there were any. Use it whenever the text of a message is erased.
pub async fn forget_messages(db: &mut PgConnection, message_ids: &[Uuid]) -> Result<bool> {
    let changed = sqlx::query(
        "UPDATE decisions SET message_id = NULL, is_copied = false,
             line = CASE WHEN is_copied THEN '' ELSE line END
         WHERE message_id = ANY($1)",
    )
    .bind(message_ids)
    .execute(db)
    .await?;
    Ok(changed.rows_affected() > 0)
}

/// Returns the message of the decision that this is about, unless it is deleted.
async fn set_replaced_by(
    db: &mut PgConnection,
    id: Uuid,
    newer: Option<Uuid>,
) -> Result<Option<Uuid>> {
    Ok(sqlx::query_scalar(
        "UPDATE decisions SET replaced_by = $2 WHERE id = $1 RETURNING message_id",
    )
    .bind(id)
    .bind(newer)
    .fetch_one(db)
    .await?)
}

async fn by_id(db: &mut PgConnection, id: Uuid, viewer: Uuid) -> Result<Decision> {
    let about =
        sqlx::query_as(select_decisions!("WHERE d.id = $1")).bind(id).fetch_one(&mut *db).await?;
    with_messages(db, vec![about], viewer).await?.pop().ok_or(Error::NotFound)
}

async fn with_messages(
    db: &mut PgConnection,
    found: Vec<About>,
    viewer: Uuid,
) -> Result<Vec<Decision>> {
    let ids: Vec<Uuid> = found.iter().filter_map(|about| about.message_id).collect();
    let loaded = messages::by_ids(db, &ids, Some(viewer)).await?;
    // One may have been deleted between the two queries.
    let mut loaded: HashMap<Uuid, Message> =
        loaded.into_iter().filter(|m| !m.deleted).map(|m| (m.id, m)).collect();
    let decisions = found.into_iter().map(|about| {
        let message = about.message_id.and_then(|id| loaded.remove(&id));
        Decision { about, message }
    });
    Ok(decisions.collect())
}
