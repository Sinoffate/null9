//! Roles that someone holds in one channel or group only. There they count after the overrides
//! for roles and before the exception for the person, and give only what can be set for a
//! channel. `access` works that out.
//!
//! A channel that follows its group also uses the roles held in the group. So does a group that
//! follows the group around it, and then also the channels that follow it.

use std::collections::HashMap;

use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde::Serialize;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{Access, require_grantable},
    auth::Caller,
    channels,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Query},
    log::Entry,
    overrides::{self, Override, Place},
    permissions::Permissions,
    previews::{self, RoleTrial},
    role_givers,
    roles::{self, Role},
};

type State = axum::extract::State<App>;

const PER_PLACE: i64 = 100;

/// A role that someone holds in a place, with what it says there.
#[derive(Clone, sqlx::FromRow)]
pub struct HeldHere {
    pub user_id: Uuid,
    pub role_id: Uuid,
    pub permissions: Permissions,
    pub always: Permissions,
    pub never: Permissions,
}

/// Everything that is set in one place.
pub struct Settings {
    pub overrides: Vec<Override>,
    pub roles: Vec<HeldHere>,
}

impl Settings {
    /// What a channel uses: its own, and that of the groups it follows.
    pub async fn of_channel(db: &mut PgConnection, channel_id: Uuid) -> Result<Self> {
        let overrides = overrides::in_force(db, channel_id).await?;
        Ok(Self { overrides, roles: in_force(db, channel_id).await? })
    }

    /// The same for a group.
    pub async fn of_group(db: &mut PgConnection, group_id: Uuid) -> Result<Self> {
        let overrides = overrides::in_force_in_group(db, group_id).await?;
        Ok(Self { overrides, roles: in_force_in_group(db, group_id).await? })
    }
}

/// Those that count in a channel, each once.
async fn in_force(db: &mut PgConnection, channel_id: Uuid) -> Result<Vec<HeldHere>> {
    let held = sqlx::query_as(
        "SELECT DISTINCT p.user_id, p.role_id, r.permissions, r.always, r.never
         FROM place_roles p JOIN roles r ON r.id = p.role_id
         WHERE p.channel_id = $1
             OR p.group_id IN (
                 SELECT unnest(ARRAY[g.id, CASE WHEN g.follows_parent THEN g.parent_id END])
                 FROM channels c JOIN channel_groups g ON g.id = c.group_id
                 WHERE c.id = $1 AND c.follows_group)",
    )
    .bind(channel_id)
    .fetch_all(db)
    .await?;
    Ok(held)
}

/// Those that count in a group itself, each once.
async fn in_force_in_group(db: &mut PgConnection, group_id: Uuid) -> Result<Vec<HeldHere>> {
    let held = sqlx::query_as(
        "SELECT DISTINCT p.user_id, p.role_id, r.permissions, r.always, r.never
         FROM place_roles p JOIN roles r ON r.id = p.role_id
         WHERE p.group_id = $1
             OR p.group_id = (SELECT parent_id FROM channel_groups WHERE id = $1 AND follows_parent)",
    )
    .bind(group_id)
    .fetch_all(db)
    .await?;
    Ok(held)
}

/// One role that someone holds in one channel or group.
#[derive(Serialize, sqlx::FromRow)]
pub struct Listed {
    #[serde(skip_serializing_if = "Option::is_none")]
    channel_id: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    group_id: Option<Uuid>,
    user_id: Uuid,
    role_id: Uuid,
}

