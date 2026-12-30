use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{Access, require_grantable},
    auth::Caller,
    color::Color,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, present},
    log::Entry,
    permissions::{Permissions, Rules},
    text,
};

type State = axum::extract::State<App>;

const ROLES_PER_SERVER: i32 = 100;

#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Role {
    pub id: Uuid,
    pub name: String,
    /// Higher roles can manage lower ones. 0 is the role every member has.
    pub position: i32,
    pub permissions: Permissions,
    pub color: Option<Color>,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    #[serde(default)]
    permissions: Permissions,
    /// Whether the app knows the parts of the broad permissions. See `Rules::read_older_app`.
    #[serde(default)]
    knows_parts: bool,
    color: Option<Color>,
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    permissions: Option<Permissions>,
    /// As in `Create`.
    #[serde(default)]
    knows_parts: bool,
    /// What the role allowed when the person started changing it.
    expected_permissions: Option<Permissions>,
    position: Option<i32>,
    #[serde(default, deserialize_with = "present")]
    color: Option<Option<Color>>,
}

/// What a role should allow, from what the app sent and what the role allows now.
fn wanted(sent: Permissions, knows_parts: bool, now: Permissions) -> Permissions {
    if knows_parts {
        return sent;
    }
    let rules = |allow| Rules { allow, deny: Permissions::NONE };
    rules(sent).read_older_app(rules(now), Permissions::ALL).allow
}

