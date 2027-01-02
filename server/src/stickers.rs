//! Stickers: pictures that stand alone as a message. They are kept like the GIFs of a server, and
//! in a message one is a file, so an app that doesn't know them shows a picture. Whoever posted
//! the picture that one was made from is told, and can take it back. Someone who is in it can
//! take it off for everyone, and need not say who they are.

use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::{extract::Request, http::StatusCode, response::Response};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event, Personal},
    extract::{Json, Path, Upload},
    files::{self, File},
    gifs::{self, Rename},
    log::Entry,
    permissions::Permissions,
    png,
};

type State = axum::extract::State<App>;

/// In bytes.
const LARGEST: usize = 500_000;
/// The same as base64, with the name around it.
const LARGEST_BODY: usize = 700_000;
/// So they can take up to 250 MB for each server.
const PER_SERVER: i64 = 500;

/// How long someone in a picture can undo taking a sticker off. Apps offer it for 10 seconds, and
/// the rest is for a slow connection.
const UNDO: Duration = Duration::from_secs(15);

/// The endings of the pictures that apps show. The server never looks into files.
const PICTURES: [&str; 5] = ["png", "jpg", "jpeg", "gif", "webp"];

const NAME_TAKEN: Error = Error::Conflict("This server already has a sticker with that name.");

/// Who took which sticker off, for as long as they can undo it. Only in memory, because nobody
/// may find out later who it was.
#[derive(Default)]
pub struct Undos(Mutex<HashMap<Uuid, (Uuid, Instant)>>);

impl Undos {
    /// Those that can still be undone.
    fn fresh(&self) -> MutexGuard<'_, HashMap<Uuid, (Uuid, Instant)>> {
        let mut undos = self.0.lock().unwrap_or_else(|e| e.into_inner());
        undos.retain(|_, (_, at)| at.elapsed() < UNDO);
        undos
    }
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Sticker {
    id: Uuid,
    name: String,
    /// In bytes.
    size: i32,
    added_by: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    /// Who posted the picture that it was made from. Empty if it was made from a file.
    poster_id: Option<Uuid>,
}

#[derive(Serialize)]
pub struct All {
    /// The newest first.
    stickers: Vec<Sticker>,
    /// How many there can be.
    max: i64,
}

