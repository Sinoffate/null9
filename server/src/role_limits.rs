//! Limits with numbers that roles set for their people, such as the longest timeout that
//! they may give. Only roles that set a limit count, and the most generous of them wins.
//! Without one, only the server's own limit applies, which also holds for everyone else.
//!
//! Nobody may set a limit above their own, or lift someone above it in another way, such as
//! by taking away the role that limits them. The owner and administrators have no limits.

use std::{collections::HashMap, ops::RangeInclusive};

use serde::{Deserialize, Serialize, Serializer, ser::SerializeMap};
use sqlx::{FromRow, PgConnection, Row, postgres::PgRow};
use uuid::Uuid;

use crate::{
    error::{Error, Result, invalid},
    permissions::Permissions,
};

/// Lists the limits once. Each is a column of `roles` with `limit_` in front of its name.
macro_rules! limits {
    ($($kind:ident $name:literal $permission:ident $range:expr;)*) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum Limit { $($kind),* }

        impl Limit {
            pub const ALL: &[Self] = &[$(Self::$kind),*];

            pub fn name(self) -> &'static str {
                match self { $(Self::$kind => $name),* }
            }

            fn column(self) -> &'static str {
                match self { $(Self::$kind => concat!("limit_", $name)),* }
            }

            /// What it limits. Without this permission it changes nothing.
            pub fn permission(self) -> Permissions {
                match self { $(Self::$kind => Permissions::$permission),* }
            }

            fn range(self) -> RangeInclusive<i64> {
                match self { $(Self::$kind => $range),* }
            }
        }
    };
}

limits! {
    TimeoutMinutes "timeout_minutes" TIME_OUT_MEMBERS 1..=crate::timeouts::MAX_MINUTES;
    BanMinutes "ban_minutes" BAN_MEMBERS 1..=crate::members::MAX_BAN_MINUTES;
    FileBytes "file_bytes" ATTACH_FILES 1..=MOST_BYTES;
    AllFilesBytes "all_files_bytes" ATTACH_FILES 1..=MOST_BYTES;
    TemporaryChannels "temporary_channels" MAKE_TEMPORARY_CHANNELS
        1..=crate::temporary::PER_SERVER;
    InviteUses "invite_uses" CREATE_INVITES 1..=crate::invites::MAX_USES;
    InviteHours "invite_hours" CREATE_INVITES 1..=crate::invites::MAX_HOURS;
    // The same values as for a server.
    ShareHeight "share_height" SHARE_SCREEN 360..=8640;
    ShareFps "share_fps" SHARE_SCREEN 5..=480;
    ShareKbps "share_kbps" SHARE_SCREEN 250..=500_000;
}

/// More than any disk holds. The host's own limits are in the settings of the server.
const MOST_BYTES: i64 = 1_000_000_000_000_000;

/// The columns of a role, to read a `Limits`.
macro_rules! limit_columns {
    () => {
        "limit_timeout_minutes, limit_ban_minutes, limit_file_bytes, limit_all_files_bytes,
         limit_temporary_channels, limit_invite_uses, limit_invite_hours, limit_share_height,
         limit_share_fps, limit_share_kbps"
    };
}

pub(crate) use limit_columns;

const COUNT: usize = Limit::ALL.len();

/// A value for each limit that is set.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Limits([Option<i64>; COUNT]);

impl Limits {
    pub const NONE: Self = Self([None; COUNT]);

    pub fn get(&self, limit: Limit) -> Option<i64> {
        self.0[limit as usize]
    }

    /// Nothing when no limit is set.
    pub fn set(self) -> Option<Self> {
        (!self.is_empty()).then_some(self)
    }

    pub fn is_empty(&self) -> bool {
        *self == Self::NONE
    }

    /// What counts for someone with these roles.
    pub fn most_generous<'a>(roles: impl Iterator<Item = &'a Self>) -> Self {
        roles.fold(Self::NONE, |mut all, one| {
            for (all, one) in all.0.iter_mut().zip(one.0) {
                *all = (*all).max(one);
            }
            all
        })
    }

    /// Whether someone with these limits may do as much as this.
    pub fn allow(&self, limit: Limit, amount: i64) -> bool {
        self.get(limit).is_none_or(|most| amount <= most)
    }

    /// Fails with this text when it is more than these limits allow.
    pub fn require(&self, limit: Limit, amount: i64, or: &'static str) -> Result<()> {
        if self.allow(limit, amount) { Ok(()) } else { Err(Error::Forbidden(or)) }
    }

    /// The same as one of the server's limits, or this one if it is lower.
    pub fn lower(&self, limit: Limit, server: Option<i32>) -> Option<i32> {
        let own = self.get(limit).and_then(|most| i32::try_from(most).ok());
        match (own, server) {
            (Some(own), Some(server)) => Some(own.min(server)),
            (own, server) => own.or(server),
        }
    }

    pub async fn save(&self, db: &mut PgConnection, role_id: Uuid) -> Result<()> {
        let query = "UPDATE roles SET limit_timeout_minutes = $2, limit_ban_minutes = $3,
                 limit_file_bytes = $4, limit_all_files_bytes = $5, limit_temporary_channels = $6,
                 limit_invite_uses = $7, limit_invite_hours = $8, limit_share_height = $9,
                 limit_share_fps = $10, limit_share_kbps = $11
             WHERE id = $1";
        let query = self.0.iter().fold(sqlx::query(query).bind(role_id), |q, value| q.bind(*value));
        query.execute(db).await?;
        Ok(())
    }
}

