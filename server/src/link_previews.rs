//! Previews of links in messages. The app of whoever writes a message looks at the page and
//! hands in what it found. This server never opens a link, so nobody can lead it into the
//! network that it stands in, and nobody who reads a message contacts the page.
//! See `docs/decisions/0029-the-senders-app-fetches-link-previews.md`.

use axum::{
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::{Duration, OffsetDateTime};
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Upload},
    files,
    log::Entry,
    messages::{self, Message},
    overrides::Place,
    permissions::Permissions,
    png, text,
};

type State = axum::extract::State<App>;

const PER_MESSAGE: i64 = 3;
/// The app looks once, right after it sent the message. Later, nobody would expect a change
/// that doesn't show as an edit.
const TIME: Duration = Duration::minutes(5);
const LONGEST_URL: usize = 2_000;
const LONGEST_TITLE: usize = 200;
const LONGEST_DESCRIPTION: usize = 300;
/// In bytes. More than a picture of the largest size can need.
const LARGEST_PICTURE: usize = 320_000;
/// The same as base64, with the text around it.
const LARGEST_BODY: usize = 440_000;
/// How many pictures a server keeps, so that they never fill the database: 320 MB at most.
/// Older previews go on without theirs.
const PICTURES_PER_SERVER: i64 = 1_000;
/// So that nobody can push out everyone else's.
const PICTURES_PER_PERSON: i64 = 200;

/// As it is in a message.
#[derive(Clone, Serialize, Deserialize)]
pub struct Preview {
    id: Uuid,
    url: String,
    title: String,
    description: String,
    /// Null without a picture.
    picture: Option<Size>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Size {
    width: i32,
    height: i32,
}

#[derive(Deserialize)]
struct New {
    url: String,
    title: String,
    #[serde(default)]
    description: String,
    /// A PNG in base64.
    picture: Option<String>,
}

/// Adds what the author's app found behind a link in their message.
pub async fn add(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    request: Request,
) -> Result<(StatusCode, Json<Message>)> {
    let upload = Upload::new(request, "preview", LARGEST_BODY)?;
    app.limits.link_preview(caller.user_id)?;
    let new: New = serde_json::from_slice(&upload.read().await?)
        .map_err(|_| Error::Invalid("That is not a preview this server accepts.".into()))?;
    if !is_web_address(&new.url) {
        return invalid("That is not a link this server accepts.");
    }
    let title = text::name("The title", &new.title, LONGEST_TITLE)?;
    let description = text::line("The description", &new.description, LONGEST_DESCRIPTION)?;
    let picture = match new.picture {
        None => None,
        Some(picture) => {
            let picture = BASE64_STANDARD.decode(picture).unwrap_or_default();
            match png::link_preview(&picture) {
                Some(size) if picture.len() <= LARGEST_PICTURE => Some((picture, size)),
                _ => return invalid("That is not a picture this server accepts."),
            }
        }
    };

    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the author can add a preview."));
    }
    access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    // Read now that nothing can change: the message may have just been edited or deleted.
    let body: String =
        sqlx::query_scalar("SELECT body FROM messages WHERE id = $1 AND deleted_at IS NULL")
            .bind(message_id)
            .fetch_one(&mut *tx)
            .await?;
    // Nobody can edit these, so no link of theirs could ever lose its preview.
    let is_fixed = message.has_poll
        || message.has_free_times
        || message.asks_for_players
        || message.has_game_vote
        || message.form.is_some();
    if is_fixed || message.is_stream || !has_link(&body, &new.url) {
        return invalid("That link is not in the message.");
    }
    if OffsetDateTime::now_utc() - message.created_at > TIME {
        return Err(Error::Conflict("It is too late to add a preview to that message."));
    }
    let is_on: bool = sqlx::query_scalar("SELECT link_previews FROM servers WHERE id = $1")
        .bind(access.server_id)
        .fetch_one(&mut *tx)
        .await?;
    if !is_on {
        return Err(Error::Forbidden("Previews of links are turned off here."));
    }
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM link_previews WHERE message_id = $1")
        .bind(message_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= PER_MESSAGE {
        return Err(Error::Conflict("That message has all the previews it can hold."));
    }
    let has_picture = picture.is_some();
    let (picture, size) = picture.unzip();
    let (width, height) = size.unwrap_or((0, 0));
    let added = sqlx::query(
        "INSERT INTO link_previews
             (id, message_id, server_id, url, title, description, picture, width, height)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9) ON CONFLICT DO NOTHING",
    )
    .bind(Uuid::now_v7())
    .bind(message_id)
    .bind(access.server_id)
    .bind(&new.url)
    .bind(title)
    .bind(description)
    .bind(picture)
    .bind(width)
    .bind(height)
    .execute(&mut *tx)
    .await?;
    if added.rows_affected() == 0 {
        return Err(Error::Conflict("That link has a preview already."));
    }
    if has_picture {
        drop_old_pictures(&mut tx, access.server_id, caller.user_id).await?;
    }
    let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
    events::emit(&mut tx, access.server_id, event).await?;
    let message = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(message)))
}