#[derive(Deserialize)]
struct New {
    name: String,
    /// A PNG in base64.
    image: String,
    /// The picture in a channel that it was made from.
    made_from: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct Choose {
    sticker_id: Uuid,
}

#[derive(Deserialize)]
pub struct ShowsMe {
    /// False to undo it.
    off: bool,
}

#[derive(Serialize)]
pub struct News {
    stickers: Vec<MadeFromYours>,
}

/// A sticker that someone made from a picture of the caller.
#[derive(Serialize, sqlx::FromRow)]
struct MadeFromYours {
    server_id: Uuid,
    id: Uuid,
    name: String,
    added_by: Uuid,
    added_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Seen {
    sticker_ids: Vec<Uuid>,
}

pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<All>> {
    files::store(&app)?;
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let stickers = sqlx::query_as(
        "SELECT id, name, size, added_by, created_at, poster_id FROM gifs
         WHERE server_id = $1 AND is_sticker AND taken_off_at IS NULL ORDER BY id DESC",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(All { stickers, max: PER_SERVER }))
}

pub async fn add(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    request: Request,
) -> Result<(StatusCode, Json<Sticker>)> {
    let store = files::store(&app)?;
    let upload = Upload::new(request, "sticker", LARGEST_BODY)?;
    app.limits.emoji(caller.user_id)?;
    // Before the picture arrives, and again once nobody can change it.
    let access = Access::load(&mut *app.db.acquire().await?, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let New { name, image, made_from } = serde_json::from_slice(&upload.read().await?)
        .map_err(|_| Error::Invalid("That is not a sticker this server accepts.".into()))?;
    let name = gifs::checked_name(&name)?;
    let image = BASE64_STANDARD.decode(image).unwrap_or_default();
    if image.len() > LARGEST || !png::is_sticker(&image) {
        return invalid("That is not a sticker this server accepts.");
    }

    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let poster_id = match made_from {
        Some(file_id) => Some(poster(&mut tx, server_id, file_id, caller.user_id).await?),
        None => None,
    };
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM gifs WHERE server_id = $1 AND is_sticker")
            .bind(server_id)
            .fetch_one(&mut *tx)
            .await?;
    if count >= PER_SERVER {
        return Err(Error::Conflict("There is no room for more stickers. Take one out first."));
    }
    let added = sqlx::query_as(
        "INSERT INTO gifs (id, server_id, name, added_by, size, is_sticker, made_from, poster_id,
             poster_saw)
         VALUES ($1, $2, $3, $4, $5, true, $6, $7, $7 IS NOT DISTINCT FROM $4)
         RETURNING id, name, size, added_by, created_at, poster_id",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(&name)
    .bind(caller.user_id)
    .bind(image.len() as i32)
    .bind(made_from)
    .bind(poster_id)
    .fetch_one(&mut *tx)
    .await;
    let added: Sticker = match added {
        Err(e) if is_duplicate(&e) => return Err(NAME_TAKEN),
        other => other?,
    };
    // Without the name, like that of a GIF.
    Entry::new("sticker_added").add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::StickersChanged).await?;
    if let Some(poster_id) = poster_id
        && poster_id != caller.user_id
    {
        events::tell_person(&mut tx, poster_id, Personal::StickerNews).await?;
    }
    store.write(added.id, &image).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(added)))
}

/// Who posted this picture, if the caller may make a sticker from it. One that they can't see
/// looks the same as one that is gone.
async fn poster(
    db: &mut PgConnection,
    server_id: Uuid,
    file_id: Uuid,
    user_id: Uuid,
) -> Result<Uuid> {
    const GONE: Error = Error::Gone("That picture is gone.");
    #[derive(sqlx::FromRow)]
    struct Picture {
        channel_id: Uuid,
        name: String,
        uploader_id: Uuid,
        is_sticker: bool,
        refused_by_poster: bool,
        refused_for_good: bool,
    }
    // What had to come off the photo wall is not wanted here either. Locked, so that the message
    // can't go meanwhile.
    let found: Option<Picture> = sqlx::query_as(
        "SELECT f.channel_id, f.name, f.uploader_id, f.is_sticker IS TRUE AS is_sticker,
             f.sticker_refused IS NOT NULL OR coalesce(w.stays_off, false) AS refused_by_poster,
             f.sticker_refused IS NOT DISTINCT FROM 'shown' OR coalesce(w.for_good, false)
                 OR EXISTS (SELECT FROM gifs g
                     WHERE g.made_from = f.id AND g.server_id = $2 AND g.taken_off_at IS NOT NULL)
                 AS refused_for_good
         FROM files f JOIN channels c ON c.id = f.channel_id LEFT JOIN wall w ON w.file_id = f.id
         WHERE f.id = $1 AND c.server_id = $2 AND f.message_id IS NOT NULL
         FOR KEY SHARE OF f",
    )
    .bind(file_id)
    .bind(server_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some(picture) = found else { return Err(GONE) };
    match access::for_channel(db, picture.channel_id, user_id).await {
        Err(Error::NotFound) => return Err(GONE),
        other => other?,
    };
    let is_picture = picture
        .name
        .rsplit_once('.')
        .is_some_and(|(_, end)| PICTURES.iter().any(|known| end.eq_ignore_ascii_case(known)));
    if !is_picture || picture.is_sticker {
        return invalid("No sticker can be made from that file.");
    }
    let is_own = picture.uploader_id == user_id;
    if picture.refused_for_good || picture.refused_by_poster && !is_own {
        return Err(Error::Conflict("Someone doesn’t want a sticker of that picture."));
    }
    Ok(picture.uploader_id)
}

pub async fn rename(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Rename>,
) -> Result<StatusCode> {
    let name = gifs::checked_name(&body.name)?;
    let mut tx = app.db.begin().await?;
    let (access, old) = lock(&mut tx, server_id, id, caller).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    if name == old.name {
        return Ok(StatusCode::NO_CONTENT);
    }
    let renamed = sqlx::query("UPDATE gifs SET name = $2 WHERE id = $1")
        .bind(id)
        .bind(&name)
        .execute(&mut *tx)
        .await;
    match renamed {
        Err(e) if is_duplicate(&e) => return Err(NAME_TAKEN),
        other => other?,
    };
    Entry::new("sticker_renamed").add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::StickersChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Erases it at once, also for the messages it is in, which keep its name. Whoever posted the
/// picture can do that too, and then nobody else makes another from it.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, sticker) = lock(&mut tx, server_id, id, caller).await?;
    let is_poster = sticker.poster_id == Some(caller.user_id);
    if is_poster {
        if let Some(file_id) = sticker.made_from {
            refuse(&mut tx, &[file_id], "poster").await?;
        }
    } else {
        access.require(Permissions::MANAGE_EMOJI)?;
    }
    sqlx::query("DELETE FROM gifs WHERE id = $1").bind(id).execute(&mut *tx).await?;
    let mut entry = Entry::new("sticker_removed").person(sticker.added_by);
    if is_poster && sticker.added_by != caller.user_id {
        entry = entry.detail("taken_back", true);
    }
    entry.add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::StickersChanged).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(StatusCode::NO_CONTENT)
}

#[derive(sqlx::FromRow)]
struct Locked {
    name: String,
    added_by: Uuid,
    made_from: Option<Uuid>,
    poster_id: Option<Uuid>,
}

/// Locks the server for changing one of its stickers. What the caller may do has to be checked
/// after this.
async fn lock(
    db: &mut PgConnection,
    server_id: Uuid,
    id: Uuid,
    caller: Caller,
) -> Result<(Access, Locked)> {
    events::lock_server(db, server_id).await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    let sticker = sqlx::query_as(
        "SELECT name, added_by, made_from, poster_id FROM gifs
         WHERE id = $1 AND server_id = $2 AND is_sticker AND taken_off_at IS NULL",
    )
    .bind(id)
    .bind(server_id)
    .fetch_one(db)
    .await?;
    Ok((access, sticker))
}

/// Remembers that no sticker is wanted from these pictures, also if their messages are hidden at
/// this moment. What someone in a picture wants outweighs the person who posted it.
async fn refuse(db: &mut PgConnection, file_ids: &[Uuid], by: &str) -> Result<()> {
    for query in [
        "UPDATE files SET sticker_refused = $2
         WHERE id = ANY($1) AND sticker_refused IS DISTINCT FROM 'shown'",
        "UPDATE hidden_messages h SET files = (
             SELECT jsonb_agg(CASE WHEN (f ->> 'id')::uuid = ANY($1)
                     AND f ->> 'sticker_refused' IS DISTINCT FROM 'shown'
                 THEN f || jsonb_build_object('sticker_refused', $2) ELSE f END)
             FROM jsonb_array_elements(h.files) f)
         WHERE EXISTS (SELECT FROM jsonb_array_elements(h.files) f
             WHERE (f ->> 'id')::uuid = ANY($1))",
    ] {
        sqlx::query(query).bind(file_ids).bind(by).execute(&mut *db).await?;
    }
    Ok(())
}

