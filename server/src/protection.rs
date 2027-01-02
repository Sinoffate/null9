//! Who may act on the people with a role. This only makes the rule about ranks stricter: whoever
//! acts also needs the permission and, but for whispers, a higher rank.
//!
//! When someone has several roles that say so, whoever acts has to be allowed by each of them.
//! The owner and administrators are always allowed. It is no barrier to someone who may change
//! such a role or take it away.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};
use sqlx::{FromRow, PgConnection, Row, postgres::PgRow};
use uuid::Uuid;

use crate::{
    access::{Access, require_grantable},
    error::{Error, Result, invalid},
    permissions::Permissions,
};

/// Lists the acts once. Each is a column of `roles` with `protect_` in front of its name.
macro_rules! acts {
    ($($kind:ident $name:literal $permissions:expr;)*) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum Act { $($kind),* }

        impl Act {
            pub const ALL: &[Self] = &[$(Self::$kind),*];

            pub fn name(self) -> &'static str {
                match self { $(Self::$kind => $name),* }
            }

            fn column(self) -> &'static str {
                match self { $(Self::$kind => concat!("protect_", $name)),* }
            }

            /// Each of these lets someone do it.
            pub fn permissions(self) -> Permissions {
                match self { $(Self::$kind => $permissions),* }
            }
        }
    };
}

acts! {
    Remove "remove" Permissions::KICK_MEMBERS.and(Permissions::BAN_MEMBERS);
    TimeOut "time_out" Permissions::TIME_OUT_MEMBERS;
    // Also stopping a camera.
    Mute "mute" Permissions::MUTE_MEMBERS;
    // Also taking someone out of a call.
    Move "move" Permissions::MOVE_MEMBERS.and(Permissions::TAKE_OUT_MEMBERS);
    Whisper "whisper" Permissions::WHISPER;
}

/// The columns of a role, to read a `Protection`.
macro_rules! protection_columns {
    () => {
        "protect_remove, protect_time_out, protect_mute, protect_move, protect_whisper"
    };
}

pub(crate) use protection_columns;

const COUNT: usize = Act::ALL.len();

/// For each act, the ids of the roles whose people may do it. None means everyone who ranks
/// above, and an empty list means nobody.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Protection([Option<Vec<Uuid>>; COUNT]);

impl Protection {
    pub fn get(&self, act: Act) -> Option<&Vec<Uuid>> {
        self.0[act as usize].as_ref()
    }

    /// Those that are set, by their name. `name` says what to write for the id of a role.
    pub fn each<T>(&self, name: impl Fn(Uuid) -> T) -> HashMap<&'static str, Vec<T>> {
        let set = Act::ALL.iter().filter_map(|act| Some((act.name(), self.get(*act)?)));
        set.map(|(act, by)| (act, by.iter().map(|id| name(*id)).collect())).collect()
    }

    /// The acts about which these two differ.
    pub fn changed(&self, other: &Self) -> impl Iterator<Item = Act> {
        Act::ALL.iter().copied().filter(|act| self.get(*act) != other.get(*act))
    }

    /// Checks that this person may make the change to `new`. They must have what they let
    /// others do, or keep others from doing.
    pub fn require_change(&self, access: &Access, new: &Self) -> Result<()> {
        for act in self.changed(new) {
            require_grantable(access.grantable(), act.permissions())?;
        }
        Ok(())
    }

    /// Whether someone with these roles may do this to the people of this role.
    pub fn allows(&self, act: Act, roles: &[Uuid]) -> bool {
        self.get(act).is_none_or(|by| by.iter().any(|id| roles.contains(id)))
    }

    pub async fn save(&self, db: &mut PgConnection, role_id: Uuid) -> Result<()> {
        let query = "UPDATE roles SET protect_remove = $2, protect_time_out = $3,
                 protect_mute = $4, protect_move = $5, protect_whisper = $6
             WHERE id = $1";
        let query = self.0.iter().fold(sqlx::query(query).bind(role_id), |q, by| q.bind(by));
        query.execute(db).await?;
        Ok(())
    }
}

impl FromRow<'_, PgRow> for Protection {
    fn from_row(row: &PgRow) -> sqlx::Result<Self> {
        let mut protection = Self::default();
        for act in Act::ALL {
            protection.0[*act as usize] = row.try_get(act.column())?;
        }
        Ok(protection)
    }
}

/// Only those that are set.
impl Serialize for Protection {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.each(|id| id).serialize(serializer)
    }
}

/// Some acts by name, as an app sends them. Null means everyone who ranks above. Those that
/// are missing are left alone.
#[derive(Default, Deserialize)]
#[serde(transparent)]
pub struct Changes(HashMap<String, Option<Vec<Uuid>>>);

