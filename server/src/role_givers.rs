//! Roles whose people may hand out another role.
//!
//! Someone named like this needs neither the permission to give roles nor, in the server as a
//! whole, what the role allows. So these rules keep them from gaining anything by it:
//!
//! - Only someone who could give the role themselves chooses who else may.
//! - They still have to rank above the role, and never give it to themselves or take it from
//!   themselves. They take it only from people below them.
//! - Such a role can't make anyone an administrator or let them change or give roles, also not
//!   in one channel. It can't be one that may hand out others, so there are no chains.
//! - Giving someone a role that may hand out others takes being able to give those too.
//!   Otherwise two people could do for each other what neither may do alone.

use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    access::Access,
    error::{Error, Result, invalid},
    permissions::Permissions,
    roles::{self, Role},
};

/// None of these goes together with others that may give the role.
const UNSUITABLE: Permissions = Permissions::ADMINISTRATOR
    .and(Permissions::MANAGE_ROLES)
    .and(Permissions::GIVE_ROLES)
    .and(Permissions::CHANGE_CHANNEL_PERMISSIONS);

/// Checks that someone is named to give this role, in the server or only in one place, and may
/// do that to this person. With an invite, nobody knows yet who it will be.
pub fn require_named(
    access: &Access,
    role: &Role,
    place: Option<Uuid>,
    person: Option<Uuid>,
) -> Result<()> {
    let held = access.role_ids_in(place);
    let named = role.givers.iter().any(|giver| held.contains(giver));
    let silenced =
        access.timed_out_until.is_some() || access.is_never(place, Permissions::GIVE_ROLES);
    if !named || silenced {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    if person == Some(access.user_id) {
        return Err(Error::Forbidden("You may give that role to others, but not to yourself."));
    }
    match place {
        Some(place) => access.require_above_in(place, role.position),
        None => access.require_above(role.position),
    }
}

/// Whether someone may give this role to others because they are named for it.
pub fn is_named(access: &Access, role: &Role) -> bool {
    role.position > 0 && require_named(access, role, None, None).is_ok()
}

/// Checks a new list for a role.
pub async fn check(
    db: &mut PgConnection,
    server_id: Uuid,
    role: &Role,
    givers: &[Uuid],
) -> Result<()> {
    if givers.is_empty() {
        return Ok(());
    }
    if role.position == 0 {
        return invalid("Everyone already has that role.");
    }
    if givers.contains(&role.id) {
        return invalid("A role cannot hand out itself.");
    }
    require_roles(db, server_id, givers).await
}

/// Checks that these are roles of the server, and not the one that everyone has. An app that
/// means everyone leaves the setting out.
pub async fn require_roles(db: &mut PgConnection, server_id: Uuid, ids: &[Uuid]) -> Result<()> {
    let found: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM roles WHERE server_id = $1 AND position > 0 AND id = ANY($2)",
    )
    .bind(server_id)
    .bind(ids)
    .fetch_one(db)
    .await?;
    if found == ids.len() as i64 {
        Ok(())
    } else {
        invalid("One of those is not a role that can be chosen here.")
    }
}

/// Call after anything that changes what a role allows, also in one channel, or who may give it.
pub async fn require_sound(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    let (too_strong, in_chain): (bool, bool) = sqlx::query_as(
        "WITH handed AS (SELECT id, permissions, givers FROM roles
                         WHERE server_id = $1 AND givers <> '{}')
         SELECT EXISTS (SELECT FROM handed h WHERE h.permissions & $2 <> 0 OR EXISTS
                    (SELECT FROM overrides o WHERE o.role_id = h.id AND o.allow & $2 <> 0)),
             EXISTS (SELECT FROM handed h JOIN handed g ON g.id = ANY(h.givers))",
    )
    .bind(server_id)
    .bind(UNSUITABLE)
    .fetch_one(db)
    .await?;
    if too_strong {
        return invalid(
            "A role that others may hand out cannot change or give roles, or make anyone an administrator, also not in one channel.",
        );
    }
    if in_chain {
        return invalid("A role that others may hand out cannot hand out roles itself.");
    }
    Ok(())
}

/// Checks that this person could also give every role that the people of `role` may hand out.
pub async fn require_passing_on(
    db: &mut PgConnection,
    access: &Access,
    role_id: Uuid,
) -> Result<()> {
    for role in roles::all(db, access.server_id).await? {
        if role.givers.contains(&role_id) {
            roles::require_control(db, access, &role).await.map_err(|error| match error {
                Error::Forbidden(_) => Error::Forbidden(
                    "That role may hand out another one, which you could not give yourself.",
                ),
                error => error,
            })?;
        }
    }
    Ok(())
}

/// Call before deleting a role.
pub async fn forget(db: &mut PgConnection, server_id: Uuid, role_id: Uuid) -> Result<()> {
    sqlx::query(
        "UPDATE roles SET givers = array_remove(givers, $2),
             protect_remove = array_remove(protect_remove, $2),
             protect_time_out = array_remove(protect_time_out, $2),
             protect_mute = array_remove(protect_mute, $2),
             protect_move = array_remove(protect_move, $2),
             protect_whisper = array_remove(protect_whisper, $2)
         WHERE server_id = $1 AND $2 = ANY(givers || protect_remove || protect_time_out
             || protect_mute || protect_move || protect_whisper)",
    )
    .bind(server_id)
    .bind(role_id)
    .execute(db)
    .await?;
    Ok(())
}