/// For someone who is in the picture. Everyone in the server can do it, because nobody can know
/// who that is. It is gone for everyone at once, and erased when it can't be undone any more.
pub async fn shows_me(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<ShowsMe>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let server_id: Uuid = sqlx::query_scalar(
        "SELECT g.server_id FROM gifs g JOIN members m USING (server_id)
         WHERE g.id = $1 AND m.user_id = $2 AND g.is_sticker",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    events::lock_server(&mut tx, server_id).await?;
    Access::load(&mut tx, server_id, caller.user_id).await?;
    if body.off {
        let added_by: Option<Uuid> = sqlx::query_scalar(
            "UPDATE gifs SET taken_off_at = clock_timestamp()
             WHERE id = $1 AND taken_off_at IS NULL RETURNING added_by",
        )
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?;
        // Someone else was faster.
        let Some(added_by) = added_by else { return Ok(StatusCode::NO_CONTENT) };
        app.limits.shows_me(caller.user_id, 1)?;
        // The log says that it happened, and never who it was.
        Entry::new("sticker_taken_off").person(added_by).add_by(&mut tx, server_id, None).await?;
    } else {
        let may = app.sticker_undos.fresh().get(&id).is_some_and(|(by, _)| *by == caller.user_id);
        if !may {
            return Err(Error::Conflict("It is too late to undo that."));
        }
        sqlx::query_scalar::<_, Uuid>(
            "UPDATE gifs SET taken_off_at = NULL
             WHERE id = $1 AND taken_off_at IS NOT NULL RETURNING id",
        )
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(Error::Conflict("It is too late to undo that."))?;
    }
    events::emit(&mut tx, server_id, Event::StickersChanged).await?;
    tx.commit().await?;
    if body.off {
        app.sticker_undos.fresh().insert(id, (caller.user_id, Instant::now()));
        tokio::spawn(async move {
            tokio::time::sleep(UNDO).await;
            // Forgets who it was, and erases it.
            drop(app.sticker_undos.fresh());
            files::wake_remover(&app);
        });
    } else {
        app.sticker_undos.fresh().remove(&id);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Erases what someone took off, once they can't undo it any more.
pub async fn erase_taken_off(db: &PgPool) -> Result<()> {
    let mut tx = db.begin().await?;
    let made_from: Vec<Option<Uuid>> = sqlx::query_scalar(
        "DELETE FROM gifs WHERE taken_off_at <= clock_timestamp() - make_interval(secs => $1)
         RETURNING made_from",
    )
    .bind(UNDO.as_secs_f64())
    .fetch_all(&mut *tx)
    .await?;
    if !made_from.is_empty() {
        let files: Vec<Uuid> = made_from.into_iter().flatten().collect();
        refuse(&mut tx, &files, "shown").await?;
        tx.commit().await?;
    }
    Ok(())
}

/// Only for members of its server.
pub async fn content(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    request: Request,
) -> Result<Response> {
    let name: String = sqlx::query_scalar(
        "SELECT g.name FROM gifs g JOIN members m USING (server_id)
         WHERE g.id = $1 AND m.user_id = $2 AND g.is_sticker AND g.taken_off_at IS NULL",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    files::serve(&app, id, &format!("{name}.png"), request).await
}

/// Makes one a file that is ready to go into a message in this channel.
pub async fn choose(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Choose>,
) -> Result<(StatusCode, Json<File>)> {
    gifs::make_file(&app, caller, channel_id, body.sticker_id, true).await
}

/// The stickers that others made from pictures of the caller, and that they don't know about yet.
pub async fn news(app: State, caller: Caller) -> Result<Json<News>> {
    let stickers = sqlx::query_as(
        "SELECT g.server_id, g.id, g.name, g.added_by, u.display_name AS added_by_name,
             g.created_at
         FROM gifs g JOIN members m ON m.server_id = g.server_id AND m.user_id = g.poster_id
         JOIN users u ON u.id = g.added_by
         WHERE g.poster_id = $1 AND NOT g.poster_saw AND g.taken_off_at IS NULL
         ORDER BY g.id LIMIT 100",
    )
    .bind(caller.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(News { stickers }))
}

/// The caller knows about these now, and is not told about them again.
pub async fn see(app: State, caller: Caller, Json(body): Json<Seen>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let seen = sqlx::query(
        "UPDATE gifs SET poster_saw = true
         WHERE id = ANY($2) AND poster_id = $1 AND NOT poster_saw",
    )
    .bind(caller.user_id)
    .bind(&body.sticker_ids)
    .execute(&mut *tx)
    .await?;
    if seen.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::StickerNews).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}
