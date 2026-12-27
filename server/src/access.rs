//! Works out what one person may do in one server.

use std::collections::HashMap;

use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    error::{Error, Result},
    events,
    layers::{Layer, Layers},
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
    /// During a timeout, when it ends. The owner cannot have one.
    pub timed_out_until: Option<OffsetDateTime>,
    /// The voice channels where a moderator muted them, and those whose call a moderator
    /// took them out of. Neither can happen to the owner.
    muted_in: Vec<Uuid>,
    removed_from: Vec<Uuid>,
    /// What their roles allow, without regard to a timeout.
    from_roles: Permissions,
    /// The overrides that apply to this person, by the id of the channel or group.
    overrides: HashMap<Uuid, Layers>,
    roles: Vec<Held>,
}

/// A role that someone has: its id, position and permissions.
type Held = (Uuid, i32, Permissions);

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
        type Found = (bool, Option<OffsetDateTime>, Vec<Uuid>, Vec<Uuid>);
        let found: Option<Found> = sqlx::query_as(
            "SELECT s.owner_id = m.user_id, t.until,
                 ARRAY(SELECT channel_id FROM call_limits l WHERE l.server_id = s.id
                       AND l.user_id = m.user_id AND l.kind = 'muted'),
                 ARRAY(SELECT channel_id FROM call_limits l WHERE l.server_id = s.id
                       AND l.user_id = m.user_id AND l.kind = 'removed')
             FROM servers s JOIN members m ON m.server_id = s.id
             LEFT JOIN timeouts t ON t.server_id = s.id AND t.user_id = m.user_id
                 AND t.until > clock_timestamp()
             WHERE s.id = $1 AND m.user_id = $2",
        )
        .bind(server_id)
        .bind(user_id)
        .fetch_optional(&mut *db)
        .await?;
        let Some((is_owner, until, muted_in, removed_from)) = found else { return Ok(None) };

        let roles: Vec<Held> = sqlx::query_as(
            "SELECT r.id, r.position, r.permissions FROM roles r
             WHERE r.server_id = $1 AND (r.position = 0 OR EXISTS (
                 SELECT FROM member_roles mr WHERE mr.role_id = r.id AND mr.user_id = $2))",
        )
        .bind(server_id)
        .bind(user_id)
        .fetch_all(&mut *db)
        .await?;
        let mut access = Self::build(db, server_id, user_id, is_owner, roles).await?;
        if !is_owner && until.is_some() {
            access.timed_out_until = until;
            access.server = access.server & Permissions::TIMED_OUT;
        }
        if !is_owner {
            access.muted_in = muted_in;
            access.removed_from = removed_from;
        }
        Ok(Some(access))
    }

    /// What a member would have with only this role, and the one everybody has.
    pub async fn of_role(db: &mut PgConnection, server_id: Uuid, role_id: Uuid) -> Result<Self> {
        let roles: Vec<Held> = sqlx::query_as(
            "SELECT id, position, permissions FROM roles
             WHERE server_id = $1 AND (position = 0 OR id = $2)",
        )
        .bind(server_id)
        .bind(role_id)
        .fetch_all(&mut *db)
        .await?;
        // Nobody has the nil id, so no exceptions apply.
        Self::build(db, server_id, Uuid::nil(), false, roles).await
    }

    async fn build(
        db: &mut PgConnection,
        server_id: Uuid,
        user_id: Uuid,
        is_owner: bool,
        roles: Vec<Held>,
    ) -> Result<Self> {
        let server = everywhere(is_owner, roles.iter().fold(Permissions::NONE, |all, r| all | r.2));
        let highest_role =
            if is_owner { i32::MAX } else { roles.iter().map(|r| r.1).max().unwrap_or(0) };
        let mut overrides = HashMap::<Uuid, Layers>::new();
        if server != Permissions::ALL {
            let role_ids: Vec<Uuid> = roles.iter().map(|r| r.0).collect();
            // Those of each group and channel, and again those of the group for every
            // channel that follows it.
            let rows: Vec<(Uuid, Option<Uuid>, Permissions, Permissions)> = sqlx::query_as(
                "WITH mine AS (
                     SELECT channel_id, group_id, role_id, allow, deny FROM overrides
                     WHERE server_id = $1 AND (role_id = ANY($2) OR user_id = $3))
                 SELECT coalesce(channel_id, group_id), role_id, allow, deny FROM mine
                 UNION ALL
                 SELECT c.id, o.role_id, o.allow, o.deny
                 FROM mine o JOIN channels c ON c.group_id = o.group_id AND c.follows_group",
            )
            .bind(server_id)
            .bind(&role_ids)
            .bind(user_id)
            .fetch_all(&mut *db)
            .await?;
            for (place, role_id, allow, deny) in rows {
                let layer = match role_id {
                    None => Layer::Person,
                    Some(id) if roles.iter().any(|r| r.0 == id && r.1 == 0) => Layer::Everyone,
                    Some(_) => Layer::Roles,
                };
                overrides.entry(place).or_default().add(layer, allow, deny);
            }
        }
        Ok(Self {
            server_id,
            user_id,
            is_owner,
            highest_role,
            server,
            timed_out_until: None,
            muted_in: Vec::new(),
            removed_from: Vec::new(),
            from_roles: server,
            overrides,
            roles,
        })
    }

    /// What they may do in one channel of this server.
    pub fn channel(&self, channel_id: Uuid) -> Permissions {
        self.at(channel_id)
    }

    /// What they may do in a channel group, and so in every channel that follows it.
    ///
    /// Someone whose roles do not let them view channels may still manage the group
    /// itself, unless its own overrides keep them out. That was so before groups had
    /// overrides. It does not let them see or change those overrides.
    pub fn group(&self, group_id: Uuid) -> Permissions {
        let layers = self.overrides.get(&group_id).copied().unwrap_or_default();
        let settled = layers.decides(Permissions::VIEW_CHANNEL).is_some();
        if self.can_view(group_id) || settled || self.timed_out_until.is_some() {
            return self.at(group_id);
        }
        layers.apply_unseen(self.server) & Permissions::MANAGE_CHANNELS
    }

    /// Checks that they may manage a group itself. See `group`.
    pub fn require_managing(&self, group_id: Uuid) -> Result<()> {
        if self.group(group_id).contains(Permissions::MANAGE_CHANNELS) {
            return Ok(());
        }
        self.require_in(group_id, Permissions::MANAGE_CHANNELS)
    }

    /// Only for the id of a channel or group that is known to be in this server.
    fn at(&self, place: Uuid) -> Permissions {
        let held = if self.from_roles == Permissions::ALL {
            Permissions::ALL
        } else {
            self.overrides.get(&place).copied().unwrap_or_default().apply(self.from_roles)
        };
        if self.timed_out_until.is_some() {
            return held & Permissions::TIMED_OUT;
        }
        let mut lost = Permissions::NONE;
        if self.is_muted_in(place) {
            lost = lost | Permissions::SPEAK;
        }
        if !self.muted_in.is_empty() {
            // Otherwise a mute in one channel would be a reason to whisper from another.
            lost = lost | Permissions::WHISPER;
        }
        if self.is_removed_from(place) {
            lost = lost | Permissions::CONNECT;
        }
        held & !lost
    }

    /// A whisper can't reach a channel that the person could not talk in.
    pub fn may_whisper_to(&self, channel_id: Uuid) -> bool {
        let needed = Permissions::VIEW_CHANNEL
            | Permissions::CONNECT
            | Permissions::SPEAK
            | Permissions::WHISPER;
        self.channel(channel_id).contains(needed)
    }

    pub fn is_muted_in(&self, channel_id: Uuid) -> bool {
        self.muted_in.contains(&channel_id)
    }

    pub fn is_removed_from(&self, channel_id: Uuid) -> bool {
        self.removed_from.contains(&channel_id)
    }

    /// What settles one permission in a channel, using the same data as `channel`.
    pub fn reason(&self, channel_id: Uuid, permission: Permissions) -> Reason {
        let holders = |wanted| {
            self.roles.iter().filter(|r| r.2.contains(wanted)).map(|r| r.0).collect::<Vec<_>>()
        };
        if self.is_owner {
            return Reason::Owner;
        }
        if self.timed_out_until.is_some()
            && !Permissions::TIMED_OUT.contains(permission)
            && self.can_view(channel_id)
        {
            return Reason::Timeout;
        }
        if self.can_view(channel_id) {
            if permission == Permissions::SPEAK && self.is_muted_in(channel_id) {
                return Reason::Muted;
            }
            if permission == Permissions::WHISPER && !self.muted_in.is_empty() {
                return Reason::Muted;
            }
            if permission == Permissions::CONNECT && self.is_removed_from(channel_id) {
                return Reason::Removed;
            }
        }
        if self.from_roles == Permissions::ALL {
            return Reason::Administrator(holders(Permissions::ADMINISTRATOR));
        }
        if permission != Permissions::VIEW_CHANNEL && !self.can_view(channel_id) {
            return Reason::CannotView;
        }
        let layers = self.overrides.get(&channel_id).copied().unwrap_or_default();
        match layers.decides(permission) {
            Some((layer, _)) => Reason::Override(layer),
            None => Reason::Roles(holders(permission)),
        }
    }

    pub fn has_role(&self, role_id: Uuid) -> bool {
        self.roles.iter().any(|r| r.0 == role_id)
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

    /// Checks a permission in a channel or group of this server. Fails with `NotFound`
    /// when they cannot see it at all.
    pub fn require_in(&self, place: Uuid, permission: Permissions) -> Result<()> {
        let held = self.at(place);
        if !held.contains(Permissions::VIEW_CHANNEL) {
            return Err(Error::NotFound);
        }
        require(held, permission)
    }

    /// People can only change roles and members below their own highest role.
    pub fn require_above(&self, position: i32) -> Result<()> {
        if self.highest_role > position {
            Ok(())
        } else {
            Err(Error::Forbidden("That needs a higher role than yours."))
        }
    }

    /// Checks that `target` ranks below this person. Someone who is not a member ranks
    /// like a member without roles, so that leaving never makes anything easier.
    pub async fn require_above_member(&self, db: &mut PgConnection, target: Uuid) -> Result<()> {
        match Self::find(db, self.server_id, target).await? {
            Some(other) if other.is_owner => Err(Error::Forbidden("Nobody ranks above the owner.")),
            other => self.require_above(other.map_or(0, |other| other.highest_role)),
        }
    }
}

pub enum Reason {
    Owner,
    /// These roles make them an administrator.
    Administrator(Vec<Uuid>),
    CannotView,
    /// A moderator muted them, or took them out of the call.
    Muted,
    Removed,
    /// They are timed out, whatever else would apply.
    Timeout,
    Override(Layer),
    /// These roles allow it. None of them means that it was never given.
    Roles(Vec<Uuid>),
}

/// What someone may do in the server as a whole, from what their roles add up to.
pub fn everywhere(is_owner: bool, roles: Permissions) -> Permissions {
    if is_owner || roles.contains(Permissions::ADMINISTRATOR) { Permissions::ALL } else { roles }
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
