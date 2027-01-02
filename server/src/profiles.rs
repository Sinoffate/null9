//! What people show about themselves: their name, a few words and a picture. Only people
//! who share a server with them can see it.

use axum::{
    body::Bytes,
    extract::Request,
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Serialize};
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

use crate::{
    App,
    accounts::{self, Account},
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Upload},
    files,
    looks::{Frame, NameEffect},
    members, newcomers, png,
    statuses::Status,
    text,
};

type State = axum::extract::State<App>;

/// In bytes. Many web proxies refuse more than this unless told otherwise.
const LARGEST_PICTURE: usize = 1_000_000;

const CHANGED: Error = Error::Conflict("Your account was just changed. Try again.");

#[derive(Deserialize)]
pub struct Update {
    display_name: Option<String>,
    about: Option<String>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Profile {
    id: Uuid,
    username: String,
    display_name: String,
    about: String,
    picture: Option<Uuid>,
    name_effect: Option<NameEffect>,
    frame: Option<Frame>,
    /// None too if a moderator turned it off on every server that both are in.
    banner: Option<Uuid>,
    status: Option<sqlx::types::Json<Status>>,
}

pub async fn show(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<Json<Profile>> {
    let profile = sqlx::query_as(
        "SELECT u.id, u.username, u.display_name, u.about, p.id AS picture, st.status,
             u.name_effect, u.frame, CASE WHEN u.id = $2 OR EXISTS (
                 SELECT FROM members a JOIN members b USING (server_id)
                 WHERE a.user_id = u.id AND b.user_id = $2 AND NOT a.banner_off)
             THEN bn.id END AS banner
         FROM users u LEFT JOIN pictures p ON p.user_id = u.id
         LEFT JOIN banners bn ON bn.user_id = u.id
         LEFT JOIN shown_statuses st ON st.user_id = u.id
         WHERE u.id = $1 AND NOT u.being_deleted AND (u.id = $2 OR EXISTS (
             SELECT FROM members a JOIN members b USING (server_id)
             WHERE a.user_id = u.id AND b.user_id = $2))",
    )
    .bind(user_id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    Ok(Json(profile))
}

/// Changes the caller's name or what they say about themselves.
pub async fn update(app: State, caller: Caller, Json(body): Json<Update>) -> Result<Json<Account>> {
    let name = body.display_name.map(|n| text::name("The display name", &n, 40)).transpose()?;
    let about = body.about.map(|a| text::about(&a)).transpose()?;
    app.limits.profile_change(caller.user_id)?;
    let mut change = Change::start(&app, caller.user_id).await?;
    let changed = sqlx::query(
        "UPDATE users SET display_name = coalesce($2, display_name), about = coalesce($3, about)
         WHERE id = $1 AND (display_name <> $2 OR about <> $3)",
    )
    .bind(caller.user_id)
    .bind(name)
    .bind(about)
    .execute(&mut *change.tx)
    .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    if changed.rows_affected() > 0 {
        change.save().await?;
    }
    Ok(Json(account))
}

/// Reads something that others will see or hear of the caller. Nothing larger than `largest`
/// gets into memory.
pub async fn receive(
    app: &App,
    caller: Caller,
    request: Request,
    what: &str,
    largest: usize,
) -> Result<Bytes> {
    let upload = Upload::new(request, what, largest)?;
    app.limits.profile_change(caller.user_id)?;
    upload.read().await
}

/// Takes the picture itself, not JSON.
pub async fn set_picture(app: State, caller: Caller, request: Request) -> Result<Json<Account>> {
    let image = receive(&app, caller, request, "picture", LARGEST_PICTURE).await?;
    if !png::is_ours(&image) {
        return invalid("That is not a picture this server accepts.");
    }
    let mut change = Change::start(&app, caller.user_id).await?;
    sqlx::query(
        "INSERT INTO pictures (id, user_id, image) VALUES ($1, $2, $3)
         ON CONFLICT (user_id) DO UPDATE SET id = excluded.id, image = excluded.image",
    )
    .bind(Uuid::now_v7())
    .bind(caller.user_id)
    .bind(&image[..])
    .execute(&mut *change.tx)
    .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    change.save().await?;
    Ok(Json(account))
}

/// Also succeeds without a picture, so that an app can safely try again.
pub async fn remove_picture(app: State, caller: Caller) -> Result<Json<Account>> {
    let mut change = Change::start(&app, caller.user_id).await?;
    let removed = sqlx::query("DELETE FROM pictures WHERE user_id = $1")
        .bind(caller.user_id)
        .execute(&mut *change.tx)
        .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    if removed.rows_affected() > 0 {
        change.save().await?;
    }
    Ok(Json(account))
}

pub async fn picture(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    let is_shown = newcomers::shows_picture(&mut db, id, caller).await?;
    let image: Vec<u8> = sqlx::query_scalar(
        "SELECT p.image FROM pictures p
         WHERE p.id = $1 AND ($3 OR p.user_id = $2 OR EXISTS (
             SELECT FROM members a JOIN members b USING (server_id)
             WHERE a.user_id = p.user_id AND b.user_id = $2))",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(is_shown)
    .fetch_one(&mut *db)
    .await?;
    Ok(show_picture(image))
}

pub fn show_picture(image: Vec<u8>) -> Response {
    let mut response = image.into_response();
    files::only_save(response.headers_mut());
    response
}

/// A change to what others see of someone.
pub struct Change {
    pub tx: Transaction<'static, Postgres>,
    user_id: Uuid,
    servers: Vec<Uuid>,
}

impl Change {
    /// Locks the person's servers and then the account, as everything else does. Until the
    /// change is saved, the account can't be deleted and they can't join a server.
    pub async fn start(app: &App, user_id: Uuid) -> Result<Self> {
        let mut tx = app.db.begin().await?;
        let locked = members::lock_servers_of(&mut tx, user_id).await?;
        let exists: Option<bool> = sqlx::query_scalar(
            "SELECT true FROM users WHERE id = $1 AND NOT being_deleted FOR UPDATE",
        )
        .bind(user_id)
        .fetch_optional(&mut *tx)
        .await?;
        exists.ok_or(Error::Unauthorized("This account was deleted."))?;
        let servers = members::servers_of(&mut tx, user_id).await?;
        if servers.iter().any(|id| !locked.contains(id)) {
            return Err(CHANGED);
        }
        Ok(Self { tx, user_id, servers })
    }

    /// Saves it, and tells everyone who can see it.
    pub async fn save(mut self) -> Result<()> {
        for server_id in self.servers {
            events::emit(&mut self.tx, server_id, Event::MemberUpdated(self.user_id)).await?;
        }
        self.tx.commit().await?;
        Ok(())
    }
}
