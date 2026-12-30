//! The photo wall of a server: pictures from its channels that people put up. Everyone sees
//! only those from channels that they can see. The person who posted a picture is told, and has
//! the last word.

use std::time::Duration;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path, Query},
    files::File,
    log::Entry,
    messages::{self, Message},
    overrides::Place,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// The server never looks into files, so it goes by their names. The first are the pictures
/// that apps show, and the others are video clips.
const ENDINGS: [&str; 11] =
    ["png", "jpg", "jpeg", "gif", "webp", "mp4", "m4v", "webm", "mov", "mkv", "avi"];

/// Whoever puts up a picture can undo it for this long before its poster is told.
const UNDO: Duration = Duration::from_secs(10);

/// What a message says about one of its files, if there is something to say.
#[derive(Clone, Serialize, Deserialize)]
pub struct Picture {
    file_id: Uuid,
    /// If true, it is not on the wall, and only the person who posted it can put it there.
    stays_off: bool,
    /// The nil id if they deleted their account. This and the rest are empty if it is not up.
    put_by: Option<Uuid>,
    put_by_name: Option<String>,
    #[serde(with = "time::serde::rfc3339::option")]
    put_at: Option<OffsetDateTime>,
}

#[derive(Deserialize)]
pub struct Set {
    up: bool,
    /// All pictures of the message if left out.
    file_ids: Option<Vec<Uuid>>,
    /// Someone who is in the picture takes it off, and need not say who they are.
    #[serde(default)]
    shows_me: bool,
}

#[derive(Deserialize)]
pub struct Page {
    before: Option<i64>,
    limit: Option<i64>,
}

#[derive(Serialize)]
pub struct Wall {
    /// Those with a picture on the wall, the newest first.
    messages: Vec<Message>,
    has_more: bool,
}

#[derive(Deserialize)]
pub struct Span {
    #[serde(with = "time::serde::rfc3339")]
    from: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    until: OffsetDateTime,
}

#[derive(Serialize)]
pub struct First {
    message: Option<Message>,
}

#[derive(Serialize)]
pub struct News {
    pictures: Vec<PutUp>,
}

/// Something that the person posted and someone else put on the wall.
#[derive(Serialize, sqlx::FromRow)]
struct PutUp {
    server_id: Uuid,
    channel_id: Uuid,
    message_id: Uuid,
    #[sqlx(json)]
    file: File,
    put_by: Uuid,
    put_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    put_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Seen {
    file_ids: Vec<Uuid>,
}

#[derive(sqlx::FromRow)]
struct Candidate {
    id: Uuid,
    name: String,
    is_up: bool,
    put_by: Option<Uuid>,
    stays_off: bool,
}

fn is_picture(name: &str) -> bool {
    name.rsplit_once('.')
        .is_some_and(|(_, end)| ENDINGS.iter().any(|e| end.eq_ignore_ascii_case(e)))
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Wall>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let limit = messages::page_size(page.limit);
    let mut ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.id FROM messages m
         WHERE m.id IN (SELECT f.message_id FROM wall w JOIN files f ON f.id = w.file_id
                 WHERE w.put_at IS NOT NULL)
             AND m.channel_id = ANY($1) AND m.seq < $2
         ORDER BY m.seq DESC LIMIT $3",
    )
    .bind(channels)
    .bind(page.before.unwrap_or(i64::MAX))
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = ids.len() as i64 > limit;
    ids.truncate(limit as usize);
    let mut messages = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    messages.sort_by_key(|m| std::cmp::Reverse(m.seq));
    Ok(Json(Wall { messages, has_more }))
}

/// The first message of some time with a picture on the wall. Apps ask for this day a year ago,
/// which begins at another moment in each time zone.
pub async fn first(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(span): Query<Span>,
) -> Result<Json<First>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let id: Option<Uuid> = sqlx::query_scalar(
        "SELECT m.id FROM messages m
         WHERE m.id IN (SELECT f.message_id FROM wall w JOIN files f ON f.id = w.file_id
                 WHERE w.put_at IS NOT NULL)
             AND m.channel_id = ANY($1) AND m.created_at >= $2 AND m.created_at < $3
         ORDER BY m.seq LIMIT 1",
    )
    .bind(channels)
    .bind(span.from)
    .bind(span.until)
    .fetch_optional(&mut *db)
    .await?;
    let ids: Vec<Uuid> = id.into_iter().collect();
    let message = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?.pop();
    Ok(Json(First { message }))
}

/// Puts pictures of a message on the wall, or takes them off. Doing it twice is the same as
/// doing it once.
pub async fn set(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Set>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    if body.up && body.shows_me {
        return invalid("Only for taking a picture off the wall.");
    }
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    let pictures = candidates(&mut tx, message_id, body.file_ids.as_deref()).await?;
    let is_poster = message.author_id == caller.user_id;
    let changed = if body.up {
        access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
        put_up(&mut tx, &pictures, caller.user_id, is_poster).await?
    } else {
        let up: Vec<&Candidate> = pictures.iter().filter(|p| p.is_up).collect();
        let has_last_word = is_poster || body.shows_me;
        if !has_last_word && up.iter().any(|p| p.put_by != Some(caller.user_id)) {
            access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
            Entry::new("picture_taken_off")
                .place(Place::Channel(message.channel_id))
                .person(message.author_id)
                .detail("message_id", message_id)
                .detail("pictures", up.len())
                .add(&mut tx, &access)
                .await?;
        }
        let ids: Vec<Uuid> = up.iter().map(|p| p.id).collect();
        take_off(&mut tx, &ids, has_last_word).await?;
        !ids.is_empty()
    };
    if changed {
        let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
        events::emit(&mut tx, access.server_id, event).await?;
    }
    let after = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    if changed && body.up && !is_poster {
        tell_later(app.0, message.author_id);
    }
    Ok(Json(after))
}

