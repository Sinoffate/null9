//! A server's own emoji, for messages and reactions. In a message they are written `:name:`,
//! and the message says which emoji each name stood for when it was sent. So an app that
//! doesn't know them shows the name, and a new emoji never changes an old message.

use std::collections::BTreeMap;

use axum::{
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event},
    extract::{Json, Path, Upload},
    files,
    log::Entry,
    permissions::Permissions,
    png,
};

type State = axum::extract::State<App>;

/// In bytes. The app makes them smaller than this.
const LARGEST: usize = 500_000;
/// The same as base64, with the name around it.
const LARGEST_BODY: usize = 700_000;
/// Every app in the server loads the whole list.
const PER_SERVER: i64 = 1000;
/// How many different ones a message can have. The rest stay names.
const PER_MESSAGE: usize = 50;
const NAME: std::ops::RangeInclusive<usize> = 2..=32;

const NAME_TAKEN: Error = Error::Conflict("This server already has an emoji with that name.");

/// What the names in a message stand for.
pub type Names = BTreeMap<String, Uuid>;

#[derive(Serialize, sqlx::FromRow)]
pub struct Emoji {
    id: Uuid,
    name: String,
    /// In bytes.
    size: i32,
    added_by: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

#[derive(Serialize)]
pub struct All {
    /// By name.
    emoji: Vec<Emoji>,
    /// How much room they can take together.
    max_bytes: i64,
}

#[derive(Deserialize)]
struct New {
    name: String,
    /// A PNG in base64.
    image: String,
}

#[derive(Deserialize)]
pub struct Rename {
    name: String,
}

pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<All>> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let emoji = sqlx::query_as(
        "SELECT id, name, octet_length(image) AS size, added_by, created_at FROM emoji
         WHERE server_id = $1 AND image IS NOT NULL ORDER BY name",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(All { emoji, max_bytes: app.config.max_emoji_bytes }))
}

pub async fn add(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    request: Request,
) -> Result<(StatusCode, Json<Emoji>)> {
    let upload = Upload::new(request, "emoji", LARGEST_BODY)?;
    app.limits.emoji(caller.user_id)?;
    // Before the picture arrives, and again once nobody can change it.
    let access = Access::load(&mut *app.db.acquire().await?, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let New { name, image } = serde_json::from_slice(&upload.read().await?)
        .map_err(|_| Error::Invalid("That is not an emoji this server accepts.".into()))?;
    let name = checked_name(&name)?;
    let image = BASE64_STANDARD.decode(image).unwrap_or_default();
    if image.len() > LARGEST || !png::is_emoji(&image) {
        return invalid("That is not a picture this server accepts.");
    }

    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let (count, bytes): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(octet_length(image)), 0) FROM emoji
         WHERE server_id = $1 AND image IS NOT NULL",
    )
    .bind(server_id)
    .fetch_one(&mut *tx)
    .await?;
    if count >= PER_SERVER || bytes + image.len() as i64 > app.config.max_emoji_bytes {
        return Err(Error::Conflict("There is no room for more emoji. Remove one first."));
    }
    let added = sqlx::query_as(
        "INSERT INTO emoji (id, server_id, name, added_by, image) VALUES ($1, $2, $3, $4, $5)
         RETURNING id, name, octet_length(image) AS size, added_by, created_at",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(&name)
    .bind(caller.user_id)
    .bind(image)
    .fetch_one(&mut *tx)
    .await;
    let emoji: Emoji = match added {
        Err(e) if is_duplicate(&e) => return Err(NAME_TAKEN),
        other => other?,
    };
    Entry::new("emoji_added").detail("name", name).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::EmojiChanged).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(emoji)))
}

pub async fn rename(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Rename>,
) -> Result<StatusCode> {
    let name = checked_name(&body.name)?;
    let mut tx = app.db.begin().await?;
    let (access, old) = lock(&mut tx, server_id, id, caller).await?;
    if name == old {
        return Ok(StatusCode::NO_CONTENT);
    }
    let renamed = sqlx::query("UPDATE emoji SET name = $2 WHERE id = $1")
        .bind(id)
        .bind(&name)
        .execute(&mut *tx)
        .await;
    match renamed {
        Err(e) if is_duplicate(&e) => return Err(NAME_TAKEN),
        other => other?,
    };
    Entry::new("emoji_renamed").change("name", old, name).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::EmojiChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Erases the picture at once. Messages and reactions keep the name.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, name) = lock(&mut tx, server_id, id, caller).await?;
    sqlx::query("UPDATE emoji SET image = NULL WHERE id = $1").bind(id).execute(&mut *tx).await?;
    Entry::new("emoji_removed").detail("name", name).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::EmojiChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Locks the server for changing one of its emoji, and returns the name that it has now.
async fn lock(
    db: &mut PgConnection,
    server_id: Uuid,
    id: Uuid,
    caller: Caller,
) -> Result<(Access, String)> {
    events::lock_server(db, server_id).await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let name = sqlx::query_scalar(
        "SELECT name FROM emoji WHERE id = $1 AND server_id = $2 AND image IS NOT NULL",
    )
    .bind(id)
    .bind(server_id)
    .fetch_one(db)
    .await?;
    Ok((access, name))
}