/// Those in the places that the caller sees. Like the roles in the whole server, they are no
/// secret there.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Listed>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let visible = access.visible_channels(&mut db).await?;
    let followed: Vec<Uuid> = sqlx::query_scalar(
        "SELECT g.id FROM channels c JOIN channel_groups g ON g.id = c.group_id
         WHERE c.id = ANY($1) AND c.follows_group
         UNION
         SELECT g.parent_id FROM channels c JOIN channel_groups g ON g.id = c.group_id
         WHERE c.id = ANY($1) AND c.follows_group AND g.follows_parent",
    )
    .bind(&visible)
    .fetch_all(&mut *db)
    .await?;
    let mut listed: Vec<Listed> = sqlx::query_as(
        "SELECT channel_id, group_id, user_id, role_id FROM place_roles
         WHERE server_id = $1 ORDER BY channel_id, group_id, user_id, role_id",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    listed.retain(|held| match (held.channel_id, held.group_id) {
        (Some(id), _) => visible.contains(&id),
        (None, Some(id)) => followed.contains(&id) || access.can_view(id),
        (None, None) => false,
    });
    Ok(Json(listed))
}

pub async fn give_in_channel(
    app: State,
    caller: Caller,
    Path((channel_id, user_id, role_id)): Path<(Uuid, Uuid, Uuid)>,
    Query(trial): Query<RoleTrial>,
) -> Result<Response> {
    let server_id = channels::server_of(&app, channel_id).await?;
    let place = Place::Channel(channel_id);
    change(app, caller, server_id, place, (user_id, role_id), trial, true).await
}

pub async fn take_in_channel(
    app: State,
    caller: Caller,
    Path((channel_id, user_id, role_id)): Path<(Uuid, Uuid, Uuid)>,
    Query(trial): Query<RoleTrial>,
) -> Result<Response> {
    let server_id = channels::server_of(&app, channel_id).await?;
    let place = Place::Channel(channel_id);
    change(app, caller, server_id, place, (user_id, role_id), trial, false).await
}

type InGroup = Path<(Uuid, Uuid, Uuid, Uuid)>;

pub async fn give_in_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id, user_id, role_id)): InGroup,
    Query(trial): Query<RoleTrial>,
) -> Result<Response> {
    let place = Place::Group(group_id);
    change(app, caller, server_id, place, (user_id, role_id), trial, true).await
}

pub async fn take_in_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id, user_id, role_id)): InGroup,
    Query(trial): Query<RoleTrial>,
) -> Result<Response> {
    let place = Place::Group(group_id);
    change(app, caller, server_id, place, (user_id, role_id), trial, false).await
}

/// Gives or takes one role in one place, or says what that would do.
async fn change(
    app: State,
    caller: Caller,
    server_id: Uuid,
    place: Place,
    (user_id, role_id): (Uuid, Uuid),
    trial: RoleTrial,
    give: bool,
) -> Result<Response> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    place.require_in(&mut tx, server_id).await?;
    access.require_in(place.id(), Permissions::VIEW_CHANNEL)?;
    let role = roles::find(&mut tx, server_id, role_id).await?;
    if role.position == 0 {
        return invalid("Everyone already has that role.");
    }
    if access.require_in(place.id(), Permissions::GIVE_ROLES).is_err() {
        // Then they need to be named for it, and can still give only what they have here.
        role_givers::require_named(&access, &role, Some(place.id()), Some(user_id))?;
        if !give {
            access.require_above_member_in(&mut tx, place, user_id).await?;
        }
    }
    require_control(&access, place.id(), &role)?;
    let person = Access::load(&mut tx, server_id, user_id).await?;
    let before = HashMap::from([(user_id, person)]);
    let changed = if give {
        insert(&mut tx, server_id, place, user_id, role_id).await?
    } else {
        let (channel_id, group_id) = place.ids();
        sqlx::query(
            "DELETE FROM place_roles
             WHERE (channel_id = $1 OR group_id = $2) AND user_id = $3 AND role_id = $4",
        )
        .bind(channel_id)
        .bind(group_id)
        .bind(user_id)
        .bind(role_id)
        .execute(&mut *tx)
        .await?
        .rows_affected()
            > 0
    };
    if changed && (trial.dry_run || !access.limits.is_empty()) {
        let after = Access::find_all(&mut tx, server_id, &[user_id]).await?;
        access.require_nobody_lifted(&before, &after)?;
        if trial.dry_run {
            // Those that the caller sees without the change, so that trying one shows no others.
            let channels = access.visible_channels(&mut tx).await?;
            tx.rollback().await?;
            return Ok(
                Json(previews::role_effect(&before, &after, &channels, None, None)).into_response()
            );
        }
    }
    if trial.dry_run {
        tx.rollback().await?;
        return Ok(Json(previews::role_effect(&before, &before, &[], None, None)).into_response());
    }
    if changed {
        let action = if give { "role_given" } else { "role_taken" };
        let entry = Entry::new(action).place(place).role(role_id).person(user_id);
        entry.detail("name", &role.name).add(&mut tx, &access).await?;
        events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT.into_response())
}

