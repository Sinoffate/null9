//! The games on the shelf, each with a name, a picture and its sections.

use axum::{
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use super::{
    CHANGED, Change, Game, Readers, State, are_same, check_readers, kept_for, may_read, names,
    roles_of,
    sections::{self, Section},
    world_notices::{notified, tell_notified},
    worlds::{self, World},
};
use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path, Query, Upload, present},
    files,
    log::Entry,
    permissions::Permissions,
    png, text,
};

const PER_SERVER: i64 = 200;
/// With those that were taken off in the last 30 days.
const STORED_PER_SERVER: i64 = 1000;
const NAME_CHARS: usize = 80;
/// In bytes. The app makes them smaller than this.
const LARGEST_PICTURE: usize = 500_000;
/// All of them in a server, in bytes, with those of games that were taken off.
const ALL_PICTURES: i64 = 50_000_000;

const FULL: Error = Error::Conflict("This shelf holds 200 games, which is the most.");

#[derive(Deserialize)]
pub struct New {
    name: String,
    /// Left out or null: everyone.
    role_ids: Readers,
}

#[derive(Deserialize)]
pub struct Update {
    /// The one that the person saw when they started.
    revision: Uuid,
    name: Option<String>,
    /// Left out: no change. Null: everyone.
    #[serde(default, deserialize_with = "present")]
    role_ids: Option<Readers>,
}

/// A game with all that the caller may read about it.
#[derive(Serialize)]
pub struct Page {
    server_id: Uuid,
    can_edit: bool,
    #[serde(flatten)]
    game: Game,
    sections: Vec<Section>,
    worlds: Vec<World>,
}

/// Finds a game that is on the shelf, for someone who may see it.
async fn find(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<(Access, Game)> {
    let server_id: Uuid = sqlx::query_scalar("SELECT server_id FROM shelf_games WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    let game: Game = sqlx::query_as(concat!(
        "SELECT g.id, g.name, p.id AS picture, g.revision, ",
        roles_of!("g"),
        " AS role_ids FROM shelf_games g LEFT JOIN shelf_pictures p ON p.game_id = g.id
         WHERE g.id = $1 AND g.deleted_at IS NULL",
    ))
    .bind(id)
    .fetch_one(db)
    .await?;
    if !may_read(&access, &game.role_ids) {
        return Err(Error::NotFound);
    }
    Ok((access, game))
}

/// The same for someone who may edit the shelf, and nobody else can change it until the
/// transaction ends.
pub async fn lock(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<(Access, Game)> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    let (access, _) = find(db, id, caller).await?;
    access.require(Permissions::EDIT_SHELF)?;
    events::lock_server(db, access.server_id).await?;
    let (access, game) = find(db, id, caller).await?;
    access.require(Permissions::EDIT_SHELF)?;
    Ok((access, game))
}

