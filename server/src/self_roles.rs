//! Roles that people give themselves on the welcome page.
//!
//! Someone who may give a role by hand can mark it for this. A marked role lets people take
//! part and nothing more, so that picking one gives no power over others, and dropping one
//! lifts nothing. This is checked when a role is marked, whenever a marked role or one of its
//! overrides changes, and again when someone picks it. A marked role also gives no rank, or it
//! would protect people from moderators below it.

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    overrides,
    permissions::{Permissions, Rules},
    protection::Protection,
    roles::{self, Role},
    text, welcome,
};

type State = axum::extract::State<App>;

/// All that a marked role may allow. A new permission stays out unless it is added here.
const TAKING_PART: Permissions = Permissions::VIEW_CHANNEL
    .and(Permissions::SEND_MESSAGES)
    .and(Permissions::ADD_REACTIONS)
    .and(Permissions::ATTACH_FILES)
    .and(Permissions::CONNECT)
    .and(Permissions::SPEAK)
    .and(Permissions::USE_CAMERA)
    .and(Permissions::SHARE_SCREEN)
    .and(Permissions::SHARE_SOUND);

const REFUSED: Error = Error::Forbidden(
    "People can give themselves this role, so it can only let them take part. Take it off the \
     welcome page first.",
);

/// More than there can be roles.
const MOST: usize = 100;

/// Why a role can't be marked. Empty when it can.
#[derive(Default, PartialEq, Serialize)]
struct Faults {
    /// What it allows, in itself or in some channel or group, beyond taking part.
    permissions: Permissions,
    /// Whether it denies something somewhere, or says never.
    denies: bool,
    /// Whether it always allows something. That would beat the exception for a person, which
    /// is what keeps someone out who can pick the role again.
    always: bool,
    /// Whether it keeps its people from giving something to others.
    own_only: bool,
    /// Whether it has limits.
    limits: bool,
    /// Whether it says who may act on its people.
    protects: bool,
    /// Whether another role names it, as one whose people may hand that role out or act on
    /// people who are protected.
    named: bool,
}

impl Faults {
    async fn of(db: &mut PgConnection, role: &Role) -> Result<Self> {
        let (allow, deny): (Permissions, Permissions) = sqlx::query_as(
            "SELECT coalesce(bit_or(allow), 0), coalesce(bit_or(deny), 0) FROM overrides
             WHERE role_id = $1",
        )
        .bind(role.id)
        .fetch_one(&mut *db)
        .await?;
        let named = sqlx::query_scalar(
            "SELECT EXISTS (SELECT FROM roles
                 WHERE server_id = (SELECT server_id FROM roles WHERE id = $1) AND $1 = ANY(givers || protect_remove || protect_time_out || protect_mute
                     || protect_move || protect_whisper))",
        )
        .bind(role.id)
        .fetch_one(db)
        .await?;
        Ok(Self {
            permissions: (role.permissions | allow) & !TAKING_PART,
            denies: !(deny | role.never).is_empty(),
            always: !role.always.is_empty(),
            own_only: !role.own_only.is_empty(),
            limits: !role.limits.is_empty(),
            protects: role.protection != Protection::default(),
            named,
        })
    }

    fn is_none(&self) -> bool {
        *self == Self::default()
    }
}

/// Checks a role that is about to change from `old` to `new`.
pub async fn require_role(db: &mut PgConnection, old: &Role, new: &Role) -> Result<()> {
    let is_fine =
        !old.self_pick || old.position == new.position && Faults::of(db, new).await?.is_none();
    if is_fine { Ok(()) } else { Err(REFUSED) }
}

/// Checks what a channel or group is about to say about a role.
pub async fn require_override(
    db: &mut PgConnection,
    server_id: Uuid,
    role_id: Uuid,
    new: Rules,
) -> Result<()> {
    let is_fine = TAKING_PART.contains(new.allow) && new.deny.is_empty();
    if is_fine || !roles::find(db, server_id, role_id).await?.self_pick {
        Ok(())
    } else {
        Err(REFUSED)
    }
}

/// Checks roles that another one is about to name, as those whose people may hand it out or
/// act on its people.
pub async fn require_none(db: &mut PgConnection, role_ids: &[Uuid]) -> Result<()> {
    let any: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT FROM roles WHERE id = ANY($1) AND self_pick)")
            .bind(role_ids)
            .fetch_one(db)
            .await?;
    if any {
        return Err(Error::Forbidden(
            "People can give themselves one of those roles, so it cannot be chosen here.",
        ));
    }
    Ok(())
}

/// A role as the settings of the welcome page show it.
#[derive(Serialize)]
pub struct Markable {
    role_id: Uuid,
    is_marked: bool,
    /// Whether the caller may give this role, and so mark it or take the mark away. If not, the
    /// rest says nothing, because it could tell about a channel that is hidden from them.
    may_change: bool,
    #[serde(flatten)]
    faults: Faults,
}

#[derive(Deserialize)]
pub struct Marked {
    role_ids: Vec<Uuid>,
    /// The roles that had a mark when the caller loaded them.
    expected_role_ids: Option<Vec<Uuid>>,
}

#[derive(Deserialize)]
pub struct Choice {
    #[serde(default)]
    pick: Vec<Uuid>,
    #[serde(default)]
    drop: Vec<Uuid>,
}

#[derive(Default, Serialize)]
pub struct Outcome {
    picked: Vec<Uuid>,
    dropped: Vec<Uuid>,
    /// Those that can't be picked or dropped here, or not any more.
    refused: Vec<Uuid>,
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Markable>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::EDIT_WELCOME)?;
    let mut all = Vec::new();
    for role in roles::all(&mut db, server_id).await?.iter().filter(|role| role.position > 0) {
        let may_change = roles::can_give_to_all(&mut db, &access, role).await?;
        let faults = if may_change { Faults::of(&mut db, role).await? } else { Faults::default() };
        all.push(Markable { role_id: role.id, is_marked: role.self_pick, may_change, faults });
    }
    Ok(Json(all))
}

