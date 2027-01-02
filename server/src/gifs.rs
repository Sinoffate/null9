//! GIFs that a server keeps for everyone to choose from. In a message one is a file like any
//! other, so every app can show it. It is not copied, so it takes up its space only once.

use axum::{extract::Request, http::StatusCode, response::Response};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path, Upload},
    files::{self, File},
    gif,
    log::Entry,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// In bytes.
const LARGEST: usize = 8_000_000;
/// The same as base64, with the name around it.
const LARGEST_BODY: usize = 10_700_000;
/// Every app that opens the window loads the whole list.
const PER_SERVER: i64 = 1000;
const NAME_CHARS: usize = 60;

#[derive(Serialize, sqlx::FromRow)]
pub struct Gif {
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
    /// The newest first.
    gifs: Vec<Gif>,
    /// How much room they can take together.
    max_bytes: i64,
}

#[derive(Deserialize)]
struct New {
    name: String,
    /// In base64.
    file: String,
}

#[derive(Deserialize)]
pub struct Rename {
    pub name: String,
}

#[derive(Deserialize)]
pub struct Choose {
    gif_id: Uuid,
}

pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<All>> {
    files::store(&app)?;
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let gifs = sqlx::query_as(
        "SELECT id, name, size, added_by, created_at FROM gifs
         WHERE server_id = $1 AND NOT is_sticker ORDER BY id DESC",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(All { gifs, max_bytes: app.config.max_gif_bytes }))
}

pub async fn add(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    request: Request,
) -> Result<(StatusCode, Json<Gif>)> {
    let store = files::store(&app)?;
    let upload = Upload::new(request, "GIF", LARGEST_BODY)?;
    app.limits.emoji(caller.user_id)?;
    // Before the file arrives, and again once nobody can change it.
    let access = Access::load(&mut *app.db.acquire().await?, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let New { name, file } = serde_json::from_slice(&upload.read().await?)
        .map_err(|_| Error::Invalid("That is not a GIF this server accepts.".into()))?;
    let name = checked_name(&name)?;
    let file = BASE64_STANDARD.decode(file).unwrap_or_default();
    if file.len() > LARGEST || !gif::is_plain(&file) {
        return invalid("That is not a GIF this server accepts.");
    }

    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_EMOJI)?;
    let (count, bytes): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(size), 0) FROM gifs
             WHERE server_id = $1 AND NOT is_sticker",
    )
    .bind(server_id)
    .fetch_one(&mut *tx)
    .await?;
    if count >= PER_SERVER || bytes + file.len() as i64 > app.config.max_gif_bytes {
        return Err(Error::Conflict("There is no room for more GIFs. Remove one first."));
    }
    let added: Gif = sqlx::query_as(
        "INSERT INTO gifs (id, server_id, name, added_by, size) VALUES ($1, $2, $3, $4, $5)
         RETURNING id, name, size, added_by, created_at",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(&name)
    .bind(caller.user_id)
    .bind(file.len() as i32)
    .fetch_one(&mut *tx)
    .await?;
    // Without the name, which is as private as that of a file.
    Entry::new("gif_added").add(&mut tx, &access).await?;
    store.write(added.id, &file).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(added)))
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
    sqlx::query("UPDATE gifs SET name = $2 WHERE id = $1")
        .bind(id)
        .bind(&name)
        .execute(&mut *tx)
        .await?;
    Entry::new("gif_renamed").add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Erases the file at once, also for the messages it is in.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, _) = lock(&mut tx, server_id, id, caller).await?;
    sqlx::query("DELETE FROM gifs WHERE id = $1").bind(id).execute(&mut *tx).await?;
    Entry::new("gif_removed").add(&mut tx, &access).await?;
    tx.commit().await?;
    if let Some(store) = &app.files {
        store.removed.notify_one();
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Locks the server for changing one of its GIFs, and returns the name that it has now.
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
        "SELECT name FROM gifs WHERE id = $1 AND server_id = $2 AND NOT is_sticker",
    )
    .bind(id)
    .bind(server_id)
    .fetch_one(db)
    .await?;
    Ok((access, name))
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
         WHERE g.id = $1 AND m.user_id = $2 AND NOT g.is_sticker",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    files::serve(&app, id, &format!("{name}.gif"), request).await
}

/// Makes one a file that is ready to go into a message in this channel.
pub async fn choose(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Choose>,
) -> Result<(StatusCode, Json<File>)> {
    make_file(&app, caller, channel_id, body.gif_id, false).await
}

/// Also for the stickers, which are kept in the same place.
pub async fn make_file(
    app: &App,
    caller: Caller,
    channel_id: Uuid,
    id: Uuid,
    is_sticker: bool,
) -> Result<(StatusCode, Json<File>)> {
    files::store(app)?;
    app.limits.file(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    // How large a file their roles allow is about uploads, and this one is here already.
    let access = files::may_share(&mut tx, channel_id, caller.user_id).await?;
    let waiting: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM files
         WHERE uploader_id = $1 AND in_backup IS NULL AND message_id IS NULL AND NOT sent_direct",
    )
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if waiting >= files::WAITING_PER_PERSON {
        return Err(files::TOO_MANY_WAITING);
    }
    // Only one of the server that the channel is on.
    let file = sqlx::query_as(
        "INSERT INTO files (id, channel_id, uploader_id, name, size, uploaded, gif_id, is_sticker)
         SELECT $1, $2, $3, name || CASE WHEN is_sticker THEN '.png' ELSE '.gif' END, size, true,
             id, nullif(is_sticker, false) FROM gifs
         WHERE id = $4 AND server_id = $5 AND is_sticker = $6 AND taken_off_at IS NULL
         RETURNING id, name, size, CASE WHEN is_sticker THEN gif_id END AS sticker_id",
    )
    .bind(Uuid::now_v7())
    .bind(channel_id)
    .bind(caller.user_id)
    .bind(id)
    .bind(access.server_id)
    .bind(is_sticker)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or(Error::Conflict(if is_sticker {
        "That sticker is no longer on this server."
    } else {
        "That GIF is no longer on this server."
    }))?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(file)))
}

/// It becomes the name of a file.
pub fn checked_name(name: &str) -> Result<String> {
    files::file_name(&text::name("The name", name, NAME_CHARS)?)
}
