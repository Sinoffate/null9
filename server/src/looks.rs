//! How someone's name and picture look to others: an effect, a frame, and a banner on their
//! profile. Effects and frames are words that the app has a drawing for. A banner is a picture,
//! checked like the one in a theme.

use axum::{
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    accounts::{self, Account},
    auth::Caller,
    error::{Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    files,
    log::Entry,
    overrides,
    permissions::Permissions,
    png,
    profiles::{Change, receive},
};

type State = axum::extract::State<App>;

/// In bytes. Many web proxies refuse more than this unless told otherwise.
const LARGEST_BANNER: usize = 1_000_000;

/// Colors and gradients for a name. None may look like a warning, a sign for encryption or a
/// moderator. Accounts hold these words, so add new ones and never give one another meaning.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum NameEffect {
    Sky,
    Violet,
    Rose,
    Sand,
    Ocean,
    Dusk,
    Orchid,
    Frost,
}

/// Frames around a picture. The same rules hold for them.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Frame {
    Ring,
    Double,
    Dots,
    Waves,
    Leaves,
    Petals,
    Stars,
    Pixels,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Look {
    name_effect: Option<NameEffect>,
    frame: Option<Frame>,
}

/// Replaces the caller's effect and frame.
pub async fn set(app: State, caller: Caller, Json(look): Json<Look>) -> Result<Json<Account>> {
    // Taking both away always works.
    if look.name_effect.is_some() || look.frame.is_some() {
        app.limits.profile_change(caller.user_id)?;
    }
    let mut change = Change::start(&app, caller.user_id).await?;
    let changed = sqlx::query(
        "UPDATE users SET name_effect = $2, frame = $3
         WHERE id = $1 AND (name_effect, frame) IS DISTINCT FROM ($2, $3)",
    )
    .bind(caller.user_id)
    .bind(look.name_effect)
    .bind(look.frame)
    .execute(&mut *change.tx)
    .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    if changed.rows_affected() > 0 {
        change.save().await?;
    }
    Ok(Json(account))
}

/// Takes the picture itself, not JSON.
pub async fn set_banner(app: State, caller: Caller, request: Request) -> Result<Json<Account>> {
    let image = receive(&app, caller, request, "banner", LARGEST_BANNER).await?;
    if !png::is_backdrop(&image) {
        return invalid("That is not a banner this server accepts.");
    }
    let mut change = Change::start(&app, caller.user_id).await?;
    sqlx::query(
        "INSERT INTO banners (id, user_id, image) VALUES ($1, $2, $3)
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

/// Also succeeds without a banner, so that an app can safely try again.
pub async fn remove_banner(app: State, caller: Caller) -> Result<Json<Account>> {
    let mut change = Change::start(&app, caller.user_id).await?;
    let removed = sqlx::query("DELETE FROM banners WHERE user_id = $1")
        .bind(caller.user_id)
        .execute(&mut *change.tx)
        .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    if removed.rows_affected() > 0 {
        change.save().await?;
    }
    Ok(Json(account))
}

/// Only for people who share a server with them where no moderator turned it off.
pub async fn banner(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let image: Vec<u8> = sqlx::query_scalar(
        "SELECT p.image FROM banners p
         WHERE p.id = $1 AND (p.user_id = $2 OR EXISTS (
             SELECT FROM members a JOIN members b USING (server_id)
             WHERE a.user_id = p.user_id AND b.user_id = $2 AND NOT a.banner_off))",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    let mut response = image.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

pub async fn turn_off(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    switch(app, caller, path, true).await
}

pub async fn allow(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    switch(app, caller, path, false).await
}

/// Holds for whatever banner they choose next too, or they could just choose another one.
async fn switch(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    is_off: bool,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::TURN_OFF_BANNERS)?;
    access.require_above_member(&mut tx, user_id).await?;
    Access::load(&mut tx, server_id, user_id).await?;
    let changed = sqlx::query(
        "UPDATE members SET banner_off = $3
         WHERE server_id = $1 AND user_id = $2 AND banner_off <> $3",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(is_off)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        let action = if is_off { "banner_turned_off" } else { "banner_allowed" };
        Entry::new(action).person(user_id).add(&mut tx, &access).await?;
        events::emit(&mut tx, server_id, Event::MemberUpdated(user_id)).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
