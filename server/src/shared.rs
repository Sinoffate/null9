//! Everything that people shared in a channel: its files and its links.
//!
//! Nothing is kept for this. The files are known, and the links stand in the messages. The
//! server never opens one. What exactly counts as a link is up to the app, which has the rules
//! for showing them.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::Result,
    extract::{Json, Path},
    messages::{self, Message},
    text,
};

/// Leaves the message `m` out if it is in a talk of a game club that is closed for the person `$n`.
/// Nobody is kept from their own.
macro_rules! not_closed {
    ($n:literal) => {
        concat!(
            " (m.author_id = $",
            $n,
            " OR NOT EXISTS (SELECT FROM club_parts p
                WHERE p.root_id = coalesce(m.thread_root_id, m.id)
                AND NOT EXISTS (SELECT FROM club_marks c WHERE c.part_id = p.id AND c.user_id = $",
            $n,
            ")
                AND NOT EXISTS (SELECT FROM club_opens c WHERE c.part_id = p.id AND c.user_id = $",
            $n,
            "))) "
        )
    };
}

type State = axum::extract::State<App>;

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Kind {
    Pictures,
    VoiceMessages,
    Links,
    /// All other files.
    Files,
}

impl Kind {
    fn name(self) -> &'static str {
        match self {
            Self::Pictures => "pictures",
            Self::VoiceMessages => "voice_messages",
            Self::Links => "links",
            Self::Files => "files",
        }
    }
}

/// Tells the kind of a file `f` in SQL, by its name. Links are not files.
macro_rules! file_kind {
    () => {
        "CASE WHEN f.name ~* '\\.(jpe?g|png|gif|webp)$' THEN 'pictures'
              WHEN f.name ~ '^voice-message-[0-9]{1,2}m[0-5][0-9]s\\.ogg$' THEN 'voice_messages'
              ELSE 'files' END"
    };
}
pub(crate) use {file_kind, not_closed};

/// Sent as a body, not in the address, so that names stay out of proxy logs.
#[derive(Deserialize)]
pub struct Filter {
    kind: Option<Kind>,
    author_id: Option<Uuid>,
    /// Part of the name of a file, or of the text around a link.
    name: Option<String>,
    /// The `next` of the page before.
    before: Option<Uuid>,
    limit: Option<i64>,
}

#[derive(Serialize)]
pub struct Shared {
    /// The newest first.
    entries: Vec<Entry>,
    /// Ask for the next page with this as `before`. Empty at the end.
    next: Option<Uuid>,
}

/// A message, and what in it passes the filter.
#[derive(Serialize)]
struct Entry {
    message: Message,
    file_ids: Vec<Uuid>,
    links: bool,
}

#[derive(sqlx::FromRow)]
struct Found {
    id: Uuid,
    file_ids: Vec<Uuid>,
    links: bool,
}

/// What was shared in a channel, for everyone who can read it.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(filter): Json<Filter>,
) -> Result<Json<Shared>> {
    let name = filter.name.as_deref().map(str::trim).filter(|name| !name.is_empty());
    let name = name.map(|name| text::name("The name", name, 200)).transpose()?;
    // What fits a filter can be far apart, so this may read the whole channel.
    if filter.kind.is_some() || filter.author_id.is_some() || name.is_some() {
        app.limits.search(caller.user_id)?;
    }
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let limit = messages::page_size(filter.limit);
    // Each half stops by itself after one page. The title of a stream is only text.
    let mut found: Vec<Found> = sqlx::query_as(concat!(
        "WITH shared AS (
             (SELECT f.message_id AS id, array_agg(f.id ORDER BY f.position) AS file_ids,
                  false AS links
              FROM files f JOIN messages m ON m.id = f.message_id
              WHERE f.channel_id = $1 AND f.message_id < $2 AND ",
        not_closed!(7),
        "
                  AND ($3::uuid IS NULL OR f.uploader_id = $3)
                  AND ($4::text IS NULL OR strpos(lower(f.name), lower($4)) > 0)
                  AND f.clearing_id IS NULL AND f.replaced_at IS NULL
                  AND ($5::text IS NULL OR $5 = ",
        file_kind!(),
        ")
              GROUP BY f.message_id ORDER BY f.message_id DESC LIMIT $6)
             UNION ALL
             (SELECT m.id, '{}', true FROM messages m
              WHERE m.channel_id = $1 AND m.id < $2 AND m.body ~* 'https?://' AND ",
        not_closed!(7),
        "
                  AND ($3::uuid IS NULL OR m.author_id = $3)
                  AND ($4::text IS NULL OR strpos(lower(m.body), lower($4)) > 0)
                  AND ($5::text IS NULL OR $5 = 'links')
                  AND NOT EXISTS (SELECT FROM streams s WHERE s.message_id = m.id)
              ORDER BY m.id DESC LIMIT $6))
         SELECT id, coalesce(max(file_ids) FILTER (WHERE NOT links), '{}') AS file_ids,
             bool_or(links) AS links
         FROM shared GROUP BY id ORDER BY id DESC LIMIT $6"
    ))
    .bind(channel_id)
    .bind(filter.before.unwrap_or(Uuid::max()))
    .bind(filter.author_id)
    .bind(name)
    .bind(filter.kind.map(Kind::name))
    .bind(limit + 1)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let has_more = found.len() as i64 > limit;
    found.truncate(limit as usize);
    let next = found.last().filter(|_| has_more).map(|last| last.id);

    let ids: Vec<Uuid> = found.iter().map(|found| found.id).collect();
    let loaded = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    let mut loaded: HashMap<Uuid, Message> = loaded.into_iter().map(|m| (m.id, m)).collect();
    let entries = found
        .into_iter()
        .filter_map(|Found { id, mut file_ids, links }| {
            let message = loaded.remove(&id)?;
            // One that was deleted between the two queries is left out.
            let still: HashSet<Uuid> = message.files.iter().map(|file| file.id).collect();
            file_ids.retain(|id| still.contains(id));
            let links = links && !message.deleted;
            (links || !file_ids.is_empty()).then_some(Entry { message, file_ids, links })
        })
        .collect();
    Ok(Json(Shared { entries, next }))
}

#[derive(Serialize)]
pub struct People {
    /// By name.
    people: Vec<Person>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Person {
    user_id: Uuid,
    username: String,
    name: String,
}

/// Everyone who shared something that is still in the channel, also those who have left.
pub async fn people(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<People>> {
    app.limits.search(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let people = sqlx::query_as(concat!(
        "SELECT u.id AS user_id, u.username, u.display_name AS name FROM users u
         WHERE u.id IN (
             SELECT f.uploader_id FROM files f JOIN messages m ON m.id = f.message_id
             WHERE f.channel_id = $1 AND f.clearing_id IS NULL
                 AND f.replaced_at IS NULL AND ",
        not_closed!(2),
        "
             UNION
             SELECT author_id FROM messages m WHERE m.channel_id = $1 AND m.body ~* 'https?://'
                 AND ",
        not_closed!(2),
        " AND NOT EXISTS (SELECT FROM streams s WHERE s.message_id = m.id))
         ORDER BY lower(u.display_name), u.id"
    ))
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(People { people }))
}
