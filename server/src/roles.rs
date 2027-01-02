use std::collections::HashMap;

use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
};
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
    extract::{Json, Path, Query, present},
    log::Entry,
    permissions::{Permissions, Rules},
    place_roles,
    previews::{self, UpdateTrial},
    protection::{self, Protection, protection_columns, sorted},
    role_givers,
    role_limits::{Changes, Limits, limit_columns, require_settable},
    self_roles, text,
};

type State = axum::extract::State<App>;

/// The columns of a `Role`.
macro_rules! role_columns {
    () => {
        concat!(
            "id, name, position, permissions, always, never, own_only, givers, color, hidden_in_list, \
             self_pick, ",
            protection_columns!(),
            ", ",
            limit_columns!()
        )
    };
}

pub const ROLES_PER_SERVER: i32 = 100;

#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Role {
    pub id: Uuid,
    pub name: String,
    /// Higher roles can manage lower ones. 0 is the role every member has.
    pub position: i32,
    /// Everything it allows, also what it always allows.
    pub permissions: Permissions,
    /// What no channel can deny.
    pub always: Permissions,
    /// What its people may not do, whatever else allows it. Never in `permissions`.
    pub never: Permissions,
    /// Those of `permissions` that its people may not give to others.
    pub own_only: Permissions,
    /// The roles whose people may give this one.
    pub givers: Vec<Uuid>,
    /// Who may act on its people, where that is not everyone who ranks above.
    #[sqlx(flatten)]
    pub protection: Protection,
    pub color: Option<Color>,
    /// Whether the list of people has no group for it. Only for looks: everyone can still read it.
    pub hidden_in_list: bool,
    /// Whether people may give it to themselves on the welcome page. See `self_roles`.
    pub self_pick: bool,
    #[sqlx(flatten)]
    pub limits: Limits,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    #[serde(default)]
    permissions: Permissions,
    /// Whether the app knows the parts of the broad permissions. See `Rules::read_older_app`.
    #[serde(default)]
    knows_parts: bool,
    always: Option<Permissions>,
    never: Option<Permissions>,
    own_only: Option<Permissions>,
    color: Option<Color>,
    #[serde(default)]
    limits: Changes,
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
    always: Option<Permissions>,
    never: Option<Permissions>,
    /// What these were when the person started changing them.
    expected_always: Option<Permissions>,
    expected_never: Option<Permissions>,
    own_only: Option<Permissions>,
    expected_own_only: Option<Permissions>,
    givers: Option<Vec<Uuid>>,
    expected_givers: Option<Vec<Uuid>>,
    /// Only those to change.
    #[serde(default)]
    protection: protection::Changes,
    #[serde(default)]
    expected_protection: protection::Changes,
    position: Option<i32>,
    #[serde(default, deserialize_with = "present")]
    color: Option<Option<Color>>,
    hidden_in_list: Option<bool>,
    /// Only those to change.
    #[serde(default)]
    limits: Changes,
    /// What these limits were when the person started changing them.
    #[serde(default)]
    expected_limits: Changes,
}

/// What a role says about each permission. Always is part of what it allows, so that apps that
/// don't know it show it as allowed.
#[derive(Clone, Copy, Default)]
struct Says {
    allow: Permissions,
    always: Permissions,
    never: Permissions,
    own_only: Permissions,
}

impl Says {
    fn of(role: &Role) -> Self {
        Self {
            allow: role.permissions,
            always: role.always,
            never: role.never,
            own_only: role.own_only,
        }
    }