async fn drop_old_pictures(db: &mut PgConnection, server_id: Uuid, author_id: Uuid) -> Result<()> {
    sqlx::query(
        "UPDATE link_previews SET picture = NULL WHERE id IN (
             SELECT p.id FROM link_previews p JOIN messages m ON m.id = p.message_id
             WHERE p.server_id = $1 AND p.picture IS NOT NULL AND m.author_id = $2
             ORDER BY p.id DESC OFFSET $3)",
    )
    .bind(server_id)
    .bind(author_id)
    .bind(PICTURES_PER_PERSON)
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "UPDATE link_previews SET picture = NULL WHERE id IN (
             SELECT id FROM link_previews WHERE server_id = $1 AND picture IS NOT NULL
             ORDER BY id DESC OFFSET $2)",
    )
    .bind(server_id)
    .bind(PICTURES_PER_SERVER)
    .execute(db)
    .await?;
    Ok(())
}

/// Takes one away for everyone. The author can, and whoever may delete the message.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((message_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    let is_author = message.author_id == caller.user_id;
    if !is_author {
        access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    let removed = sqlx::query("DELETE FROM link_previews WHERE id = $1 AND message_id = $2")
        .bind(id)
        .bind(message_id)
        .execute(&mut *tx)
        .await?;
    if removed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
    events::emit(&mut tx, access.server_id, event).await?;
    if !is_author {
        // Never the link, or what the page said.
        Entry::new("link_preview_removed")
            .place(Place::Channel(message.channel_id))
            .person(message.author_id)
            .detail("message_id", message_id)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Only for those who can read the message.
pub async fn picture(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    let (picture, channel_id, message_id): (Vec<u8>, Uuid, Uuid) = sqlx::query_as(
        "SELECT p.picture, m.channel_id, m.id FROM link_previews p
         JOIN messages m ON m.id = p.message_id JOIN servers s ON s.id = p.server_id
         WHERE p.id = $1 AND p.picture IS NOT NULL AND s.link_previews",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if messages::by_id(&mut db, message_id, caller.user_id).await?.is_closed() {
        return Err(Error::NotFound);
    }
    let mut response = picture.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

/// Removes those whose link is not in the text any more. With an empty text, all of them.
pub async fn after_edit(db: &mut PgConnection, message_id: Uuid, body: &str) -> Result<()> {
    let urls: Vec<String> =
        sqlx::query_scalar("SELECT url FROM link_previews WHERE message_id = $1")
            .bind(message_id)
            .fetch_all(&mut *db)
            .await?;
    let gone: Vec<String> = urls.into_iter().filter(|url| !has_link(body, url)).collect();
    if !gone.is_empty() {
        sqlx::query("DELETE FROM link_previews WHERE message_id = $1 AND url = ANY($2)")
            .bind(message_id)
            .bind(gone)
            .execute(db)
            .await?;
    }
    Ok(())
}

/// Whether [url] stands in [body] as a whole link, and not as a part of another one. The app
/// decides what is a link, so this only has to agree about where one starts and ends.
fn has_link(body: &str, url: &str) -> bool {
    let is_outside = |c: char| {
        c.is_whitespace() || "<>[]\"`“”‘’«»、。，！？；：（）「」『』【】《》".contains(c)
    };
    body.match_indices(url).any(|(at, _)| {
        let before = body[..at].rsplit(is_outside).next().unwrap_or_default();
        // What can end a sentence is no part of a link at its end.
        let after = body[at + url.len()..].trim_start_matches(|c| ".,:;!?*_~'".contains(c));
        !before.contains("://") && after.chars().next().is_none_or(|c| c == ')' || is_outside(c))
    })
}

fn is_web_address(url: &str) -> bool {
    let rest = url.strip_prefix("https://").or_else(|| url.strip_prefix("http://"));
    rest.is_some_and(|rest| !rest.is_empty())
        && url.len() <= LONGEST_URL
        && !url.chars().any(|c| c.is_whitespace() || c.is_control())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_link_is_no_part_of_another() {
        let url = "https://a.example/b";
        for body in [
            "https://a.example/b",
            "see (https://a.example/b), or not",
            "**https://a.example/b**!",
            "[b](https://a.example/b)c",
            "<https://a.example/b>",
            "https://a.example/bc https://a.example/b",
            "https://a.example/b。",
        ] {
            assert!(has_link(body, url), "{body}");
        }
        for body in [
            "",
            "https://a.example/bc",
            "https://a.example/b/c",
            "https://a.example/b?c",
            "https://a.example/b.html",
            "https://a.example/b#c",
            "https://c.example/?to=https://a.example/b",
        ] {
            assert!(!has_link(body, url), "{body}");
        }
    }

    #[test]
    fn only_web_addresses_pass() {
        for fine in ["https://a.example", "http://a.example/x?y=1#z", "https://ä.example/"] {
            assert!(is_web_address(fine), "{fine}");
        }
        let long = format!("https://a.example/{}", "x".repeat(LONGEST_URL));
        for bad in ["", "https://", "ftp://a.example", "javascript:x", "https://a b", &long] {
            assert!(!is_web_address(bad), "{bad}");
        }
    }
}