pub async fn insert(
    db: &mut PgConnection,
    server_id: Uuid,
    name: &str,
    position: i32,
    permissions: Permissions,
    color: Option<Color>,
) -> Result<Role> {
    let role = sqlx::query_as(
        "INSERT INTO roles (id, server_id, name, position, permissions, color)
         VALUES ($1, $2, $3, $4, $5, $6) RETURNING id, name, position, permissions, color",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(name)
    .bind(position)
    .bind(permissions)
    .bind(color)
    .fetch_one(db)
    .await?;
    Ok(role)
}

pub async fn all(db: &mut PgConnection, server_id: Uuid) -> Result<Vec<Role>> {
    let roles = sqlx::query_as(
        "SELECT id, name, position, permissions, color FROM roles WHERE server_id = $1
         ORDER BY position DESC",
    )
    .bind(server_id)
    .fetch_all(db)
    .await?;
    Ok(roles)
}

/// The id of the role that every member has.
pub async fn everyone(db: &mut PgConnection, server_id: Uuid) -> Result<Uuid> {
    let id = sqlx::query_scalar("SELECT id FROM roles WHERE server_id = $1 AND position = 0")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    Ok(id)
}

/// Fails with `NotFound` when the role belongs to another server.
pub async fn find(db: &mut PgConnection, server_id: Uuid, role_id: Uuid) -> Result<Role> {
    let role = sqlx::query_as(
        "SELECT id, name, position, permissions, color FROM roles WHERE server_id = $1 AND id = $2",
    )
    .bind(server_id)
    .bind(role_id)
    .fetch_one(db)
    .await?;
    Ok(role)
}

/// Adds a role just above "everyone", below all the others.
pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Role>)> {
    let name = text::name("The role name", &body.name, 40)?;
    let mut tx = app.db.begin().await?;
    let access = manage(&mut tx, server_id, caller).await?;
    access.require_above(0)?;
    let permissions = wanted(body.permissions, body.knows_parts, Permissions::NONE);
    require_grantable(access.server, permissions)?;
    let count = top_position(&mut tx, server_id).await?;
    if count >= ROLES_PER_SERVER {
        return Err(Error::Conflict("This server has too many roles."));
    }
    sqlx::query("UPDATE roles SET position = position + 1 WHERE server_id = $1 AND position > 0")
        .bind(server_id)
        .execute(&mut *tx)
        .await?;
    let role = insert(&mut tx, server_id, &name, 1, permissions, body.color).await?;
    let entry = Entry::new("role_created").role(role.id).detail("name", &role.name);
    let entry = entry.detail("permissions", role.permissions).detail_if("color", role.color);
    entry.add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(role)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path((server_id, role_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Update>,
) -> Result<Json<Role>> {
    let mut tx = app.db.begin().await?;
    let access = manage(&mut tx, server_id, caller).await?;
    let mut role = find(&mut tx, server_id, role_id).await?;
    access.require_above(role.position)?;
    let old = role.clone();

    // First, because the other checks compare with what the role allows now.
    if body.expected_permissions.is_some_and(|expected| expected != role.permissions) {
        return Err(Error::Conflict("Someone else changed what this role allows."));
    }
    if let Some(name) = body.name {
        role.name = text::name("The role name", &name, 40)?;
    }
    if let Some(sent) = body.permissions {
        let permissions = wanted(sent, body.knows_parts, role.permissions);
        require_grantable(access.server, role.permissions ^ permissions)?;
        role.permissions = permissions;
    }
    if let Some(color) = body.color {
        if color.is_some() && role.position == 0 {
            return invalid("The role that everyone has cannot have a color.");
        }
        role.color = color;
    }
    if let Some(position) = body.position.filter(|p| *p != role.position) {
        if role.position == 0 {
            return invalid("The role that everyone has cannot be moved.");
        }
        if !(1..=top_position(&mut tx, server_id).await?).contains(&position) {
            return invalid("There is no such role position.");
        }
        access.require_above(position)?;
        // Close the gap the role leaves, and open one where it goes.
        sqlx::query(
            "UPDATE roles SET position = CASE
                 WHEN id = $2 THEN $4
                 WHEN $3 < $4 THEN position - 1
                 ELSE position + 1 END
             WHERE server_id = $1 AND position BETWEEN least($3, $4) AND greatest($3, $4)",
        )
        .bind(server_id)
        .bind(role_id)
        .bind(role.position)
        .bind(position)
        .execute(&mut *tx)
        .await?;
        role.position = position;
    }
    sqlx::query("UPDATE roles SET name = $2, permissions = $3, color = $4 WHERE id = $1")
        .bind(role_id)
        .bind(&role.name)
        .bind(role.permissions)
        .bind(role.color)
        .execute(&mut *tx)
        .await?;
    Entry::new("role_updated")
        .role(role_id)
        .change("name", &old.name, &role.name)
        .change("position", old.position, role.position)
        .change("permissions", old.permissions, role.permissions)
        .change("color", old.color, role.color)
        .add_if_changed(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(Json(role))
}

pub async fn delete(
    app: State,
    caller: Caller,
    Path((server_id, role_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = manage(&mut tx, server_id, caller).await?;
    let role = find(&mut tx, server_id, role_id).await?;
    if role.position == 0 {
        return invalid("The role that everyone has cannot be deleted.");
    }
    require_control(&mut tx, &access, &role).await?;
    let people: i64 = sqlx::query_scalar("SELECT count(*) FROM member_roles WHERE role_id = $1")
        .bind(role_id)
        .fetch_one(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM roles WHERE id = $1").bind(role_id).execute(&mut *tx).await?;
    sqlx::query("UPDATE roles SET position = position - 1 WHERE server_id = $1 AND position > $2")
        .bind(server_id)
        .bind(role.position)
        .execute(&mut *tx)
        .await?;
    Entry::new("role_deleted")
        .role(role_id)
        .detail("name", &role.name)
        .detail("permissions", role.permissions)
        .detail("position", role.position)
        .detail("people", people)
        .detail_if("color", role.color)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn give(
    app: State,
    caller: Caller,
    Path((server_id, user_id, role_id)): Path<(Uuid, Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    let role = require_giving(&mut tx, &access, role_id).await?;
    Access::load(&mut tx, server_id, user_id).await?;
    let changed = sqlx::query(
        "INSERT INTO member_roles (server_id, user_id, role_id) VALUES ($1, $2, $3)
         ON CONFLICT DO NOTHING",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(role_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        let entry = Entry::new("role_given").role(role_id).person(user_id);
        entry.detail("name", &role.name).add(&mut tx, &access).await?;
    }
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn take(
    app: State,
    caller: Caller,
    Path((server_id, user_id, role_id)): Path<(Uuid, Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::GIVE_ROLES)?;
    let role = find(&mut tx, server_id, role_id).await?;
    require_control(&mut tx, &access, &role).await?;
    let changed = sqlx::query(
        "DELETE FROM member_roles WHERE server_id = $1 AND user_id = $2 AND role_id = $3",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(role_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        let entry = Entry::new("role_taken").role(role_id).person(user_id);
        entry.detail("name", &role.name).add(&mut tx, &access).await?;
    }
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Finds a role and checks that this person may give it to others.
pub async fn require_giving(db: &mut PgConnection, access: &Access, role_id: Uuid) -> Result<Role> {
    access.require(Permissions::GIVE_ROLES)?;
    let role = find(db, access.server_id, role_id).await?;
    if role.position == 0 {
        return invalid("Everyone already has that role.");
    }
    require_control(db, access, &role).await?;
    Ok(role)
}

#[derive(Serialize)]
pub struct ReadyMade {
    name: &'static str,
    permissions: Permissions,
}

/// Roles an app can offer as a starting point. Adding one is an ordinary `create`.
pub async fn ready_made(_caller: Caller) -> Json<[ReadyMade; 1]> {
    Json([ReadyMade { name: "Moderator", permissions: Permissions::MODERATOR }])
}

/// Whether this person could give the role to someone now.
pub async fn can_give(db: &mut PgConnection, access: &Access, role: &Role) -> Result<bool> {
    if !access.server.contains(Permissions::GIVE_ROLES) {
        return Ok(false);
    }
    match require_control(db, access, role).await {
        Ok(()) => Ok(true),
        Err(Error::Forbidden(_) | Error::Blocked { .. } | Error::NotFound) => Ok(false),
        Err(error) => Err(error),
    }
}

/// Gives a new member the role that their invite carries, if whoever made the invite
/// could still give it. `maker` is empty when their account is gone.
pub async fn give_by_invite(
    db: &mut PgConnection,
    server_id: Uuid,
    maker: Option<&Access>,
    role_id: Uuid,
    user_id: Uuid,
    invite_id: Uuid,
) -> Result<()> {
    let role = find(db, server_id, role_id).await?;
    let entry = |action| {
        let entry = Entry::new(action).role(role_id).person(user_id).detail("name", &role.name);
        entry.detail("invite_id", invite_id)
    };
    let giver = match maker {
        Some(maker) if can_give(db, maker, &role).await? => maker,
        _ => return entry("role_withheld").add_by(db, server_id, None).await,
    };
    sqlx::query("INSERT INTO member_roles (server_id, user_id, role_id) VALUES ($1, $2, $3)")
        .bind(server_id)
        .bind(user_id)
        .bind(role_id)
        .execute(&mut *db)
        .await?;
    entry("role_given").add(db, giver).await?;
    events::emit(db, server_id, Event::AccessChanged).await?;
    Ok(())
}

/// Locks the server and checks that the caller may change roles in it.
async fn manage(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Access> {
    events::lock_server(db, server_id).await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_ROLES)?;
    Ok(access)
}

/// Checks that the caller may give, take or delete this role. Doing so changes what
/// people can do in every channel and group where the role has overrides, so the caller
/// must hold those permissions there as well. Otherwise a role that opens a private
/// channel, or one that restricts the caller, would be a way around the rules.
async fn require_control(db: &mut PgConnection, access: &Access, role: &Role) -> Result<()> {
    access.require_above(role.position)?;
    require_grantable(access.server, role.permissions)?;
    let overrides: Vec<(Option<Uuid>, Option<Uuid>, Permissions, Permissions)> = sqlx::query_as(
        "SELECT channel_id, group_id, allow, deny FROM overrides
         WHERE server_id = $1 AND role_id = $2",
    )
    .bind(access.server_id)
    .bind(role.id)
    .fetch_all(db)
    .await?;
    for (channel_id, group_id, allow, deny) in overrides {
        let held = match (channel_id, group_id) {
            (Some(id), _) => access.channel(id),
            (None, Some(id)) => access.group(id),
            (None, None) => Permissions::NONE,
        };
        require_grantable(held, allow | deny)?;
    }
    Ok(())
}

async fn top_position(db: &mut PgConnection, server_id: Uuid) -> Result<i32> {
    let top = sqlx::query_scalar("SELECT max(position) FROM roles WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    Ok(top)
}