    /// The same with a new list for some of these. An app that does not know the others sends
    /// only what the role allows, so that beats what the role said before.
    fn change(
        self,
        allow: Option<Permissions>,
        always: Option<Permissions>,
        never: Option<Permissions>,
        own_only: Option<Permissions>,
    ) -> Result<Self> {
        let allow = allow.unwrap_or(self.allow);
        let always = always.unwrap_or(self.always & allow);
        let never = never.unwrap_or(self.never & !allow);
        let own_only = own_only.unwrap_or(self.own_only & allow);
        if !allow.contains(always) {
            return invalid("What a role always allows has to be in its permissions too.");
        }
        if !(allow & never).is_empty() {
            return invalid("A role cannot allow something and also say never.");
        }
        if !Permissions::CHANNEL.contains(always) {
            return invalid("Always is only for permissions that a channel can deny.");
        }
        if never.contains(Permissions::ADMINISTRATOR) {
            return invalid("Never does not count for administrators.");
        }
        if !allow.contains(own_only) {
            return invalid(
                "What people may not give to others has to be in the role's permissions.",
            );
        }
        if own_only.contains(Permissions::ADMINISTRATOR) {
            return invalid("Administrators can always give everything to others.");
        }
        Ok(Self { allow, always, never, own_only })
    }

    /// What its people may do more or less of.
    fn differs(self, new: Self) -> Permissions {
        (self.allow ^ new.allow) | (self.never ^ new.never)
    }

    /// Checks that this person may make the change to `new`.
    fn require_change(self, access: &Access, new: Self) -> Result<()> {
        require_grantable(access.grantable(), self.differs(new) | (self.own_only ^ new.own_only))?;
        if self.always != new.always && !access.server.contains(Permissions::ADMINISTRATOR) {
            return Err(Error::Forbidden(
                "Only administrators can change what a role always allows.",
            ));
        }
        Ok(())
    }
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
    let role = sqlx::query_as(concat!(
        "INSERT INTO roles (id, server_id, name, position, permissions, color)
         VALUES ($1, $2, $3, $4, $5, $6) RETURNING ",
        role_columns!(),
    ))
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
    let roles = sqlx::query_as(concat!(
        "SELECT ",
        role_columns!(),
        " FROM roles WHERE server_id = $1 ORDER BY position DESC",
    ))
    .bind(server_id)
    .fetch_all(db)
    .await?;
    Ok(roles)
}

async fn save_says(db: &mut PgConnection, role_id: Uuid, says: Says) -> Result<()> {
    sqlx::query(
        "UPDATE roles SET permissions = $2, always = $3, never = $4, own_only = $5 WHERE id = $1",
    )
    .bind(role_id)
    .bind(says.allow)
    .bind(says.always)
    .bind(says.never)
    .bind(says.own_only)
    .execute(db)
    .await?;
    Ok(())
}

/// None when it is empty, which the log leaves out.
fn some(permissions: Permissions) -> Option<Permissions> {
    (!permissions.is_empty()).then_some(permissions)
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
    let role = sqlx::query_as(concat!(
        "SELECT ",
        role_columns!(),
        " FROM roles WHERE server_id = $1 AND id = $2",
    ))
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
    let says = Says::default().change(Some(permissions), body.always, body.never, body.own_only)?;
    Says::default().require_change(&access, says)?;
    let limits = body.limits.change(Limits::NONE)?;
    let nothing = (Permissions::NONE, &Limits::NONE);
    require_settable(&access.limits, nothing, (permissions, &limits))?;
    let count = top_position(&mut tx, server_id).await?;
    if count >= ROLES_PER_SERVER {
        return Err(Error::Conflict("This server has too many roles."));
    }
    make_room(&mut tx, server_id, 1).await?;
    let mut role = insert(&mut tx, server_id, &name, 1, permissions, body.color).await?;
    (role.always, role.never, role.own_only) = (says.always, says.never, says.own_only);
    if !(says.always | says.never | says.own_only).is_empty() {
        save_says(&mut tx, role.id, says).await?;
    }
    role.limits = limits;
    if !limits.is_empty() {
        limits.save(&mut tx, role.id).await?;
    }
    created(&role).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(role)))
}

/// Leaves this many positions free just above "everyone".
pub async fn make_room(db: &mut PgConnection, server_id: Uuid, count: i32) -> Result<()> {
    sqlx::query("UPDATE roles SET position = position + $2 WHERE server_id = $1 AND position > 0")
        .bind(server_id)
        .bind(count)
        .execute(db)
        .await?;
    Ok(())
}

