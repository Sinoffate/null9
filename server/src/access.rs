//! Works out what one person may do in one server.

use std::collections::HashMap;

use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    error::{Error, Result},
    events,
    permissions::Permissions,
};

pub struct Access {
    pub server_id: Uuid,
    pub user_id: Uuid,
    pub is_owner: bool,
    /// Position of the person's highest role. The owner is above every role.
    pub highest_role: i32,
    /// What they may do in the server as a whole.
    pub server: Permissions,
    overrides: HashMap<Uuid, Overrides>,
}

#[derive(Clone, Copy, Default)]
struct Overrides {
    everyone_allow: Permissions,
    everyone_deny: Permissions,
    roles_allow: Permissions,
    roles_deny: Permissions,
}

impl Access {
    /// Fails with `NotFound` for someone who is not a member.
    pub async fn load(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<Self> {
        Self::find(db, server_id, user_id).await?.ok_or(Error::NotFound)
    }

    pub async fn find(
        db: &mut PgConnection,
        server_id: Uuid,
        user_id: Uuid,
    ) -> Result<Option<Self>> {
        let owner: Option<Uuid> = sqlx::query_scalar(
            "SELECT s.owner_id FROM servers s JOIN members m ON m.server_id = s.id
             WHERE s.id = $1 AND m.user_id = $2",
        )
        .bind(server_id)
        .bind(user_id)
        .fetch_optional(&mut *db)
        .await?;
        let Some(owner) = owner else { return Ok(None) };
        let is_owner = owner == user_id;

        let roles: Vec<(Uuid, i32, Permissions)> = sqlx::query_as(
            "SELECT r.id, r.position, r.permissions FROM roles r
             WHERE r.server_id = $1 AND (r.position = 0 OR EXISTS (
                 SELECT FROM member_roles mr WHERE mr.role_id = r.id AND mr.user_id = $2))",
        )
        .bind(server_id)
        .bind(user_id)
        .fetch_all(&mut *db)
        .await?;
        let mut server = roles.iter().fold(Permissions::NONE, |all, role| all | role.2);
        if is_owner || server.contains(Permissions::ADMINISTRATOR) {
            server = Permissions::ALL;
        }
        let highest_role =
            if is_owner { i32::MAX } else { roles.iter().map(|r| r.1).max().unwrap_or(0) };

        let mut overrides = HashMap::<Uuid, Overrides>::new();
        if server != Permissions::ALL {
            let role_ids: Vec<Uuid> = roles.iter().map(|r| r.0).collect();
            let rows: Vec<(Uuid, Uuid, Permissions, Permissions)> = sqlx::query_as(
                "SELECT channel_id, role_id, allow, deny FROM channel_overrides
                 WHERE server_id = $1 AND role_id = ANY($2)",
            )
            .bind(server_id)
            .bind(&role_ids)
            .fetch_all(&mut *db)
            .await?;
            for (channel_id, role_id, allow, deny) in rows {
                let entry = overrides.entry(channel_id).or_default();
                if roles.iter().any(|r| r.0 == role_id && r.1 == 0) {
                    entry.everyone_allow = allow;
                    entry.everyone_deny = deny;
                } else {
                    entry.roles_allow = entry.roles_allow | allow;
                    entry.roles_deny = entry.roles_deny | deny;
                }
            }
        }
        Ok(Some(Self { server_id, user_id, is_owner, highest_role, server, overrides }))
    }

    /// What they may do in one channel of this server. The settings for everyone
    /// apply first, then those for the person's roles, where an allow beats a deny.
    pub fn channel(&self, channel_id: Uuid) -> Permissions {
        if self.server == Permissions::ALL {
            return Permissions::ALL;
        }
        let o = self.overrides.get(&channel_id).copied().unwrap_or_default();
        let result = (self.server & !o.everyone_deny) | o.everyone_allow;
        let result = (result & !o.roles_deny) | o.roles_allow;
        if result.contains(Permissions::VIEW_CHANNEL) { result } else { Permissions::NONE }
    }

    pub async fn visible_channels(&self, db: &mut PgConnection) -> Result<Vec<Uuid>> {
        let ids: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM channels WHERE server_id = $1")
            .bind(self.server_id)
            .fetch_all(db)
            .await?;
        Ok(ids.into_iter().filter(|id| self.can_view(*id)).collect())
    }

    pub fn can_view(&self, channel_id: Uuid) -> bool {
        self.channel(channel_id).contains(Permissions::VIEW_CHANNEL)
    }

    pub fn require(&self, permission: Permissions) -> Result<()> {
        require(self.server, permission)
    }

    /// Fails with `NotFound` when they cannot see the channel at all.
    pub fn require_in(&self, channel_id: Uuid, permission: Permissions) -> Result<()> {
        if !self.can_view(channel_id) {
            return Err(Error::NotFound);
        }
        require(self.channel(channel_id), permission)
    }

    /// People can only change roles and members below their own highest role.
    pub fn require_above(&self, position: i32) -> Result<()> {
        if self.highest_role > position {
            Ok(())
        } else {
            Err(Error::Forbidden("That needs a higher role than yours."))
        }
    }

    /// Checks that `actor` may kick or ban `target`.
    pub async fn require_above_member(&self, db: &mut PgConnection, target: Uuid) -> Result<()> {
        if let Some(other) = Self::find(db, self.server_id, target).await? {
            if other.is_owner {
                return Err(Error::Forbidden("The owner cannot be removed."));
            }
            self.require_above(other.highest_role)?;
        }
        Ok(())
    }
}

/// Nobody can give away, or take away, a permission they lack.
pub fn require_grantable(held: Permissions, changed: Permissions) -> Result<()> {
    if held.contains(changed) {
        Ok(())
    } else {
        Err(Error::Forbidden("You can only change permissions that you have."))
    }
}

fn require(held: Permissions, wanted: Permissions) -> Result<()> {
    if held.contains(wanted) {
        Ok(())
    } else {
        Err(Error::Forbidden("You do not have permission to do that."))
    }
}

/// Like `for_channel`, but nothing in the server can change until the transaction ends.
/// Use it before saving something, so that a request that was waiting while its sender
/// was kicked is refused.
pub async fn lock_for_channel(
    db: &mut PgConnection,
    channel: Uuid,
    user_id: Uuid,
) -> Result<Access> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    let server_id = for_channel(db, channel, user_id).await?.server_id;
    events::lock_server(db, server_id).await?;
    for_channel(db, channel, user_id).await
}

/// Finds a channel's server and what `user_id` may do there.
pub async fn for_channel(db: &mut PgConnection, channel: Uuid, user_id: Uuid) -> Result<Access> {
    let server_id: Uuid = sqlx::query_scalar("SELECT server_id FROM channels WHERE id = $1")
        .bind(channel)
        .fetch_one(&mut *db)
        .await?;
    let access = Access::load(db, server_id, user_id).await?;
    access.require_in(channel, Permissions::VIEW_CHANNEL)?;
    Ok(access)
}