impl FromRow<'_, PgRow> for Limits {
    fn from_row(row: &PgRow) -> sqlx::Result<Self> {
        let mut limits = Self::NONE;
        for limit in Limit::ALL {
            limits.0[*limit as usize] = row.try_get(limit.column())?;
        }
        Ok(limits)
    }
}

/// Only those that are set.
impl Serialize for Limits {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut map = serializer.serialize_map(None)?;
        for limit in Limit::ALL {
            if let Some(most) = self.get(*limit) {
                map.serialize_entry(limit.name(), &most)?;
            }
        }
        map.end()
    }
}

/// Some limits by name, as an app sends them. Null means not set. Those that are missing are
/// left alone, so that an app never changes a limit that it does not know.
#[derive(Default, Deserialize)]
#[serde(transparent)]
pub struct Changes(HashMap<String, Option<i64>>);

impl Changes {
    fn each(&self) -> Result<Vec<(Limit, Option<i64>)>> {
        let known = self.0.iter().map(|(name, most)| {
            match Limit::ALL.iter().find(|limit| limit.name() == name) {
                Some(limit) => Ok((*limit, *most)),
                None => invalid("There is no limit with that name."),
            }
        });
        known.collect()
    }

    /// These limits with the changes made.
    pub fn change(&self, mut limits: Limits) -> Result<Limits> {
        for (limit, most) in self.each()? {
            let range = limit.range();
            if most.is_some_and(|most| !range.contains(&most)) {
                let (name, (low, high)) = (limit.name(), range.into_inner());
                return invalid(format!("{name} must be from {low} to {high}."));
            }
            limits.0[limit as usize] = most;
        }
        Ok(limits)
    }

    /// Whether these are the values now.
    pub fn are(&self, limits: &Limits) -> Result<bool> {
        Ok(self.each()?.iter().all(|(limit, most)| limits.get(*limit) == *most))
    }
}

/// Checks a change to a role against the limits of whoever makes it. They can't set one above
/// their own. They also can't allow what theirs limit without a limit, or whoever gets the
/// role could do more than they can.
pub fn require_settable(
    own: &Limits,
    old: (Permissions, &Limits),
    new: (Permissions, &Limits),
) -> Result<()> {
    for &limit in Limit::ALL {
        let Some(most) = own.get(limit) else { continue };
        let allows = |permissions: Permissions| permissions.contains(limit.permission());
        let concerned = old.1.get(limit) != new.1.get(limit) || allows(new.0) && !allows(old.0);
        if concerned && new.1.get(limit).is_none_or(|new| new > most) {
            return Err(Error::Forbidden(
                "Your roles limit how much of this you may do, so give this role a limit that is no higher than yours.",
            ));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_columns_are_those_of_the_limits() {
        let columns: Vec<_> = limit_columns!().split(',').map(str::trim).collect();
        let expected: Vec<_> = Limit::ALL.iter().map(|limit| limit.column()).collect();
        assert_eq!(columns, expected);
        for (index, limit) in Limit::ALL.iter().enumerate() {
            assert_eq!(*limit as usize, index);
        }
    }

    #[test]
    fn the_most_generous_role_that_sets_a_limit_counts() {
        let with = |hours| {
            let mut limits = Limits::NONE;
            limits.0[Limit::InviteHours as usize] = hours;
            limits
        };
        let both = [with(Some(2)), with(None), with(Some(9)), with(Some(4))];
        assert_eq!(Limits::most_generous(both.iter()), with(Some(9)));
        assert_eq!(Limits::most_generous([].iter()), Limits::NONE);
        assert!(with(Some(9)).allow(Limit::InviteHours, 9));
        assert!(!with(Some(9)).allow(Limit::InviteHours, 10));
        assert!(with(None).allow(Limit::InviteHours, i64::MAX));
        assert_eq!(with(Some(9)).lower(Limit::InviteHours, Some(4)), Some(4));
        assert_eq!(with(Some(9)).lower(Limit::InviteHours, None), Some(9));
        assert_eq!(with(None).lower(Limit::InviteHours, Some(4)), Some(4));
    }
}