/// For the log.
pub fn created(role: &Role) -> Entry {
    let entry = Entry::new("role_created").role(role.id).detail("name", &role.name);
    let entry = entry.detail("permissions", role.permissions).detail_if("color", role.color);
    let entry = entry.detail_if("always", some(role.always)).detail_if("never", some(role.never));
    let entry = entry.detail_if("own_only", some(role.own_only));
    entry.detail_if("limits", role.limits.set())
}

/// Changes what every member may do, with the checks and the log of `update`.
pub async fn set_everyone(
    db: &mut PgConnection,
    access: &Access,
    permissions: Permissions,
) -> Result<()> {
    let id = everyone(db, access.server_id).await?;
    let old = find(db, access.server_id, id).await?;
    access.require_above(old.position)?;
    let says = Says::of(&old).change(Some(permissions), None, None, None)?;
    Says::of(&old).require_change(access, says)?;
    let limits = &old.limits;
    require_settable(&access.limits, (old.permissions, limits), (permissions, limits))?;
    let before = limited_holders(db, access, &old).await?;
    save_says(db, id, says).await?;
    access.require_nobody_lifted(&before, &again(db, access.server_id, &before).await?)?;
    Entry::new("role_updated")
        .role(id)
        .change("permissions", old.permissions, permissions)
        .change("always", old.always, says.always)
        .change("never", old.never, says.never)
        .change("own_only", old.own_only, says.own_only)
        .add_if_changed(db, access)
        .await
}

