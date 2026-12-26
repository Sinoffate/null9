use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    channels::{self, Channel, Group},
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path},
    permissions::Permissions,
    roles::{self, Role},
    text,
};

type State = axum::extract::State<App>;

#[derive(Serialize, sqlx::FromRow)]
pub struct Server {
    id: Uuid,
    name: String,
    owner_id: Uuid,
    /// The newest event at the time of reading. Live updates continue from here.
    seq: i64,
}

#[derive(Serialize)]
pub struct Details {
    #[serde(flatten)]
    server: Server,
    /// What the caller may do in the server as a whole.
    permissions: Permissions,
    roles: Vec<Role>,
    groups: Vec<Group>,
    /// Only the channels the caller can see.
    channels: Vec<Channel>,
}

#[derive(Deserialize)]
pub struct Name {
    name: String,
}

#[derive(Deserialize)]
pub struct NewOwner {
    user_id: Uuid,
}

pub async fn list(app: State, caller: Caller) -> Result<Json<Vec<Server>>> {
    let servers = sqlx::query_as(
        "SELECT s.id, s.name, s.owner_id, s.last_event AS seq
         FROM servers s JOIN members m ON m.server_id = s.id
         WHERE m.user_id = $1 ORDER BY m.joined_at, s.id",
    )
    .bind(caller.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(servers))
}

pub async fn create(
    app: State,
    caller: Caller,
    Json(body): Json<Name>,
) -> Result<(StatusCode, Json<Details>)> {
    let name = text::name("The server name", &body.name, 60)?;
    let mut tx = app.db.begin().await?;
    let is_admin: bool = sqlx::query_scalar("SELECT is_admin FROM users WHERE id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
    if !is_admin {
        return Err(Error::Forbidden("Only an administrator of this installation can do that."));
    }
    let id = Uuid::now_v7();
    sqlx::query("INSERT INTO servers (id, name, owner_id) VALUES ($1, $2, $3)")
        .bind(id)
        .bind(name)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    roles::insert(&mut tx, id, "everyone", 0, Permissions::DEFAULT).await?;
    let seq = events::emit(&mut tx, id, Event::MemberJoined(caller.user_id)).await?;
    sqlx::query("INSERT INTO members (server_id, user_id, joined_seq) VALUES ($1, $2, $3)")
        .bind(id)
        .bind(caller.user_id)
        .bind(seq)
        .execute(&mut *tx)
        .await?;
    events::wake_user(&mut tx, caller.user_id).await?;
    channels::insert_first(&mut tx, id).await?;
    tx.commit().await?;
    let details = details(&app, caller.user_id, id).await?;
    Ok((StatusCode::CREATED, Json(details)))
}

pub async fn get(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Details>> {
    details(&app, caller.user_id, id).await.map(Json)
}

async fn details(app: &App, user_id: Uuid, id: Uuid) -> Result<Details> {
    let mut db = app.db.acquire().await?;
    // Read the event number first: anything that changes while the rest loads is
    // then delivered again as a live update instead of being missed.
    let server: Server = sqlx::query_as(
        "SELECT s.id, s.name, s.owner_id, s.last_event AS seq
         FROM servers s JOIN members m ON m.server_id = s.id
         WHERE s.id = $1 AND m.user_id = $2",
    )
    .bind(id)
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    let access = Access::load(&mut db, id, user_id).await?;
    let channels = channels::visible(&mut db, &access).await?;
    let groups = channels::groups(&mut db, &access, &channels).await?;
    let roles = roles::all(&mut db, id).await?;
    Ok(Details { server, permissions: access.server, roles, groups, channels })
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Name>,
) -> Result<StatusCode> {
    let name = text::name("The server name", &body.name, 60)?;
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    let access = Access::load(&mut tx, id, caller.user_id).await?;
    access.require(Permissions::MANAGE_SERVER)?;
    sqlx::query("UPDATE servers SET name = $2 WHERE id = $1")
        .bind(id)
        .bind(name)
        .execute(&mut *tx)
        .await?;
    events::emit(&mut tx, id, Event::ServerUpdated).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    require_owner(&Access::load(&mut tx, id, caller.user_id).await?)?;
    sqlx::query("DELETE FROM servers WHERE id = $1").bind(id).execute(&mut *tx).await?;
    events::wake_server(&mut tx, id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn change_owner(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<NewOwner>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    require_owner(&Access::load(&mut tx, id, caller.user_id).await?)?;
    Access::load(&mut tx, id, body.user_id).await?;
    sqlx::query("UPDATE servers SET owner_id = $2 WHERE id = $1")
        .bind(id)
        .bind(body.user_id)
        .execute(&mut *tx)
        .await?;
    events::emit(&mut tx, id, Event::ServerUpdated).await?;
    events::emit(&mut tx, id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

fn require_owner(access: &Access) -> Result<()> {
    if access.is_owner { Ok(()) } else { Err(Error::Forbidden("Only the owner can do that.")) }
}