/// Returns whether they did not have it yet.
async fn insert(
    db: &mut PgConnection,
    server_id: Uuid,
    place: Place,
    user_id: Uuid,
    role_id: Uuid,
) -> Result<bool> {
    let (channel_id, group_id) = place.ids();
    let done = sqlx::query(
        "INSERT INTO place_roles (server_id, channel_id, group_id, user_id, role_id)
         VALUES ($1, $2, $3, $4, $5) ON CONFLICT DO NOTHING",
    )
    .bind(server_id)
    .bind(channel_id)
    .bind(group_id)
    .bind(user_id)
    .bind(role_id)
    .execute(&mut *db)
    .await?;
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM place_roles WHERE channel_id = $1 OR group_id = $2",
    )
    .bind(channel_id)
    .bind(group_id)
    .fetch_one(db)
    .await?;
    if done.rows_affected() > 0 && count > PER_PLACE {
        return Err(Error::Conflict("Too many people have a role only here."));
    }
    Ok(done.rows_affected() > 0)
}

/// Checks that this person ranks above a role in a place, and has everything there that it
/// says something about.
fn require_control(access: &Access, place: Uuid, role: &Role) -> Result<()> {
    access.require_above_in(place, role.position)?;
    let says = (role.permissions | role.never) & Permissions::CHANNEL;
    require_grantable(access.grantable_in(place), says)?;
    access.require_always_in(place, role.always)
}

/// Whether someone holds a role in this place, or in a group that it follows, that never lets
/// them see it.
pub async fn hide(db: &mut PgConnection, place: Place) -> Result<bool> {
    let (channel_id, group_id) = place.ids();
    let hides = sqlx::query_scalar(
        "WITH around AS (
             SELECT group_id AS id FROM channels WHERE id = $1 AND follows_group
             UNION ALL SELECT $2)
         SELECT EXISTS (
             SELECT FROM place_roles p JOIN roles r ON r.id = p.role_id
             WHERE r.never & $3 <> 0 AND (p.channel_id = $1 OR p.group_id IN (
                 SELECT id FROM around
                 UNION ALL
                 SELECT g.parent_id FROM channel_groups g JOIN around a ON a.id = g.id
                 WHERE g.follows_parent)))",
    )
    .bind(channel_id)
    .bind(group_id)
    .bind(Permissions::VIEW_CHANNEL)
    .fetch_one(db)
    .await?;
    Ok(hides)
}

/// Checks that this person has `changed` in every place where someone holds the role only
/// there. Otherwise changing a role would open a channel that is closed to them.
pub async fn require_everywhere_held(
    db: &mut PgConnection,
    access: &Access,
    role_id: Uuid,
    changed: Permissions,
) -> Result<()> {
    let places: Vec<Uuid> = sqlx::query_scalar(
        "SELECT DISTINCT coalesce(channel_id, group_id) FROM place_roles WHERE role_id = $1",
    )
    .bind(role_id)
    .fetch_all(db)
    .await?;
    let changed = changed & Permissions::CHANNEL;
    places
        .into_iter()
        .try_for_each(|place| require_grantable(access.lasting_grantable(Some(place)), changed))
}