/// Only for members of its server.
pub async fn picture(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let image: Vec<u8> = sqlx::query_scalar(
        "SELECT e.image FROM emoji e JOIN members m USING (server_id)
         WHERE e.id = $1 AND m.user_id = $2 AND e.image IS NOT NULL",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    let mut response = image.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

fn checked_name(name: &str) -> Result<String> {
    if !is_name(name) {
        return invalid(
            "The name of an emoji has 2 to 32 characters: letters a to z, digits and \
             underscores, with at least one letter.",
        );
    }
    Ok(name.to_ascii_lowercase())
}

/// Needs a letter, or the time 10:30:15 would hold one.
fn is_name(text: &str) -> bool {
    NAME.contains(&text.len())
        && text.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'_')
        && text.bytes().any(|c| c.is_ascii_alphabetic())
}

/// The name in `:name:`.
pub fn written(text: &str) -> Option<String> {
    let name = text.strip_prefix(':')?.strip_suffix(':')?;
    is_name(name).then(|| name.to_ascii_lowercase())
}

/// The names between colons in a text, each once, in the order they come.
fn names_in(text: &str) -> Vec<String> {
    let mut parts = text.split(':').skip(1).peekable();
    let mut names = Vec::new();
    let mut seen = std::collections::HashSet::new();
    while let Some(part) = parts.next() {
        // Nothing closes the last one.
        if parts.peek().is_some() && is_name(part) {
            let name = part.to_ascii_lowercase();
            if seen.insert(name.clone()) {
                names.push(name);
            }
        }
    }
    names
}

/// What the emoji in a text stand for. A name that stood for one in `before`, the text that
/// this one replaces, still does.
pub async fn in_text(
    db: &mut PgConnection,
    server_id: Uuid,
    text: &str,
    before: &Names,
) -> Result<Option<sqlx::types::Json<Names>>> {
    let names = names_in(text);
    if names.is_empty() {
        return Ok(None);
    }
    let kept: Vec<Uuid> = names.iter().filter_map(|name| before.get(name)).copied().collect();
    let found: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT id, name FROM emoji WHERE server_id = $1 AND image IS NOT NULL
             AND (name = ANY($2) OR id = ANY($3))",
    )
    .bind(server_id)
    .bind(&names)
    .bind(kept)
    .fetch_all(db)
    .await?;
    let meaning = |name: &String| {
        let old = before.get(name).filter(|old| found.iter().any(|(id, _)| id == *old));
        old.or_else(|| found.iter().find(|(_, new)| new == name).map(|(id, _)| id)).copied()
    };
    let known: Names = names
        .iter()
        .filter_map(|name| Some((name.clone(), meaning(name)?)))
        .take(PER_MESSAGE)
        .collect();
    Ok((!known.is_empty()).then_some(sqlx::types::Json(known)))
}

/// The emoji of a server that has this name now.
pub async fn called(db: &mut PgConnection, server_id: Uuid, name: &str) -> Result<Option<Uuid>> {
    let query = "SELECT id FROM emoji WHERE server_id = $1 AND name = $2 AND image IS NOT NULL";
    Ok(sqlx::query_scalar(query).bind(server_id).bind(name).fetch_optional(db).await?)
}

/// Whether people can use this emoji on this server now.
pub async fn is_usable(db: &mut PgConnection, server_id: Uuid, id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (
        SELECT FROM emoji WHERE id = $1 AND server_id = $2 AND image IS NOT NULL)";
    Ok(sqlx::query_scalar(query).bind(id).bind(server_id).fetch_one(db).await?)
}

/// The name of an emoji that people can use on this server now.
pub async fn name_of(db: &mut PgConnection, server_id: Uuid, id: Uuid) -> Result<Option<String>> {
    let query = "SELECT name FROM emoji WHERE id = $1 AND server_id = $2 AND image IS NOT NULL";
    Ok(sqlx::query_scalar(query).bind(id).bind(server_id).fetch_optional(db).await?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_each_name_once() {
        assert_eq!(names_in("hi :party: and:Dance_2::party:"), ["party", "dance_2"]);
        // Which of two that share a colon counts is up to the app.
        assert_eq!(names_in(":one:two:"), ["one", "two"]);
        for none in ["", ":", "::", "party", ":party", "party:", "10:30:15", ": party:", ":a:"] {
            assert!(names_in(none).is_empty(), "{none}");
        }
        assert!(names_in(&format!(":{}:", "x".repeat(33))).is_empty());
    }

    #[test]
    fn reads_one_that_stands_alone() {
        assert_eq!(written(":Party:").as_deref(), Some("party"));
        for none in ["party", ":party", ":", "::", ":party::", ":pärty:", ":12:"] {
            assert_eq!(written(none), None, "{none}");
        }
    }
}