impl Changes {
    fn each(&self) -> Result<Vec<(Act, Option<Vec<Uuid>>)>> {
        let known = self.0.iter().map(|(name, by)| {
            let Some(act) = Act::ALL.iter().find(|act| act.name() == name) else {
                return invalid("There is no such thing to protect from.");
            };
            Ok((*act, by.as_deref().map(sorted)))
        });
        known.collect()
    }

    pub fn change(&self, mut protection: Protection) -> Result<Protection> {
        for (act, by) in self.each()? {
            protection.0[act as usize] = by;
        }
        Ok(protection)
    }

    /// Whether these are the values now.
    pub fn are(&self, protection: &Protection) -> Result<bool> {
        Ok(self.each()?.iter().all(|(act, by)| protection.get(*act) == by.as_ref()))
    }

    /// Every role that is named.
    pub fn named(&self) -> impl Iterator<Item = Uuid> {
        self.0.values().flatten().flatten().copied()
    }
}

/// Each id once, in an order that does not depend on the app.
pub fn sorted(ids: &[Uuid]) -> Vec<Uuid> {
    let mut ids = ids.to_vec();
    ids.sort_unstable();
    ids.dedup();
    ids
}

/// A role of someone that says who may act on its people.
#[derive(FromRow)]
pub struct Protecting {
    user_id: Uuid,
    pub role_id: Uuid,
    #[sqlx(flatten)]
    pub protection: Protection,
}

/// Those of these people, the highest first. With a channel, the roles that they hold only there
/// count too.
pub async fn protecting(
    db: &mut PgConnection,
    server_id: Uuid,
    people: &[Uuid],
    channel_id: Option<Uuid>,
) -> Result<Vec<Protecting>> {
    let found = sqlx::query_as(concat!(
        "WITH held AS (
             SELECT user_id, role_id FROM member_roles
             WHERE server_id = $1 AND user_id = ANY($2)
             UNION
             SELECT p.user_id, p.role_id FROM place_roles p
             WHERE p.server_id = $1 AND p.user_id = ANY($2)
                 AND (p.channel_id = $3 OR p.group_id IN (
                     SELECT unnest(ARRAY[g.id, CASE WHEN g.follows_parent THEN g.parent_id END])
                     FROM channels c JOIN channel_groups g ON g.id = c.group_id
                     WHERE c.id = $3 AND c.follows_group))
             UNION
             SELECT person, r.id FROM unnest($2::uuid[]) person, roles r
             WHERE r.server_id = $1 AND r.position = 0)
         SELECT h.user_id, r.id AS role_id, ",
        protection_columns!(),
        " FROM held h JOIN roles r ON r.id = h.role_id AND r.server_id = $1
          WHERE num_nonnulls(",
        protection_columns!(),
        ") > 0 ORDER BY r.position DESC",
    ))
    .bind(server_id)
    .bind(people)
    .bind(channel_id)
    .fetch_all(db)
    .await?;
    Ok(found)
}

/// Checks that the roles of `target` let this person do this. The caller also checks the
/// permission and the ranks. With a channel, roles held only there count for both.
pub async fn require(
    db: &mut PgConnection,
    access: &Access,
    target: Uuid,
    act: Act,
    channel_id: Option<Uuid>,
) -> Result<()> {
    if access.is_unrestricted() {
        return Ok(());
    }
    let roles = access.role_ids_in(channel_id);
    let all = protecting(db, access.server_id, &[target], channel_id).await?;
    if all.iter().all(|one| one.protection.allows(act, &roles)) {
        Ok(())
    } else {
        Err(Error::Forbidden("One of their roles does not let your roles do that to them."))
    }
}

/// Those of these people whose roles don't let this person do this to them in a channel. The
/// same as `require`, for many at once.
pub async fn out_of_reach(
    db: &mut PgConnection,
    access: &Access,
    people: &[Uuid],
    act: Act,
    channel_id: Uuid,
) -> Result<Vec<Uuid>> {
    if access.is_unrestricted() || people.is_empty() {
        return Ok(vec![]);
    }
    let roles = access.role_ids_in(Some(channel_id));
    let all = protecting(db, access.server_id, people, Some(channel_id)).await?;
    let out = all.into_iter().filter(|one| !one.protection.allows(act, &roles));
    Ok(out.map(|one| one.user_id).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_columns_are_those_of_the_acts() {
        let columns: Vec<_> = protection_columns!().split(',').map(str::trim).collect();
        let expected: Vec<_> = Act::ALL.iter().map(|act| act.column()).collect();
        assert_eq!(columns, expected);
        for (index, act) in Act::ALL.iter().enumerate() {
            assert_eq!(*act as usize, index);
        }
    }
}
