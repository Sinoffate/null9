//! What stands behind the messages of a channel, for everyone who opens it: a drawing that the
//! app has, or a picture, checked like the one in a theme.

use std::collections::HashMap;

use axum::{extract::Request, http::StatusCode, response::Response};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::{self, Kind},
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Upload},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    png, profiles,
};

type State = axum::extract::State<App>;

/// In bytes. Many web proxies refuse more than this unless told otherwise.
const LARGEST: usize = 1_000_000;
/// Pictures, in the channels that someone can see. Drawings take no room.
const PER_SERVER: i64 = 100;

/// The drawings that the app has. The database holds these words, so add new ones and never
/// give one another meaning.
#[derive(Clone, Copy, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Scene {
    Grid,
    Rain,
    Stars,
    City,
    Aurora,
    Embers,
    Waves,
    Petals,
    Contours,
    Peaks,
}

/// Either a drawing or a picture.
#[derive(Serialize)]
pub struct Background {
    scene: Option<Scene>,
    /// Its id.
    picture: Option<Uuid>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Drawing {
    scene: Scene,
}

/// Those of these channels that have one, by the id of the channel.
pub async fn among(db: &mut PgConnection, channels: &[Uuid]) -> Result<HashMap<Uuid, Background>> {
    let found: Vec<(Uuid, Option<Scene>, Option<Uuid>)> = sqlx::query_as(
        "SELECT channel_id, scene, CASE WHEN scene IS NULL THEN id END
         FROM channel_backgrounds WHERE channel_id = ANY($1)",
    )
    .bind(channels)
    .fetch_all(db)
    .await?;
    Ok(found.into_iter().map(|(id, scene, picture)| (id, Background { scene, picture })).collect())
}

pub async fn set_scene(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(Drawing { scene }): Json<Drawing>,
) -> Result<StatusCode> {
    app.limits.background_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    require_setting(&mut tx, &access, channel_id).await?;
    let old = now(&mut tx, channel_id).await?;
    if old.as_ref().is_some_and(|old| old.scene == Some(scene)) {
        return Ok(StatusCode::NO_CONTENT);
    }
    save(&mut tx, channel_id, Some(scene), None).await?;
    announce(&mut tx, &access, channel_id, old, Some(json!(scene))).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes the picture itself, not JSON.
pub async fn set_picture(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    request: Request,
) -> Result<StatusCode> {
    let upload = Upload::new(request, "background", LARGEST)?;
    app.limits.background(caller.user_id)?;
    {
        // Before the picture arrives, and again once nobody can change it.
        let mut db = app.db.acquire().await?;
        let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
        require_setting(&mut db, &access, channel_id).await?;
    }
    let image = upload.read().await?;
    if !png::is_backdrop(&image) {
        return invalid("That is not a picture this server accepts.");
    }

    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    require_setting(&mut tx, &access, channel_id).await?;
    let old = now(&mut tx, channel_id).await?;
    // Another picture in place of the old one takes no more room.
    if old.as_ref().is_none_or(|old| old.picture.is_none()) {
        require_room(&mut tx, &access).await?;
    }
    save(&mut tx, channel_id, None, Some((&image, caller.user_id))).await?;
    announce(&mut tx, &access, channel_id, old, Some(json!("picture"))).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Also succeeds without one, so that an app can safely try again.
pub async fn remove(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    app.limits.background_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    let old = now(&mut tx, channel_id).await?;
    if old.is_some() {
        sqlx::query("DELETE FROM channel_backgrounds WHERE channel_id = $1")
            .bind(channel_id)
            .execute(&mut *tx)
            .await?;
        announce(&mut tx, &access, channel_id, old, None).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Only for people who can see its channel.
pub async fn picture(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    let channel_id: Uuid = sqlx::query_scalar(
        "SELECT channel_id FROM channel_backgrounds WHERE id = $1 AND scene IS NULL",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let image: Vec<u8> = sqlx::query_scalar("SELECT image FROM channel_backgrounds WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    Ok(profiles::show_picture(image))
}

async fn require_setting(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<()> {
    access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    if channels::kind(db, channel_id).await? != Kind::Text {
        return invalid("Only text channels have a background.");
    }
    Ok(())
}

/// Counts only what the person can see, or the answer would tell them of hidden channels.
async fn require_room(db: &mut PgConnection, access: &Access) -> Result<()> {
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM channel_backgrounds WHERE channel_id = ANY($1) AND scene IS NULL",
    )
    .bind(access.visible_channels(db).await?)
    .fetch_one(db)
    .await?;
    if count >= PER_SERVER {
        return Err(Error::Conflict(
            "Too many channels of this server have a picture. Take one out first.",
        ));
    }
    Ok(())
}

async fn now(db: &mut PgConnection, channel_id: Uuid) -> Result<Option<Background>> {
    Ok(among(db, &[channel_id]).await?.remove(&channel_id))
}

/// Either a drawing, or a picture and who chose it.
async fn save(
    db: &mut PgConnection,
    channel_id: Uuid,
    scene: Option<Scene>,
    picture: Option<(&[u8], Uuid)>,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO channel_backgrounds (channel_id, id, scene, image, set_by)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (channel_id) DO UPDATE SET id = excluded.id, scene = excluded.scene,
             image = excluded.image, set_by = excluded.set_by",
    )
    .bind(channel_id)
    .bind(Uuid::now_v7())
    .bind(scene)
    .bind(picture.map(|(image, _)| image))
    .bind(picture.map(|(_, set_by)| set_by))
    .execute(db)
    .await?;
    Ok(())
}

/// Notes the change in the log, and lets every app load the channels again. One picture for
/// another is a change too, though the log says the same word for both.
async fn announce(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    old: Option<Background>,
    new: Option<serde_json::Value>,
) -> Result<()> {
    let old = old.map(|old| old.scene.map_or(json!("picture"), |scene| json!(scene)));
    Entry::new("channel_updated")
        .place(Place::Channel(channel_id))
        .detail("background", json!({ "from": old, "to": new }))
        .add(db, access)
        .await?;
    events::emit(db, access.server_id, Event::ChannelsChanged).await?;
    Ok(())
}
