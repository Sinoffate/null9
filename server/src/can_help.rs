//! What members say they can help with, so that others know whom to ask. Each server has its
//! own list, and only what people wrote themselves is on it.

use std::collections::HashSet;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Query},
    log::Entry,
    overrides,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const PAGE: i64 = 200;
const MOST_TOPICS: usize = 10;
const TOPIC_CHARS: usize = 40;

/// Other words get another id, so nobody takes off something that they did not see.
#[derive(Serialize, Deserialize)]
struct Topic {
    id: Uuid,
    words: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Helper {
    user_id: Uuid,
    /// Only ever true for the person who asks. Others don't find them at all.
    not_now: bool,
    /// In the order in which they were added.
    topics: types::Json<Vec<Topic>>,
    /// What moderators took off. Only for the person, until their app says that they read it.
    taken_off: types::Json<Vec<Topic>>,
}

/// Members as the person `$2` sees them. `live` is whether others may find something, and
/// `either` whether there is anything at all.
macro_rules! helpers {
    () => {
        "SELECT m.user_id, m.no_help_now AS not_now, t.topics, t.taken_off
         FROM members m CROSS JOIN LATERAL (
             SELECT coalesce(json_agg(json_build_object('id', id, 'words', words) ORDER BY id)
                     FILTER (WHERE NOT h.taken_off), '[]') AS topics,
                 coalesce(json_agg(json_build_object('id', id, 'words', words) ORDER BY id)
                     FILTER (WHERE h.taken_off AND m.user_id = $2), '[]') AS taken_off,
                 coalesce(bool_or(NOT h.taken_off), false) AS live, count(*) > 0 AS either
             FROM help_topics h WHERE h.server_id = m.server_id AND h.user_id = m.user_id) t "
    };
}

#[derive(Deserialize)]
pub struct Page {
    after: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct Change {
    topics: Vec<String>,
    not_now: bool,
}

impl Change {
    fn check(&self) -> Result<Vec<String>> {
        if self.topics.len() > MOST_TOPICS {
            return invalid(format!("You can list at most {MOST_TOPICS} things."));
        }
        let names = self.topics.iter().map(|words| text::name("One of them", words, TOPIC_CHARS));
        let topics = names.collect::<Result<Vec<_>>>()?;
        if topics.iter().any(|words| has_link(words)) {
            return invalid("Links are not allowed here.");
        }
        let different: HashSet<String> = topics.iter().map(|words| words.to_lowercase()).collect();
        if different.len() < topics.len() {
            return invalid("One of them is there twice.");
        }
        Ok(topics)
    }
}

/// Finds what looks like a link to most people. Apps show the words as plain text all the same.
fn has_link(words: &str) -> bool {
    let words = words.to_lowercase();
    words.contains("://") || words.contains("www.")
}

/// Up to 200 people, ordered by id. Ask again with `after` for the next ones.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Vec<Helper>>> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let helpers = sqlx::query_as(concat!(
        helpers!(),
        "WHERE m.server_id = $1 AND ($3::uuid IS NULL OR m.user_id > $3)
             AND CASE WHEN m.user_id = $2 THEN m.no_help_now OR t.either
                 ELSE NOT m.no_help_now AND t.live END
         ORDER BY m.user_id LIMIT $4",
    ))
    .bind(server_id)
    .bind(caller.user_id)
    .bind(page.after)
    .bind(PAGE)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(helpers))
}

/// Replaces what the caller can help with on this server.
pub async fn set(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(change): Json<Change>,
) -> Result<Json<Helper>> {
    let topics = change.check()?;
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let old = of(&mut tx, server_id, caller.user_id).await?;
    let new: Vec<&String> =
        topics.iter().filter(|words| !old.topics.iter().any(|t| t.words == **words)).collect();
    // Taking away always works, and so does staying off the list.
    if !new.is_empty() || old.not_now && !change.not_now {
        if access.timed_out_until.is_some() {
            return Err(Error::Forbidden("You can't add anything during a timeout."));
        }
        access.require_not_read_only_anywhere()?;
        app.limits.profile_change(caller.user_id)?;
    }
    let removed = sqlx::query(
        "DELETE FROM help_topics
         WHERE server_id = $1 AND user_id = $2 AND NOT taken_off AND words <> ALL($3)",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .bind(&topics)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO help_topics (id, server_id, user_id, words)
         SELECT id, $1, $2, words FROM unnest($3::uuid[], $4::text[]) AS n (id, words)",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .bind(new.iter().map(|_| Uuid::now_v7()).collect::<Vec<_>>())
    .bind(&new)
    .execute(&mut *tx)
    .await?;
    sqlx::query("UPDATE members SET no_help_now = $3 WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(caller.user_id)
        .bind(change.not_now)
        .execute(&mut *tx)
        .await?;
    if removed.rows_affected() > 0 || !new.is_empty() || old.not_now != change.not_now {
        events::emit(&mut tx, server_id, Event::MemberUpdated(caller.user_id)).await?;
    }
    let now = of(&mut tx, server_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(now))
}

/// Takes one off. What someone else wrote stays for that person to read once. The person takes
/// their own away for good, also one that a moderator took off.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, user_id, topic_id)): Path<(Uuid, Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let is_own = user_id == caller.user_id;
    let change = if is_own {
        "DELETE FROM help_topics WHERE id = $1 AND server_id = $2 AND user_id = $3"
    } else {
        access.require(Permissions::MANAGE_MESSAGES)?;
        "UPDATE help_topics SET taken_off = true
         WHERE id = $1 AND server_id = $2 AND user_id = $3 AND NOT taken_off"
    };
    let changed =
        sqlx::query(change).bind(topic_id).bind(server_id).bind(user_id).execute(&mut *tx).await?;
    if changed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    if !is_own {
        // Someone who never looks must not collect them for ever.
        sqlx::query(
            "DELETE FROM help_topics WHERE id IN (
                 SELECT id FROM help_topics WHERE server_id = $1 AND user_id = $2 AND taken_off
                 ORDER BY id DESC OFFSET $3)",
        )
        .bind(server_id)
        .bind(user_id)
        .bind(MOST_TOPICS as i64)
        .execute(&mut *tx)
        .await?;
        // Never says what it was.
        Entry::new("can_help_removed").person(user_id).add(&mut tx, &access).await?;
    }
    events::emit(&mut tx, server_id, Event::MemberUpdated(user_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// As the person sees it. Fails with `NotFound` for someone who is not a member.
async fn of(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<Helper> {
    let helper = sqlx::query_as(concat!(helpers!(), "WHERE m.server_id = $1 AND m.user_id = $2"))
        .bind(server_id)
        .bind(user_id)
        .fetch_one(db)
        .await?;
    Ok(helper)
}