/// Marks these roles and no others.
pub async fn mark(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Marked>,
) -> Result<Json<Vec<Role>>> {
    text::at_most("The number of roles", body.role_ids.len(), MOST)?;
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::EDIT_WELCOME)?;
    access.require_server_not_read_only()?;
    let all = roles::all(&mut tx, server_id).await?;
    if !body.role_ids.iter().all(|id| all.iter().any(|r| r.id == *id && r.position > 0)) {
        return invalid("There is no such role.");
    }
    if let Some(expected) = &body.expected_role_ids
        && all.iter().any(|role| role.self_pick != expected.contains(&role.id))
    {
        return Err(Error::Conflict("Someone else changed which roles people can pick."));
    }
    let wanted = |role: &Role| body.role_ids.contains(&role.id);
    let mut has_changed = false;
    for role in all.iter().filter(|role| wanted(role) != role.self_pick) {
        has_changed = true;
        if !roles::can_give_to_all(&mut tx, &access, role).await? {
            return Err(Error::Blocked {
                message: "You can only change this for roles that you may give to others.",
                role_id: Some(role.id),
                user_id: None,
            });
        }
        let marks = wanted(role);
        if marks && !Faults::of(&mut tx, role).await?.is_none() {
            return Err(Error::Blocked {
                message: "This role does more than let people take part, so nobody can pick it.",
                role_id: Some(role.id),
                user_id: None,
            });
        }
        sqlx::query("UPDATE roles SET self_pick = $2 WHERE id = $1")
            .bind(role.id)
            .bind(marks)
            .execute(&mut *tx)
            .await?;
        if !marks {
            sqlx::query("DELETE FROM welcome_answers WHERE role_id = $1")
                .bind(role.id)
                .execute(&mut *tx)
                .await?;
        }
        let action = if marks { "role_marked" } else { "role_unmarked" };
        let entry = Entry::new(action).role(role.id).detail("name", &role.name);
        entry.add(&mut tx, &access).await?;
    }
    if has_changed {
        // The marks change who ranks above whom.
        events::emit(&mut tx, server_id, Event::AccessChanged).await?;
        events::emit(&mut tx, server_id, Event::WelcomeChanged).await?;
    }
    let all = roles::all(&mut tx, server_id).await?;
    tx.commit().await?;
    Ok(Json(all.into_iter().filter(|role| role.self_pick).collect()))
}

/// The caller finished the page. The roles that can still be picked count, whatever happened to
/// the others meanwhile.
pub async fn choose(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Choice>,
) -> Result<Json<Outcome>> {
    text::at_most("The number of roles", body.pick.len().max(body.drop.len()), MOST)?;
    app.limits.pick(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    // Before the lock as well, so that outsiders cannot make members wait.
    Access::load(&mut tx, server_id, caller.user_id).await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    // Not `require_more_than_reading`: the page is for people who have just joined. Those who can
    // only read for a while can only read in what a role opens, too.
    if access.timed_out_until.is_some() {
        return Err(Error::Forbidden("You can't do that during a timeout."));
    }
    access.require_server_not_read_only()?;
    let offered: Vec<Uuid> = sqlx::query_scalar(
        "SELECT a.role_id FROM welcome_answers a JOIN welcome w ON w.server_id = a.server_id
         WHERE a.server_id = $1 AND a.role_id IS NOT NULL AND w.is_on",
    )
    .bind(server_id)
    .fetch_all(&mut *tx)
    .await?;
    let marked = roles::all(&mut tx, server_id).await?;
    let marked: Vec<&Role> = marked.iter().filter(|role| role.self_pick).collect();
    let find = |id: Uuid| marked.iter().copied().find(|role| role.id == id);

    let mut outcome = Outcome::default();
    for id in body.drop {
        let Some(role) = find(id) else {
            outcome.refused.push(id);
            continue;
        };
        let gone = sqlx::query(
            "DELETE FROM member_roles WHERE server_id = $1 AND user_id = $2 AND role_id = $3",
        )
        .bind(server_id)
        .bind(caller.user_id)
        .bind(id)
        .execute(&mut *tx)
        .await?;
        if gone.rows_affected() > 0 {
            note(&mut tx, &access, "role_dropped", role).await?;
            outcome.dropped.push(id);
        }
    }
    for id in body.pick {
        let role = match find(id).filter(|_| offered.contains(&id)) {
            // Nothing should have got past the other checks, and this one is cheap.
            Some(role) if Faults::of(&mut tx, role).await?.is_none() => role,
            _ => {
                outcome.refused.push(id);
                continue;
            }
        };
        let new = sqlx::query(
            "INSERT INTO member_roles (server_id, user_id, role_id) VALUES ($1, $2, $3)
             ON CONFLICT DO NOTHING",
        )
        .bind(server_id)
        .bind(caller.user_id)
        .bind(id)
        .execute(&mut *tx)
        .await?;
        if new.rows_affected() > 0 {
            note(&mut tx, &access, "role_picked", role).await?;
            outcome.picked.push(id);
        }
    }
    if !outcome.picked.is_empty() || !outcome.dropped.is_empty() {
        events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    }
    welcome::finish(&mut tx, server_id, caller).await?;
    tx.commit().await?;
    Ok(Json(outcome))
}

async fn note(
    db: &mut PgConnection,
    access: &Access,
    action: &'static str,
    role: &Role,
) -> Result<()> {
    let entry = Entry::new(action).role(role.id).person(access.user_id);
    entry.detail("name", &role.name).add(db, access).await
}