pub async fn update(
    app: State,
    caller: Caller,
    Path((server_id, role_id)): Path<(Uuid, Uuid)>,
    Query(mut trial): Query<UpdateTrial>,
    Json(body): Json<Update>,
) -> Result<Response> {
    let mut tx = app.db.begin().await?;
    let access = manage(&mut tx, server_id, caller).await?;
    let mut role = find(&mut tx, server_id, role_id).await?;
    access.require_above(role.position)?;
    let old = role.clone();
    let looking = trial.looking(&mut tx, &access).await?;

    // First, because the other checks compare with what the role allows now.
    if body.expected_permissions.is_some_and(|expected| expected != role.permissions) {
        return Err(Error::Conflict("Someone else changed what this role allows."));
    }
    if body.expected_always.is_some_and(|expected| expected != role.always)
        || body.expected_never.is_some_and(|expected| expected != role.never)
    {
        return Err(Error::Conflict(
            "Someone else changed what this role says about always or never.",
        ));
    }
    if body.expected_own_only.is_some_and(|expected| expected != role.own_only)
        || body.expected_givers.is_some_and(|expected| sorted(&expected) != role.givers)
        || !body.expected_protection.are(&role.protection)?
    {
        return Err(Error::Conflict(
            "Someone else changed who may give this role or its permissions, or who may act on its people.",
        ));
    }
    if !body.expected_limits.are(&role.limits)? {
        return Err(Error::Conflict("Someone else changed the limits of this role."));
    }
    if let Some(name) = body.name {
        role.name = text::name("The role name", &name, 40)?;
    }
    let allow = body.permissions.map(|sent| wanted(sent, body.knows_parts, role.permissions));
    let says = Says::of(&role).change(allow, body.always, body.never, body.own_only)?;
    let now = Says::of(&role);
    now.require_change(&access, says)?;
    place_roles::require_everywhere_held(&mut tx, &access, role_id, now.differs(says)).await?;
    (role.permissions, role.always, role.never) = (says.allow, says.always, says.never);
    role.own_only = says.own_only;
    if let Some(givers) = body.givers.map(|givers| sorted(&givers))
        && givers != role.givers
    {
        // Choosing who may give it takes the same as giving it.
        access.require(Permissions::GIVE_ROLES)?;
        require_control(&mut tx, &access, &old).await?;
        role_givers::check(&mut tx, server_id, &role, &givers).await?;
        self_roles::require_none(&mut tx, &givers).await?;
        role.givers = givers;
    }
    role.protection = body.protection.change(role.protection)?;
    old.protection.require_change(&access, &role.protection)?;
    let named = sorted(&body.protection.named().collect::<Vec<_>>());
    role_givers::require_roles(&mut tx, server_id, &named).await?;
    self_roles::require_none(&mut tx, &named).await?;
    role.limits = body.limits.change(role.limits)?;
    require_settable(
        &access.limits,
        (old.permissions, &old.limits),
        (role.permissions, &role.limits),
    )?;
    if let Some(color) = body.color {
        if color.is_some() && role.position == 0 {
            return invalid("The role that everyone has cannot have a color.");
        }
        role.color = color;
    }
    if let Some(hidden) = body.hidden_in_list {
        if hidden && role.position == 0 {
            return invalid("The role that everyone has is never a group in the list of people.");
        }
        role.hidden_in_list = hidden;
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
    self_roles::require_role(&mut tx, &old, &role).await?;
    let before = match trial.dry_run {
        true => holders(&mut tx, server_id, &role).await?,
        false => limited_holders(&mut tx, &access, &role).await?,
    };
    sqlx::query(
        "UPDATE roles SET name = $2, color = $3, hidden_in_list = $4, givers = $5 WHERE id = $1",
    )
    .bind(role_id)
    .bind(&role.name)
    .bind(role.color)
    .bind(role.hidden_in_list)
    .bind(&role.givers)
    .execute(&mut *tx)
    .await?;
    save_says(&mut tx, role_id, says).await?;
    if role.protection != old.protection {
        role.protection.save(&mut tx, role_id).await?;
    }
    role_givers::require_sound(&mut tx, server_id).await?;
    if role.limits != old.limits {
        role.limits.save(&mut tx, role_id).await?;
    }
    let after = again(&mut tx, server_id, &before).await?;
    access.require_nobody_lifted(&before, &after)?;
    if trial.dry_run {
        // Those that the caller sees without the change, so that trying one shows no others.
        let channels = access.visible_channels(&mut tx).await?;
        let others = previews::for_others(&mut tx, server_id, &old, &role).await?;
        let seen = previews::compare(&mut tx, looking).await?;
        tx.rollback().await?;
        let effect = previews::role_effect(&before, &after, &channels, Some(others), seen);
        return Ok(Json(effect).into_response());
    }
    // Their names, because nobody could look them up once those roles are gone.
    let roles = all(&mut tx, server_id).await?;
    let called = |id: Uuid| roles.iter().find(|r| r.id == id).map(|r| r.name.as_str());
    let names = |ids: &[Uuid]| ids.iter().map(|id| called(*id)).collect::<Vec<_>>();
    let (was, is) = (&old.protection, &role.protection);
    Entry::new("role_updated")
        .role(role_id)
        .change("name", &old.name, &role.name)
        .change("position", old.position, role.position)
        .change("permissions", old.permissions, role.permissions)
        .change("always", old.always, role.always)
        .change("never", old.never, role.never)
        .change("own_only", old.own_only, role.own_only)
        .change("givers", names(&old.givers), names(&role.givers))
        .change("protection", was.each(called), is.each(called))
        .change("color", old.color, role.color)
        .change("hidden_in_list", old.hidden_in_list, role.hidden_in_list)
        .change("limits", old.limits, role.limits)
        .add_if_changed(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(Json(role).into_response())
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
    let says = role.permissions | role.never;
    place_roles::require_everywhere_held(&mut tx, &access, role_id, says).await?;
    let (people, held_in_places): (i64, i64) = sqlx::query_as(
        "SELECT (SELECT count(*) FROM member_roles WHERE role_id = $1),
             (SELECT count(*) FROM place_roles WHERE role_id = $1)",
    )
    .bind(role_id)
    .fetch_one(&mut *tx)
    .await?;
    let before = limited_holders(&mut tx, &access, &role).await?;
    role_givers::forget(&mut tx, server_id, role_id).await?;
    sqlx::query("DELETE FROM roles WHERE id = $1").bind(role_id).execute(&mut *tx).await?;
    access.require_nobody_lifted(&before, &again(&mut tx, server_id, &before).await?)?;
    sqlx::query("UPDATE roles SET position = position - 1 WHERE server_id = $1 AND position > $2")
        .bind(server_id)
        .bind(role.position)
        .execute(&mut *tx)
        .await?;
    Entry::new("role_deleted")
        .role(role_id)
        .detail("name", &role.name)
        .detail("permissions", role.permissions)
        .detail_if("always", some(role.always))
        .detail_if("never", some(role.never))
        .detail_if("own_only", some(role.own_only))
        .detail("position", role.position)
        .detail("people", people)
        .detail_if("held_in_places", (held_in_places > 0).then_some(held_in_places))
        .detail_if("color", role.color)
        .detail_if("limits", role.limits.set())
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
    let role = require_handing_out(&mut tx, &access, role_id, Some(user_id)).await?;
    let before = HashMap::from([(user_id, Access::load(&mut tx, server_id, user_id).await?)]);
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
        if !access.limits.is_empty() {
            access.require_nobody_lifted(&before, &again(&mut tx, server_id, &before).await?)?;
        }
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
    let role = find(&mut tx, server_id, role_id).await?;
    if let Err(refused) = require_control_to_give(&mut tx, &access, &role).await {
        role_givers::require_named(&access, &role, None, Some(user_id)).map_err(|_| refused)?;
        access.require_above_member(&mut tx, user_id).await?;
    }
    let before = if access.limits.is_empty() {
        HashMap::new()
    } else {
        Access::find_all(&mut tx, server_id, &[user_id]).await?
    };
    let changed = sqlx::query(
        "DELETE FROM member_roles WHERE server_id = $1 AND user_id = $2 AND role_id = $3",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(role_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        access.require_nobody_lifted(&before, &again(&mut tx, server_id, &before).await?)?;
        let entry = Entry::new("role_taken").role(role_id).person(user_id);
        entry.detail("name", &role.name).add(&mut tx, &access).await?;
    }
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Finds a role and checks that this person may give it to others, without being named for it.
pub async fn require_giving(db: &mut PgConnection, access: &Access, role_id: Uuid) -> Result<Role> {
    let role = find(db, access.server_id, role_id).await?;
    if role.position == 0 {
        return invalid("Everyone already has that role.");
    }
    require_control_to_give(db, access, &role).await?;
    role_givers::require_passing_on(db, access, role_id).await?;
    Ok(role)
}

/// The same, or that they are named as someone who may hand it out. With an invite, nobody
/// knows yet who will get it.
pub async fn require_handing_out(
    db: &mut PgConnection,
    access: &Access,
    role_id: Uuid,
    person: Option<Uuid>,
) -> Result<Role> {
    match require_giving(db, access, role_id).await {
        Err(refused @ (Error::Forbidden(_) | Error::Blocked { .. })) => {
            let role = find(db, access.server_id, role_id).await?;
            role_givers::require_named(access, &role, None, person).map_err(|_| refused)?;
            Ok(role)
        }
        done => done,
    }
}

async fn require_control_to_give(
    db: &mut PgConnection,
    access: &Access,
    role: &Role,
) -> Result<()> {
    access.require(Permissions::GIVE_ROLES)?;
    require_control(db, access, role).await
}

#[derive(Serialize)]
pub struct ReadyMade {
    name: &'static str,
    permissions: Permissions,
}

/// Roles an app can offer as a starting point. Adding one is an ordinary `create`.
pub async fn ready_made(_caller: Caller) -> Json<[ReadyMade; 4]> {
    Json([
        ReadyMade { name: "Moderator", permissions: Permissions::MODERATOR },
        ReadyMade { name: "Channel Admin", permissions: Permissions::CHANNEL_ADMIN },
        ReadyMade { name: "Operator", permissions: Permissions::OPERATOR },
        ReadyMade { name: "Voice", permissions: Permissions::VOICE },
    ])
}

/// Whether this person could give the role to someone now, with an invite.
pub async fn can_give(db: &mut PgConnection, access: &Access, role: &Role) -> Result<bool> {
    let handing_out = require_handing_out(db, access, role.id, None).await;
    for_newcomers(db, access, handing_out).await
}

/// The same without being named for it. Someone who is can't give themselves the role.
pub async fn can_give_to_all(db: &mut PgConnection, access: &Access, role: &Role) -> Result<bool> {
    let giving = require_giving(db, access, role.id).await;
    for_newcomers(db, access, giving).await
}

async fn for_newcomers(db: &mut PgConnection, access: &Access, role: Result<Role>) -> Result<bool> {
    let allowed = match role {
        Ok(role) => require_for_newcomers(db, access, &role).await,
        Err(refused) => Err(refused),
    };
    match allowed {
        Ok(()) => Ok(true),
        Err(Error::Forbidden(_) | Error::Blocked { .. } | Error::NotFound) => Ok(false),
        Err(error) => Err(error),
    }
}

/// Checks that a role would let a new member do no more than the limits of this person allow
/// them, for one that an invite gives.
pub async fn require_for_newcomers(
    db: &mut PgConnection,
    access: &Access,
    role: &Role,
) -> Result<()> {
    if access.limits.is_empty() {
        return Ok(());
    }
    let everyone = everyone(db, access.server_id).await?;
    let mut newcomer = async |role_id| -> Result<HashMap<Uuid, Access>> {
        Ok(HashMap::from([(
            Uuid::nil(),
            Access::of_roles(db, access.server_id, &[role_id]).await?,
        )]))
    };
    access.require_nobody_lifted(&newcomer(everyone).await?, &newcomer(role.id).await?)
}

/// Everyone who has this role, also in one place only, as they are now.
async fn holders(
    db: &mut PgConnection,
    server_id: Uuid,
    role: &Role,
) -> Result<HashMap<Uuid, Access>> {
    let query = if role.position == 0 {
        "SELECT user_id FROM members WHERE server_id = $1 AND $2::uuid IS NOT NULL"
    } else {
        "SELECT user_id FROM member_roles WHERE server_id = $1 AND role_id = $2
         UNION SELECT user_id FROM place_roles WHERE server_id = $1 AND role_id = $2"
    };
    let people: Vec<Uuid> =
        sqlx::query_scalar(query).bind(server_id).bind(role.id).fetch_all(&mut *db).await?;
    Access::find_all(db, server_id, &people).await
}

/// The same when a change could lift one of them above the limits of whoever makes it.
/// Someone without limits can do that to nobody.
async fn limited_holders(
    db: &mut PgConnection,
    access: &Access,
    role: &Role,
) -> Result<HashMap<Uuid, Access>> {
    if access.limits.is_empty() {
        return Ok(HashMap::new());
    }
    holders(db, access.server_id, role).await
}

/// The same people after a change.
async fn again(
    db: &mut PgConnection,
    server_id: Uuid,
    before: &HashMap<Uuid, Access>,
) -> Result<HashMap<Uuid, Access>> {
    if before.is_empty() {
        return Ok(HashMap::new());
    }
    let people: Vec<Uuid> = before.keys().copied().collect();
    Access::find_all(db, server_id, &people).await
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
pub async fn require_control(db: &mut PgConnection, access: &Access, role: &Role) -> Result<()> {
    access.require_above(role.position)?;
    require_grantable(access.grantable(), role.permissions | role.never)?;
    access.require_always(role.always)?;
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
            (Some(id), _) => access.grantable_in(id),
            (None, Some(id)) => access.grantable_in_group(id),
            (None, None) => Permissions::NONE,
        };
        require_grantable(held, allow | deny)?;
    }
    Ok(())
}

pub async fn top_position(db: &mut PgConnection, server_id: Uuid) -> Result<i32> {
    let top = sqlx::query_scalar("SELECT max(position) FROM roles WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    Ok(top)
}