/// The pictures that a request is about: those it names, or all of the message.
async fn candidates(
    db: &mut PgConnection,
    message_id: Uuid,
    chosen: Option<&[Uuid]>,
) -> Result<Vec<Candidate>> {
    let mut pictures: Vec<Candidate> = sqlx::query_as(
        "SELECT f.id, f.name, w.put_at IS NOT NULL AS is_up, w.put_by,
             coalesce(w.stays_off, false) AS stays_off
         FROM files f LEFT JOIN wall w ON w.file_id = f.id WHERE f.message_id = $1",
    )
    .bind(message_id)
    .fetch_all(db)
    .await?;
    pictures.retain(|p| is_picture(&p.name));
    if let Some(chosen) = chosen {
        if chosen.iter().any(|id| pictures.iter().all(|p| p.id != *id)) {
            return invalid("One of the files is not a picture of that message.");
        }
        pictures.retain(|p| chosen.contains(&p.id));
    }
    if pictures.is_empty() {
        return invalid("That message has no picture.");
    }
    Ok(pictures)
}

/// Returns whether anything changed.
async fn put_up(
    db: &mut PgConnection,
    pictures: &[Candidate],
    user_id: Uuid,
    is_poster: bool,
) -> Result<bool> {
    let allowed: Vec<&Candidate> = pictures.iter().filter(|p| is_poster || !p.stays_off).collect();
    if allowed.is_empty() {
        return Err(Error::Conflict("Only the person who posted it can put it back on the wall."));
    }
    let new: Vec<Uuid> = allowed.iter().filter(|p| !p.is_up).map(|p| p.id).collect();
    sqlx::query(
        "INSERT INTO wall (file_id, put_at, put_by) SELECT id, now(), $2 FROM unnest($1) AS id
         ON CONFLICT (file_id) DO UPDATE
             SET put_at = excluded.put_at, put_by = excluded.put_by, stays_off = false",
    )
    .bind(&new)
    .bind(user_id)
    .execute(db)
    .await?;
    Ok(!new.is_empty())
}

async fn take_off(db: &mut PgConnection, ids: &[Uuid], stay_off: bool) -> Result<()> {
    sqlx::query(
        "UPDATE wall SET put_at = NULL, put_by = NULL, stays_off = $2 WHERE file_id = ANY($1)",
    )
    .bind(ids)
    .bind(stay_off)
    .execute(&mut *db)
    .await?;
    // Nothing left to remember about these.
    sqlx::query("DELETE FROM wall WHERE file_id = ANY($1) AND NOT stays_off AND NOT seen")
        .bind(ids)
        .execute(db)
        .await?;
    Ok(())
}

/// Tells the devices of the person who posted a picture, unless it was undone. If the server
/// stops before that, their apps find out by asking for `news` when they connect again.
fn tell_later(app: App, user_id: Uuid) {
    tokio::spawn(async move {
        tokio::time::sleep(UNDO).await;
        let told = async {
            let mut db = app.db.acquire().await?;
            if !waiting(&mut db, user_id).await?.is_empty() {
                events::tell_person(&mut db, user_id, Personal::WallNews).await?;
            }
            Ok::<_, Error>(())
        };
        if let Err(error) = told.await {
            tracing::warn!(?error, "could not tell someone about their picture on the wall");
        }
    });
}

/// The caller's own pictures that others put on the wall, and that they have not seen there.
pub async fn news(app: State, caller: Caller) -> Result<Json<News>> {
    let mut db = app.db.acquire().await?;
    Ok(Json(News { pictures: waiting(&mut db, caller.user_id).await? }))
}

async fn waiting(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<PutUp>> {
    let mut pictures: Vec<PutUp> = sqlx::query_as(
        "SELECT c.server_id, f.channel_id, f.message_id,
             json_build_object('id', f.id, 'name', f.name, 'size', f.size) AS file,
             coalesce(w.put_by, '00000000-0000-0000-0000-000000000000') AS put_by,
             coalesce(u.display_name, 'Deleted account') AS put_by_name, w.put_at
         FROM wall w JOIN files f ON f.id = w.file_id JOIN channels c ON c.id = f.channel_id
         LEFT JOIN users u ON u.id = w.put_by
         WHERE f.uploader_id = $1 AND NOT w.seen AND w.put_by IS DISTINCT FROM $1
             AND w.put_at <= now() - make_interval(secs => $2)
         ORDER BY w.put_at, f.message_id, f.position LIMIT 100",
    )
    .bind(user_id)
    .bind(UNDO.as_secs_f64())
    .fetch_all(&mut *db)
    .await?;
    let mut servers: Vec<Uuid> = pictures.iter().map(|p| p.server_id).collect();
    servers.sort();
    servers.dedup();
    for server_id in servers {
        let access = Access::find(db, server_id, user_id).await?;
        pictures.retain(|p| {
            p.server_id != server_id || access.as_ref().is_some_and(|a| a.can_view(p.channel_id))
        });
    }
    Ok(pictures)
}

/// The caller knows about these now, and is not told about them again.
pub async fn see(app: State, caller: Caller, Json(body): Json<Seen>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let seen = sqlx::query(
        "UPDATE wall w SET seen = true FROM files f
         WHERE f.id = w.file_id AND f.uploader_id = $1 AND w.file_id = ANY($2) AND NOT w.seen
             AND w.put_at IS NOT NULL",
    )
    .bind(caller.user_id)
    .bind(&body.file_ids)
    .execute(&mut *tx)
    .await?;
    if seen.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::WallNews).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}