async fn page(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<Page> {
    let (access, game) = find(db, id, caller).await?;
    let sections = sections::visible(db, &access, id).await?;
    let can_edit = access.server.contains(Permissions::EDIT_SHELF);
    let worlds = worlds::visible(db, &access, Some(id)).await?.remove(&id).unwrap_or_default();
    Ok(Page { server_id: access.server_id, can_edit, game, sections, worlds })
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Page>> {
    // One moment for all of it, or a section could show with the roles from before a change.
    let mut tx = app.db.begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY").await?;
    Ok(Json(page(&mut tx, id, caller).await?))
}

/// How many games there are, on the shelf and in all.
async fn count(db: &mut PgConnection, server_id: Uuid) -> Result<(i64, i64)> {
    let query = "SELECT count(*) FILTER (WHERE deleted_at IS NULL), count(*)
         FROM shelf_games WHERE server_id = $1";
    Ok(sqlx::query_as(query).bind(server_id).fetch_one(db).await?)
}

pub async fn add(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<New>,
) -> Result<(StatusCode, Json<Page>)> {
    app.limits.shelf(caller.user_id)?;
    let name = text::name("The name of the game", &body.name, NAME_CHARS)?;
    let mut tx = app.db.begin().await?;
    Access::load(&mut tx, server_id, caller.user_id).await?.require(Permissions::EDIT_SHELF)?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::EDIT_SHELF)?;
    check_readers(&mut tx, server_id, &body.role_ids).await?;
    let (shown, stored) = count(&mut tx, server_id).await?;
    if shown >= PER_SERVER {
        return Err(FULL);
    }
    if stored >= STORED_PER_SERVER {
        return Err(Error::Conflict("Too many games were taken off lately. Bring one back."));
    }
    let id = Uuid::now_v7();
    let change = Change::start(&mut tx, id).await?;
    sqlx::query("INSERT INTO shelf_games (id, server_id, name, role_ids) VALUES ($1, $2, $3, $4)")
        .bind(id)
        .bind(server_id)
        .bind(&name)
        .bind(&body.role_ids)
        .execute(&mut *tx)
        .await?;
    let roles = names(&mut tx, &body.role_ids).await?;
    let entry = Entry::new("shelf_game_added").detail("name", name).detail("roles", roles);
    entry.add(&mut tx, &access).await?;
    change.tell(&mut tx, server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(page)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let name = body.name.map(|n| text::name("The name of the game", &n, NAME_CHARS)).transpose()?;
    let mut tx = app.db.begin().await?;
    let (access, old) = lock(&mut tx, id, caller).await?;
    if old.revision != body.revision {
        return Err(CHANGED);
    }
    let name = name.unwrap_or_else(|| old.name.clone());
    let readers = match body.role_ids {
        Some(readers) => {
            check_readers(&mut tx, access.server_id, &readers).await?;
            readers
        }
        None => old.role_ids.clone(),
    };
    if name != old.name || !are_same(&readers, &old.role_ids) {
        let (roles_before, roles) =
            (names(&mut tx, &old.role_ids).await?, names(&mut tx, &readers).await?);
        let change = Change::start(&mut tx, id).await?;
        let worlds = worlds::ids_of(&mut tx, id).await?;
        let before = notified(&mut tx, &worlds).await?;
        sqlx::query(
            "UPDATE shelf_games SET name = $2, role_ids = $3, revision = gen_random_uuid()
             WHERE id = $1",
        )
        .bind(id)
        .bind(&name)
        .bind(&readers)
        .execute(&mut *tx)
        .await?;
        let entry = Entry::new("shelf_game_updated").detail("game", &old.name);
        let entry = entry.change("name", &old.name, &name).change("roles", roles_before, roles);
        entry.add(&mut tx, &access).await?;
        change.tell(&mut tx, access.server_id).await?;
        tell_notified(&mut tx, &worlds, before).await?;
    }
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok(Json(page))
}

#[derive(Deserialize)]
pub struct TakeOff {
    /// How many shared worlds the person was told would go for good.
    #[serde(default)]
    worlds: i64,
}

/// It can come back for 30 days, with its sections. Its shared worlds can't, because their saves
/// are large.
pub async fn take_off(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Query(known): Query<TakeOff>,
) -> Result<StatusCode> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (access, game) = lock(&mut tx, id, caller).await?;
    let change = Change::start(&mut tx, id).await?;
    let worlds = worlds::delete_all(&mut tx, id, known.worlds).await?;
    sqlx::query("UPDATE shelf_games SET deleted_at = now(), deleted_by = $2 WHERE id = $1")
        .bind(id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    let entry = Entry::new("shelf_game_deleted").detail("name", game.name);
    entry.detail_if("worlds", worlds).add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(StatusCode::NO_CONTENT)
}

pub async fn restore(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let server_id: Uuid = sqlx::query_scalar("SELECT server_id FROM shelf_games WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    // Nobody else may learn that it was there.
    require_all(&Access::load(&mut tx, server_id, caller.user_id).await?)?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    require_all(&access)?;
    let change = Change::start(&mut tx, id).await?;
    let name: String = sqlx::query_scalar(concat!(
        "UPDATE shelf_games SET deleted_at = NULL, deleted_by = NULL, revision = gen_random_uuid()
         WHERE id = $1 AND deleted_at > now() - ",
        kept_for!(),
        " RETURNING name",
    ))
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if count(&mut tx, server_id).await?.0 > PER_SERVER {
        return Err(FULL);
    }
    Entry::new("shelf_game_restored").detail("name", name).add(&mut tx, &access).await?;
    change.tell(&mut tx, server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok(Json(page))
}

/// For something that only people who may edit the shelf can know of.
pub fn require_all(access: &Access) -> Result<()> {
    if access.server.contains(Permissions::EDIT_SHELF) { Ok(()) } else { Err(Error::NotFound) }
}

/// Takes the picture itself, not JSON.
pub async fn set_picture(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    request: Request,
) -> Result<Json<Page>> {
    let upload = Upload::new(request, "picture", LARGEST_PICTURE)?;
    app.limits.shelf(caller.user_id)?;
    // Before the picture arrives, and again once nobody can change it.
    let (access, _) = find(&mut *app.db.acquire().await?, id, caller).await?;
    access.require(Permissions::EDIT_SHELF)?;
    let image = upload.read().await?;
    if !png::is_backdrop(&image) {
        return invalid("That is not a picture this server accepts.");
    }
    change_picture(&app, caller, id, Some(&image)).await
}

pub async fn remove_picture(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    change_picture(&app, caller, id, None).await
}

async fn change_picture(
    app: &App,
    caller: Caller,
    id: Uuid,
    image: Option<&[u8]>,
) -> Result<Json<Page>> {
    let mut tx = app.db.begin().await?;
    let (access, game) = lock(&mut tx, id, caller).await?;
    let change = Change::start(&mut tx, id).await?;
    let removed = sqlx::query("DELETE FROM shelf_pictures WHERE game_id = $1")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    if let Some(image) = image {
        let others: i64 = sqlx::query_scalar(
            "SELECT coalesce(sum(octet_length(p.image)), 0)::bigint
             FROM shelf_pictures p JOIN shelf_games g ON g.id = p.game_id WHERE g.server_id = $1",
        )
        .bind(access.server_id)
        .fetch_one(&mut *tx)
        .await?;
        if others + image.len() as i64 > ALL_PICTURES {
            return Err(Error::Conflict("There is no room for more pictures. Remove one first."));
        }
        sqlx::query(
            "INSERT INTO shelf_pictures (id, game_id, added_by, image) VALUES ($1, $2, $3, $4)",
        )
        .bind(Uuid::now_v7())
        .bind(id)
        .bind(caller.user_id)
        .bind(image)
        .execute(&mut *tx)
        .await?;
    }
    if image.is_some() || removed.rows_affected() > 0 {
        sqlx::query("UPDATE shelf_games SET revision = gen_random_uuid() WHERE id = $1")
            .bind(id)
            .execute(&mut *tx)
            .await?;
        let entry = Entry::new("shelf_game_updated").detail("game", game.name);
        entry.detail("picture", true).add(&mut tx, &access).await?;
        change.tell(&mut tx, access.server_id).await?;
    }
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok(Json(page))
}

/// Only for people who see its game.
pub async fn picture(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    let game_id: Uuid = sqlx::query_scalar("SELECT game_id FROM shelf_pictures WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    find(&mut db, game_id, caller).await?;
    let image: Vec<u8> = sqlx::query_scalar("SELECT image FROM shelf_pictures WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    let mut response = image.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}