/// For a channel or group that begins to use the settings of a group: drops the roles held only
/// in `place`. The caller must be allowed to give or take each role that this comes down to.
pub async fn follow(
    db: &mut PgConnection,
    access: &Access,
    place: Place,
    group_id: Uuid,
) -> Result<()> {
    let old = match place {
        Place::Channel(id) => in_force(db, id).await?,
        Place::Group(id) => in_force_in_group(db, id).await?,
    };
    let new = in_force_in_group(db, group_id).await?;
    let lacks = |list: &[HeldHere], held: &HeldHere| {
        !list.iter().any(|h| (h.user_id, h.role_id) == (held.user_id, held.role_id))
    };
    let gone = old.iter().filter(|held| lacks(&new, held));
    for held in gone.chain(new.iter().filter(|held| lacks(&old, held))) {
        let role = roles::find(db, access.server_id, held.role_id).await?;
        access
            .require_in(place.id(), Permissions::GIVE_ROLES)
            .and_then(|()| require_control(access, place.id(), &role))
            .map_err(|error| match error {
                // Says which one it was, because following a group can change many at once.
                Error::Forbidden(message) => Error::Blocked {
                    message,
                    role_id: Some(held.role_id),
                    user_id: Some(held.user_id),
                },
                error => error,
            })?;
    }
    let (channel_id, group_id) = place.ids();
    sqlx::query("DELETE FROM place_roles WHERE channel_id = $1 OR group_id = $2")
        .bind(channel_id)
        .bind(group_id)
        .execute(db)
        .await?;
    Ok(())
}

/// Gives each of these channels that follows its group a copy of the roles held in the group.
/// Call it before they stop following, so that nothing changes for anyone.
pub async fn copy_from_group(db: &mut PgConnection, channels: &[Uuid]) -> Result<()> {
    sqlx::query(
        "INSERT INTO place_roles (server_id, channel_id, user_id, role_id)
         SELECT p.server_id, c.id, p.user_id, p.role_id
         FROM channels c JOIN channel_groups g ON g.id = c.group_id
         JOIN place_roles p
             ON p.group_id = g.id OR (g.follows_parent AND p.group_id = g.parent_id)
         WHERE c.id = ANY($1) AND c.follows_group ON CONFLICT DO NOTHING",
    )
    .bind(channels)
    .execute(db)
    .await?;
    Ok(())
}

/// The same for groups that follow the group around them.
pub async fn copy_from_parent(db: &mut PgConnection, groups: &[Uuid]) -> Result<()> {
    sqlx::query(
        "INSERT INTO place_roles (server_id, group_id, user_id, role_id)
         SELECT p.server_id, g.id, p.user_id, p.role_id
         FROM channel_groups g JOIN place_roles p ON p.group_id = g.parent_id
         WHERE g.id = ANY($1) AND g.follows_parent ON CONFLICT DO NOTHING",
    )
    .bind(groups)
    .execute(db)
    .await?;
    Ok(())
}

/// Gives whoever made a temporary channel the role that the server chose for that.
pub async fn give_to_maker(
    db: &mut PgConnection,
    server_id: Uuid,
    channel_id: Uuid,
    user_id: Uuid,
) -> Result<()> {
    let role: Option<(Uuid, String)> = sqlx::query_as(
        "SELECT r.id, r.name FROM servers s JOIN roles r ON r.id = s.temporary_role_id
         WHERE s.id = $1",
    )
    .bind(server_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((role_id, name)) = role else { return Ok(()) };
    let place = Place::Channel(channel_id);
    insert(db, server_id, place, user_id, role_id).await?;
    let entry = Entry::new("role_given").place(place).role(role_id).person(user_id);
    entry.detail("name", name).add_by(db, server_id, None).await?;
    events::emit(db, server_id, Event::AccessChanged).await?;
    Ok(())
}
