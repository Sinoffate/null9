//! Works out what one person may do in one server.

use std::collections::{HashMap, HashSet};

use axum::http::StatusCode;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    error::{Error, Result},
    events,
    layers::{Layer, Layers, Settled},
    overrides::Place,
    permissions::Permissions,
    role_limits::{Limit, Limits, limit_columns},
};

pub const OVER: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "closed",
    "This is over, so nobody can write here any more.",
);
const READ_ONLY: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "read_only",
    "Only moderators can write in this server for now. Try again later.",
);

pub struct Access {
    pub server_id: Uuid,
    pub user_id: Uuid,
    pub is_owner: bool,
    /// Position of the person's highest role, without those that people give themselves. The
    /// owner is above every role.
    pub highest_role: i32,
    /// What they may do in the server as a whole.
    pub server: Permissions,
    /// The most that their roles let them do. Empty for the owner and administrators.
    pub limits: Limits,
    /// During a timeout, when it ends. The owner cannot have one.
    pub timed_out_until: Option<OffsetDateTime>,
    /// For someone who joined lately and can only read at first: when that ends. Never for the
    /// owner.
    writes_at: Option<OffsetDateTime>,
    /// The voice channels where a moderator muted them, and those whose call a moderator
    /// took them out of. Neither can happen to the owner.
    muted_in: Vec<Uuid>,
    removed_from: Vec<Uuid>,
    /// Those where a moderator stopped their camera.
    no_camera_in: Vec<Uuid>,
    /// The channels of the server where nobody can write, whoever they are: see `incidents`.
    over: Vec<Uuid>,
    /// Whether a lockdown leaves writing to moderators.
    is_read_only: bool,
    /// What their roles allow, without regard to a timeout.
    from_roles: Permissions,
    /// What their roles say about always and never, which counts everywhere. Empty for the
    /// owner and administrators.
    no_overrides: Layers,
    /// The same with the overrides that apply to this person, by the id of the channel or group.
    overrides: HashMap<Uuid, Layers>,
    roles: Vec<Held>,
    /// The roles that they hold only there, by the id of the channel or group. A channel that
    /// follows its group has those of the group here too.
    held_in: HashMap<Uuid, Vec<Held>>,
}

/// A role that someone has.
#[derive(Clone, sqlx::FromRow)]
struct Held {
    id: Uuid,
    position: i32,
    permissions: Permissions,
    /// Those of `permissions` that no override can deny.
    always: Permissions,
    /// Whatever else allows them.
    never: Permissions,
    /// Those of `permissions` that its people may not give to others.
    own_only: Permissions,
    /// Whether people may give it to themselves. Then it gives no rank.
    self_pick: bool,
    #[sqlx(flatten)]
    limits: Limits,
}

impl Held {
    /// What counts for the rank of whoever has it.
    fn rank(&self) -> i32 {
        if self.self_pick { 0 } else { self.position }
    }
}

/// A role of the server, and who of the people asked about has it.
#[derive(sqlx::FromRow)]
struct WithHolders {
    #[sqlx(flatten)]
    role: Held,
    holders: Vec<Uuid>,
}

/// Someone whose permissions are being worked out.
struct Person {
    user_id: Uuid,
    is_owner: bool,
    roles: Vec<Held>,
}

impl Access {
    /// Fails with `NotFound` for someone who is not a member.
    pub async fn load(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<Self> {
        Self::find(db, server_id, user_id).await?.ok_or(Error::NotFound)
    }

    /// `None` for someone who is not a member.
    pub async fn find(
        db: &mut PgConnection,
        server_id: Uuid,
        user_id: Uuid,
    ) -> Result<Option<Self>> {
        Ok(Self::find_all(db, server_id, &[user_id]).await?.remove(&user_id))
    }

    /// The same for many people at once, by their id. Whoever is not a member is left out, so
    /// someone who is missing may do nothing.
    pub async fn find_all(
        db: &mut PgConnection,
        server_id: Uuid,
        user_ids: &[Uuid],
    ) -> Result<HashMap<Uuid, Self>> {
        type Time = Option<OffsetDateTime>;
        type Found = (Uuid, bool, Time, Time, bool, Vec<Uuid>, Vec<Uuid>, Vec<Uuid>, Vec<Uuid>);
        let found: Vec<Found> = sqlx::query_as(
            "SELECT m.user_id, s.owner_id = m.user_id, t.until,
                 CASE WHEN m.writes_at > clock_timestamp() THEN m.writes_at END,
                 EXISTS (SELECT FROM lockdowns d WHERE d.server_id = s.id AND d.read_only
                       AND d.until > clock_timestamp()),
                 ARRAY(SELECT channel_id FROM call_limits l WHERE l.server_id = s.id
                       AND l.user_id = m.user_id AND l.kind = 'muted'),
                 ARRAY(SELECT channel_id FROM call_limits l WHERE l.server_id = s.id
                       AND l.user_id = m.user_id AND l.kind = 'removed'),
                 ARRAY(SELECT channel_id FROM call_limits l WHERE l.server_id = s.id
                       AND l.user_id = m.user_id AND l.kind = 'camera_stopped'),
                 ARRAY(SELECT channel_id FROM incidents i WHERE i.server_id = s.id
                       AND i.ended_at IS NOT NULL)
             FROM servers s JOIN members m ON m.server_id = s.id
             LEFT JOIN timeouts t ON t.server_id = s.id AND t.user_id = m.user_id
                 AND t.until > clock_timestamp()
             WHERE s.id = $1 AND m.user_id = ANY($2)",
        )
        .bind(server_id)
        .bind(user_ids)
        .fetch_all(&mut *db)
        .await?;
        if found.is_empty() {
            return Ok(HashMap::new());
        }

        let roles: Vec<WithHolders> = sqlx::query_as(concat!(
            "SELECT r.id, r.position, r.permissions, r.always, r.never, r.own_only, r.self_pick, ",
            limit_columns!(),
            ", ARRAY(SELECT mr.user_id FROM member_roles mr WHERE mr.server_id = r.server_id
                       AND mr.role_id = r.id AND mr.user_id = ANY($2)) AS holders
             FROM roles r WHERE r.server_id = $1",
        ))
        .bind(server_id)
        .bind(user_ids)
        .fetch_all(&mut *db)
        .await?;
        let people = found.iter().map(|&(user_id, is_owner, ..)| {
            let held =
                roles.iter().filter(|r| r.role.position == 0 || r.holders.contains(&user_id));
            Person { user_id, is_owner, roles: held.map(|r| r.role.clone()).collect() }
        });
        let known = roles.iter().map(|r| (r.role.id, &r.role)).collect();
        let built = Self::build(db, server_id, people.collect(), &known).await?;
        let all = built.into_iter().zip(found).map(|(mut access, found)| {
            let (user_id, is_owner, until, writes_at, is_read_only, ..) = found;
            let (.., muted_in, removed_from, no_camera_in, over) = found;
            access.over = over;
            if !is_owner {
                access.is_read_only = is_read_only;
                access.server = access.server & !access.closed(access.server);
                access.timed_out_until = until;
                access.writes_at = writes_at;
                if access.only_reads() {
                    access.server = access.server & Permissions::TIMED_OUT;
                }
                access.muted_in = muted_in;
                access.removed_from = removed_from;
                access.no_camera_in = no_camera_in;
            }
            (user_id, access)
        });
        Ok(all.collect())
    }

    /// What a member would have with only these roles, and the one everybody has.
    pub async fn of_roles(
        db: &mut PgConnection,
        server_id: Uuid,
        role_ids: &[Uuid],
    ) -> Result<Self> {
        let roles: Vec<Held> = sqlx::query_as(concat!(
            "SELECT id, position, permissions, always, never, own_only, self_pick, ",
            limit_columns!(),
            " FROM roles WHERE server_id = $1 AND (position = 0 OR id = ANY($2))",
        ))
        .bind(server_id)
        .bind(role_ids)
        .fetch_all(&mut *db)
        .await?;
        // Nobody has the nil id, so no exceptions apply.
        let person = Person { user_id: Uuid::nil(), is_owner: false, roles };
        let built = Self::build(&mut *db, server_id, vec![person], &HashMap::new()).await?;
        let mut access = built.into_iter().next().ok_or(Error::NotFound)?;
        let over = "SELECT channel_id FROM incidents WHERE server_id = $1 AND ended_at IS NOT NULL";
        access.over = sqlx::query_scalar(over).bind(server_id).fetch_all(db).await?;
        Ok(access)
    }

    /// What a member would have who holds this role only in one place, and no other role.
    pub async fn of_role_in(
        db: &mut PgConnection,
        server_id: Uuid,
        place: Place,
        role_id: Uuid,
    ) -> Result<Self> {
        let role: Held = sqlx::query_as(concat!(
            "SELECT id, position, permissions, always, never, own_only, self_pick, ",
            limit_columns!(),
            " FROM roles WHERE server_id = $1 AND id = $2",
        ))
        .bind(server_id)
        .bind(role_id)
        .fetch_one(&mut *db)
        .await?;
        let mut access = Self::of_roles(db, server_id, &[]).await?;
        for place in places_reached(db, place).await? {
            access.hold_in(place, role.clone());
        }
        Ok(access)
    }

    /// In the same order as `people`.
    async fn build(
        db: &mut PgConnection,
        server_id: Uuid,
        people: Vec<Person>,
        known: &HashMap<Uuid, &Held>,
    ) -> Result<Vec<Self>> {
        let mut all: Vec<Self> =
            people.into_iter().map(|person| Self::without_overrides(server_id, person)).collect();
        // The owner is above everything here.
        let mut others: Vec<&mut Self> = all.iter_mut().filter(|a| !a.is_owner).collect();
        if others.is_empty() {
            return Ok(all);
        }
        let ids = |people: &mut dyn Iterator<Item = &Self>| -> Vec<Uuid> {
            people.map(|access| access.user_id).collect()
        };
        let user_ids = ids(&mut others.iter().map(|access| &**access));
        // Overrides change nothing for administrators, but a role held in one place can raise
        // their rank there.
        let limited = || others.iter().map(|a| &**a).filter(|a| a.from_roles != Permissions::ALL);
        let limited_ids = ids(&mut limited());
        let role_ids: HashSet<Uuid> =
            limited().flat_map(|access| access.roles.iter().map(|r| r.id)).collect();
        // Those of each group and channel, and again those of a group for every group in it
        // and every channel that follows it. Last, whether it is a role that someone holds there.
        type Row = (Uuid, Option<Uuid>, Option<Uuid>, Permissions, Permissions, bool);
        let rows: Vec<Row> = sqlx::query_as(
            "WITH mine AS (
                     SELECT channel_id, group_id, role_id, user_id, allow, deny, false AS held
                     FROM overrides
                     WHERE server_id = $1 AND (role_id = ANY($2) OR user_id = ANY($3))
                     UNION ALL
                     SELECT channel_id, group_id, role_id, user_id, 0, 0, true FROM place_roles
                     WHERE server_id = $1 AND user_id = ANY($4)),
                 of_groups AS (
                     SELECT group_id, role_id, user_id, allow, deny, held FROM mine
                     WHERE group_id IS NOT NULL
                     UNION ALL
                     SELECT g.id, o.role_id, o.user_id, o.allow, o.deny, o.held
                     FROM mine o JOIN channel_groups g
                         ON g.parent_id = o.group_id AND g.follows_parent)
                 SELECT channel_id, role_id, user_id, allow, deny, held FROM mine
                 WHERE channel_id IS NOT NULL
                 UNION ALL
                 SELECT group_id, role_id, user_id, allow, deny, held FROM of_groups
                 UNION ALL
                 SELECT c.id, o.role_id, o.user_id, o.allow, o.deny, o.held
                 FROM of_groups o JOIN channels c ON c.group_id = o.group_id AND c.follows_group",
        )
        .bind(server_id)
        .bind(role_ids.into_iter().collect::<Vec<_>>())
        .bind(limited_ids)
        .bind(user_ids)
        .fetch_all(&mut *db)
        .await?;
        for access in &mut others {
            for &(place, role_id, user_id, allow, deny, held) in &rows {
                if held {
                    let role = role_id.and_then(|id| known.get(&id));
                    if let Some(role) = role.filter(|_| user_id == Some(access.user_id)) {
                        access.hold_in(place, (*role).clone());
                    }
                } else if access.from_roles != Permissions::ALL
                    && let Some(layer) = access.layer_of(role_id, user_id)
                {
                    let all = access.no_overrides;
                    access.overrides.entry(place).or_insert(all).add(layer, allow, deny);
                }
            }
        }
        Ok(all)
    }

    fn without_overrides(server_id: Uuid, person: Person) -> Self {
        let Person { user_id, is_owner, roles } = person;
        let all = |of: fn(&Held) -> Permissions| {
            roles.iter().fold(Permissions::NONE, |all, role| all | of(role))
        };
        let (always, never) = (all(|r| r.always), all(|r| r.never));
        let (server, no_overrides) = everywhere(is_owner, all(|r| r.permissions), always, never);
        let highest_role =
            if is_owner { i32::MAX } else { roles.iter().map(Held::rank).max().unwrap_or(0) };
        let limits = if server == Permissions::ALL {
            Limits::NONE
        } else {
            Limits::most_generous(roles.iter().map(|r| &r.limits))
        };
        Self {
            server_id,
            user_id,
            is_owner,
            highest_role,
            server,
            limits,
            timed_out_until: None,
            writes_at: None,
            is_read_only: false,
            muted_in: Vec::new(),
            no_camera_in: Vec::new(),
            removed_from: Vec::new(),
            over: Vec::new(),
            from_roles: server,
            no_overrides,
            overrides: HashMap::new(),
            roles,
            held_in: HashMap::new(),
        }
    }

    /// Adds a role that they hold only in this place.
    fn hold_in(&mut self, place: Uuid, role: Held) {
        let held = self.held_in.entry(place).or_default();
        if held.iter().any(|r| r.id == role.id) {
            return;
        }
        if self.from_roles != Permissions::ALL {
            let layers = self.overrides.entry(place).or_insert(self.no_overrides);
            layers.add_role(role.permissions, role.always, role.never);
        }
        held.push(role);
    }

    /// What they have from roles that all say not to give it to others. One role that lets them
    /// is enough, but not one that they can give themselves: picking it would free them from what
    /// the others say. Nothing for the owner and administrators.
    fn kept(&self, place: Option<Uuid>) -> Permissions {
        if self.from_roles == Permissions::ALL {
            return Permissions::NONE;
        }
        let here = place.and_then(|place| self.held_in.get(&place));
        let (mut kept, mut free) = (Permissions::NONE, Permissions::NONE);
        for role in self.roles.iter().chain(here.into_iter().flatten()) {
            kept = kept | role.own_only;
            if !role.self_pick {
                free = free | (role.permissions & !role.own_only);
            }
        }
        kept & !free
    }

    /// What they may allow, deny and take away in roles: what they have in the server, without
    /// what their roles say not to give to others.
    pub fn grantable(&self) -> Permissions {
        self.server & !self.kept(None)
    }

    /// The same for one channel.
    pub fn grantable_in(&self, channel_id: Uuid) -> Permissions {
        self.channel(channel_id) & !self.kept(Some(channel_id))
    }

    /// The same for a group, where `group` says what they have.
    pub fn grantable_in_group(&self, group_id: Uuid) -> Permissions {
        self.group(group_id) & !self.kept(Some(group_id))
    }

    /// What they may give once a timeout and the like are over, in the server or in one place.
    pub fn lasting_grantable(&self, place: Option<Uuid>) -> Permissions {
        let held = place.map_or(self.from_roles, |place| self.lasting_in(place));
        held & !self.kept(place)
    }

    /// Whether what is theirs can't be taken away by what a role says.
    pub fn is_unrestricted(&self) -> bool {
        self.from_roles == Permissions::ALL
    }

    /// The ids of the roles that they hold in the server, and of those held only in this place.
    pub fn role_ids_in(&self, place: Option<Uuid>) -> Vec<Uuid> {
        let here = place.and_then(|place| self.held_in.get(&place));
        self.roles.iter().chain(here.into_iter().flatten()).map(|role| role.id).collect()
    }

    /// Whether a role of theirs says never about this, in the server or in this place.
    pub fn is_never(&self, place: Option<Uuid>, permission: Permissions) -> bool {
        let layers = place.map_or(self.no_overrides, |place| self.layers(place));
        layers.decides(permission) == Some(Settled::Never)
    }

    /// The position of the highest role that they hold in the server or in this place.
    pub fn rank_in(&self, place: Uuid) -> i32 {
        let here = self.held_in.get(&place).into_iter().flatten().map(Held::rank);
        here.max().unwrap_or(0).max(self.highest_role)
    }

    /// Where an override for this role or person counts for this one. `None` if it is about
    /// someone else.
    fn layer_of(&self, role_id: Option<Uuid>, user_id: Option<Uuid>) -> Option<Layer> {
        let Some(role_id) = role_id else {
            return (user_id == Some(self.user_id)).then_some(Layer::Person);
        };
        let held = self.roles.iter().find(|r| r.id == role_id)?;
        Some(if held.position == 0 { Layer::Everyone } else { Layer::Roles })
    }

    /// What they may do in one channel of this server.
    pub fn channel(&self, channel_id: Uuid) -> Permissions {
        self.at(channel_id)
    }

    /// Whether a timeout, or having just joined, leaves them nothing but reading.
    pub fn only_reads(&self) -> bool {
        self.timed_out_until.is_some() || self.writes_at.is_some()
    }

    /// How many seconds someone who has just joined still has to wait.
    pub fn writes_in(&self) -> Option<i64> {
        let left = self.writes_at? - OffsetDateTime::now_utc();
        Some(left.whole_seconds().max(0) + 1)
    }

    /// Refuses what takes no permission but to read to someone who can only read now. `refusal`
    /// is for a timeout.
    pub fn require_more_than_reading(&self, refusal: &'static str) -> Result<()> {
        if self.timed_out_until.is_some() {
            return Err(Error::Forbidden(refusal));
        }
        self.writes_in().map_or(Ok(()), |seconds| Err(Error::NewHere(seconds)))
    }

    /// Whether someone inside may let them into the call here although they lack `connect`.
    pub fn may_visit(&self, channel_id: Uuid) -> bool {
        self.can_view(channel_id) && !self.only_reads() && !self.is_removed_from(channel_id)
    }

    /// Whether they may be in the call here. `is_let_in` is for someone who was let in for this
    /// visit, in a channel that allows that. Ask this only for joining, staying in, and holding
    /// the keys of the call itself: `channel` never has such a visit, so that it opens nothing
    /// else and can't be passed on.
    pub fn may_be_in_call(&self, channel_id: Uuid, is_let_in: bool) -> bool {
        self.channel(channel_id).contains(Permissions::CONNECT)
            || is_let_in && self.may_visit(channel_id)
    }

    /// What they may do in a channel group, and so in every channel that follows it.
    ///
    /// Someone whose roles do not let them view channels may still manage the group
    /// itself, unless its own overrides keep them out. That was so before groups had
    /// overrides. It does not let them see or change those overrides.
    pub fn group(&self, group_id: Uuid) -> Permissions {
        let layers = self.layers(group_id);
        let settled = layers.decides(Permissions::VIEW_CHANNEL).is_some();
        if self.can_view(group_id) || settled || self.only_reads() {
            return self.at(group_id);
        }
        layers.apply_unseen(self.server) & Permissions::ANY_OF_CHANNELS
    }

    /// Checks one of the permissions to manage channels for a group itself. See `group`.
    pub fn require_managing(&self, group_id: Uuid, permission: Permissions) -> Result<()> {
        if self.group(group_id).contains(permission) {
            return Ok(());
        }
        self.require_in(group_id, permission)
    }

    /// Whether what broke is over, so that nobody can write in its channel.
    fn is_over(&self, channel_id: Uuid) -> bool {
        self.over.contains(&channel_id)
    }

    /// For changes to what a channel holds that need none of `Permissions::CHANGING`. Those that
    /// do are refused by `require_in`, and `require_open` and `require_not_read_only` ask this
    /// too.
    pub fn require_not_over(&self, channel_id: Uuid) -> Result<()> {
        if self.is_over(channel_id) { Err(OVER) } else { Ok(()) }
    }

    fn keeps_quiet(&self, held: Permissions) -> bool {
        self.is_read_only && !held.contains(Permissions::MANAGE_MESSAGES)
    }

    /// What a lockdown takes from someone who would hold these permissions in a place.
    fn closed(&self, held: Permissions) -> Permissions {
        if self.keeps_quiet(held) { held & Permissions::WRITING } else { Permissions::NONE }
    }

    /// Refuses words in a channel that `send_messages` does not cover, such as the title of a
    /// stream, to someone whom a lockdown keeps from writing there.
    pub fn require_open(&self, channel_id: Uuid) -> Result<()> {
        self.require_not_over(channel_id)?;
        let lost = self.closed(self.without_lockdown(channel_id));
        if lost.contains(Permissions::SEND_MESSAGES) { Err(READ_ONLY) } else { Ok(()) }
    }

    /// Refuses what takes no permission but to read, such as a vote, to everyone but moderators
    /// while a lockdown leaves writing to them.
    pub fn require_not_read_only(&self, channel_id: Uuid) -> Result<()> {
        self.require_not_over(channel_id)?;
        if self.keeps_quiet(self.without_lockdown(channel_id)) { Err(READ_ONLY) } else { Ok(()) }
    }

    /// The same for what the whole server sees.
    pub fn require_server_not_read_only(&self) -> Result<()> {
        if self.keeps_quiet(self.from_roles) { Err(READ_ONLY) } else { Ok(()) }
    }

    fn layers(&self, place: Uuid) -> Layers {
        self.overrides.get(&place).copied().unwrap_or(self.no_overrides)
    }

    /// What they may do in a channel or group once a timeout, a mute and the like are over.
    pub fn lasting_in(&self, place: Uuid) -> Permissions {
        if self.from_roles == Permissions::ALL {
            return Permissions::ALL;
        }
        self.layers(place).apply(self.from_roles)
    }

    /// Only for the id of a channel or group that is known to be in this server.
    fn at(&self, place: Uuid) -> Permissions {
        let held = self.without_lockdown(place);
        let left = held & !self.closed(held);
        if self.is_over(place) { left & !Permissions::CHANGING } else { left }
    }

    fn without_lockdown(&self, place: Uuid) -> Permissions {
        let held = self.lasting_in(place);
        if self.only_reads() {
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
        if self.has_camera_stopped_in(place) {
            lost = lost | Permissions::USE_CAMERA;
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

    pub fn has_camera_stopped_in(&self, channel_id: Uuid) -> bool {
        self.no_camera_in.contains(&channel_id)
    }

    pub fn is_removed_from(&self, channel_id: Uuid) -> bool {
        self.removed_from.contains(&channel_id)
    }

    /// What settles one permission in a channel, using the same data as `channel`.
    pub fn reason(&self, channel_id: Uuid, permission: Permissions) -> Reason {
        let saying = |of: fn(&Held) -> Permissions, wanted| -> Vec<Uuid> {
            self.roles.iter().filter(|r| of(r).contains(wanted)).map(|r| r.id).collect()
        };
        // The same with the roles that they hold only here.
        let saying_here = |of: fn(&Held) -> Permissions, wanted| -> Vec<Uuid> {
            let here = self.held_in.get(&channel_id).into_iter().flatten();
            let here = here.filter(|r| of(r).contains(wanted)).map(|r| r.id);
            let mut all = saying(of, wanted);
            all.extend(here.filter(|id| !self.has_role(*id)));
            all
        };
        if Permissions::CHANGING.contains(permission)
            && self.is_over(channel_id)
            && self.without_lockdown(channel_id).contains(permission)
        {
            return Reason::Closed;
        }
        if self.is_owner {
            return Reason::Owner;
        }
        if self.only_reads()
            && !Permissions::TIMED_OUT.contains(permission)
            && self.can_view(channel_id)
        {
            return match self.timed_out_until {
                Some(_) => Reason::Timeout,
                None => Reason::NewHere,
            };
        }
        if self.closed(self.without_lockdown(channel_id)).contains(permission) {
            return Reason::Lockdown;
        }
        if self.can_view(channel_id) {
            if permission == Permissions::SPEAK && self.is_muted_in(channel_id) {
                return Reason::Muted;
            }
            if permission == Permissions::USE_CAMERA && self.has_camera_stopped_in(channel_id) {
                return Reason::CameraStopped;
            }
            if permission == Permissions::WHISPER && !self.muted_in.is_empty() {
                return Reason::Muted;
            }
            if permission == Permissions::CONNECT && self.is_removed_from(channel_id) {
                return Reason::Removed;
            }
        }
        if self.from_roles == Permissions::ALL {
            return Reason::Administrator(saying(|r| r.permissions, Permissions::ADMINISTRATOR));
        }
        if permission != Permissions::VIEW_CHANNEL && !self.can_view(channel_id) {
            return Reason::CannotView;
        }
        match self.layers(channel_id).decides(permission) {
            Some(Settled::Never) => Reason::Never(saying_here(|r| r.never, permission)),
            Some(Settled::Always) => Reason::Always(saying_here(|r| r.always, permission)),
            Some(Settled::By(Layer::HeldHere, _)) => {
                let here = self.held_in.get(&channel_id).into_iter().flatten();
                let here = here.filter(|r| r.permissions.contains(permission));
                Reason::HeldHere(here.map(|r| r.id).collect())
            }
            Some(Settled::By(layer, _)) => Reason::Override(layer),
            None => Reason::Roles(saying(|r| r.permissions, permission)),
        }
    }

    pub fn has_role(&self, role_id: Uuid) -> bool {
        self.roles.iter().any(|r| r.id == role_id)
    }

    /// The roles that settle a limit of theirs. None of them means that they have no limit.
    pub fn limited_by(&self, limit: Limit) -> Vec<Uuid> {
        let Some(most) = self.limits.get(limit) else { return vec![] };
        self.roles.iter().filter(|r| r.limits.get(limit) == Some(most)).map(|r| r.id).collect()
    }

    /// What they may do in the server as a whole once a timeout is over.
    pub fn lasting(&self) -> Permissions {
        self.from_roles
    }

    /// How much of something they may do anywhere in the server, once a timeout is over.
    fn reach(&self, limit: Limit) -> i64 {
        let allows = |held: Permissions| held.contains(limit.permission());
        let allowed = allows(self.from_roles)
            || self.overrides.values().any(|layers| allows(layers.apply(self.from_roles)));
        if allowed { self.limits.get(limit).unwrap_or(i64::MAX) } else { 0 }
    }

    /// Checks that a change by this person let nobody do more than they may do themselves.
    /// `before` and `after` are the same people. Taking away a role that limits someone can do
    /// that as well as giving one.
    pub fn require_nobody_lifted(
        &self,
        before: &HashMap<Uuid, Self>,
        after: &HashMap<Uuid, Self>,
    ) -> Result<()> {
        let lifted = |limit: Limit| {
            after.iter().any(|(id, now)| {
                let reach = now.reach(limit);
                !self.limits.allow(limit, reach)
                    && before.get(id).is_none_or(|before| before.reach(limit) < reach)
            })
        };
        if Limit::ALL.iter().any(|limit| lifted(*limit)) {
            return Err(Error::Forbidden(
                "That would let someone do more than your own limits allow you.",
            ));
        }
        Ok(())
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

    /// Says so if they would have this, but for having just joined.
    fn require_not_new(&self, held: Permissions, permission: Permissions) -> Result<()> {
        let is_the_reason = self.timed_out_until.is_none()
            && held.contains(permission)
            && !Permissions::TIMED_OUT.contains(permission);
        match self.writes_in() {
            Some(seconds) if is_the_reason => Err(Error::NewHere(seconds)),
            _ => Ok(()),
        }
    }

    pub fn require(&self, permission: Permissions) -> Result<()> {
        self.require_not_new(self.from_roles, permission)?;
        let lost = self.closed(self.from_roles);
        let is_the_reason = lost.has_any(permission) && self.from_roles.contains(permission);
        if is_the_reason && self.timed_out_until.is_none() {
            return Err(READ_ONLY);
        }
        require(self.server, permission)
    }

    /// Refuses a save for a world to someone who may not write for a while, and during a
    /// lockdown to everyone but moderators and those who may edit the shelf. To see the world is
    /// all that it takes otherwise.
    pub fn require_sharing(&self) -> Result<()> {
        if self.timed_out_until.is_some() {
            return Err(Error::Forbidden("You can't do that during a timeout."));
        }
        let goes_on = self.server.contains(Permissions::EDIT_SHELF);
        if self.keeps_quiet(self.from_roles) && !goes_on { Err(READ_ONLY) } else { Ok(()) }
    }

    /// Checks a permission in a channel or group of this server. Fails with `NotFound`
    /// when they cannot see it at all.
    pub fn require_in(&self, place: Uuid, permission: Permissions) -> Result<()> {
        let held = self.at(place);
        if !held.contains(Permissions::VIEW_CHANNEL) {
            return Err(Error::NotFound);
        }
        self.require_not_new(self.lasting_in(place), permission)?;
        if !held.contains(permission) && self.without_lockdown(place).contains(permission) {
            let is_over = self.is_over(place) && permission.has_any(Permissions::CHANGING);
            return Err(if is_over { OVER } else { READ_ONLY });
        }
        require(held, permission)
    }

    /// Checks that they have these permissions in every channel, whatever its overrides say.
    pub fn require_always(&self, permissions: Permissions) -> Result<()> {
        let everywhere =
            self.from_roles == Permissions::ALL || self.no_overrides.always().contains(permissions);
        if everywhere {
            return Ok(());
        }
        Err(Error::Forbidden(
            "This role always allows something in every channel, and yours do not.",
        ))
    }

    /// The same for one channel or group. Leaves out what can't be set for a channel.
    pub fn require_always_in(&self, place: Uuid, permissions: Permissions) -> Result<()> {
        let wanted = permissions & Permissions::CHANNEL;
        if self.from_roles == Permissions::ALL || self.layers(place).always().contains(wanted) {
            return Ok(());
        }
        Err(Error::Forbidden("This role always allows something here, and yours do not."))
    }

    /// People can only change roles and members below their own highest role.
    pub fn require_above(&self, position: i32) -> Result<()> {
        require_rank(self.highest_role, position)
    }

    /// The same for an action in one channel or group, where roles held only there count too.
    pub fn require_above_in(&self, place: Uuid, position: i32) -> Result<()> {
        require_rank(self.rank_in(place), position)
    }

    /// Whether that person ranks below this one in one channel, where roles held only there count too.
    pub fn is_above_in(&self, place: Uuid, other: &Self) -> bool {
        !other.is_owner && self.rank_in(place) > other.rank_in(place)
    }

    /// Checks that `target` ranks below this person. Someone who is not a member ranks
    /// like a member without roles, so that leaving never makes anything easier.
    pub async fn require_above_member(&self, db: &mut PgConnection, target: Uuid) -> Result<()> {
        match Self::find(db, self.server_id, target).await? {
            Some(other) if other.is_owner => Err(Error::Forbidden("Nobody ranks above the owner.")),
            other => self.require_above(other.map_or(0, |other| other.highest_role)),
        }
    }

    /// The same for an action in one place. One in a group reaches whatever follows it, the target must not rank higher in any of those either.
    pub async fn require_above_member_in(
        &self,
        db: &mut PgConnection,
        place: Place,
        target: Uuid,
    ) -> Result<()> {
        let Some(other) = Self::find(db, self.server_id, target).await? else {
            return self.require_above_in(place.id(), 0);
        };
        if other.is_owner {
            return Err(Error::Forbidden("Nobody ranks above the owner."));
        }
        let reached = places_reached(db, place).await?;
        let rank = reached.into_iter().map(|id| other.rank_in(id)).max().unwrap_or(0);
        self.require_above_in(place.id(), rank)
    }
}

/// The ids of the channel or group itself and, for a group, of the groups and channels that
/// follow it, also those that do so by way of an inner group.
async fn places_reached(db: &mut PgConnection, place: Place) -> Result<Vec<Uuid>> {
    let Place::Group(id) = place else { return Ok(vec![place.id()]) };
    let all = sqlx::query_scalar(
        "WITH reached AS (
             SELECT id FROM channel_groups WHERE id = $1 OR (parent_id = $1 AND follows_parent))
         SELECT id FROM reached
         UNION ALL
         SELECT c.id FROM channels c JOIN reached g ON g.id = c.group_id WHERE c.follows_group",
    )
    .bind(id)
    .fetch_all(db)
    .await?;
    Ok(all)
}

fn require_rank(rank: i32, position: i32) -> Result<()> {
    if rank > position {
        Ok(())
    } else {
        Err(Error::Forbidden("That needs a higher role than yours."))
    }
}

pub enum Reason {
    /// Nobody can write in the channel, whoever they are.
    Closed,
    Owner,
    /// These roles make them an administrator.
    Administrator(Vec<Uuid>),
    CannotView,
    /// A moderator muted them, or took them out of the call.
    Muted,
    CameraStopped,
    Removed,
    /// They are timed out, whatever else would apply.
    Timeout,
    /// They have just joined, and can only read at first.
    NewHere,
    /// Only moderators can write now.
    Lockdown,
    /// These roles say never.
    Never(Vec<Uuid>),
    /// These roles say always.
    Always(Vec<Uuid>),
    Override(Layer),
    /// These roles allow it, which they hold only here.
    HeldHere(Vec<Uuid>),
    /// These roles allow it. None of them means that it was never given.
    Roles(Vec<Uuid>),
}

/// What someone may do in the server as a whole, from what their roles add up to, and what
/// counts in a channel without overrides. Never and always change nothing for the owner and
/// administrators.
pub fn everywhere(
    is_owner: bool,
    roles: Permissions,
    always: Permissions,
    never: Permissions,
) -> (Permissions, Layers) {
    if is_owner || roles.contains(Permissions::ADMINISTRATOR) {
        (Permissions::ALL, Layers::default())
    } else {
        (roles & !never, Layers::new(always, never))
    }
}

/// Nobody can give away, or take away, a permission they lack.
pub fn require_grantable(held: Permissions, changed: Permissions) -> Result<()> {
    if held.contains(changed) {
        Ok(())
    } else {
        Err(Error::Forbidden(
            "You can only change permissions that you have and may give to others.",
        ))
    }
}

/// For a request that can change several things: `needed` is what its changes take. One that
/// changes nothing takes any one of `any`.
pub fn require_changes(held: Permissions, needed: Permissions, any: Permissions) -> Result<()> {
    if needed.is_empty() && !held.has_any(any) { require(held, any) } else { require(held, needed) }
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

#[cfg(test)]
mod tests {
    use sqlx::{AssertSqlSafe, PgPool, query, raw_sql};

    use super::*;

    const SERVER: Uuid = Uuid::from_u128(1);
    const EVERYONE: Uuid = Uuid::from_u128(10);
    const HOST: Uuid = Uuid::from_u128(11);
    const ADMIN: Uuid = Uuid::from_u128(12);
    /// Only hosts and the guest see the group, and `INSIDE`, which follows it.
    const GROUP: Uuid = Uuid::from_u128(20);
    const INSIDE: Uuid = Uuid::from_u128(21);
    const OPEN: Uuid = Uuid::from_u128(22);
    const OWNER: Uuid = Uuid::from_u128(30);
    const AN_ADMIN: Uuid = Uuid::from_u128(31);
    const A_HOST: Uuid = Uuid::from_u128(32);
    const GUEST: Uuid = Uuid::from_u128(33);
    const PLAIN: Uuid = Uuid::from_u128(34);
    const SHUT_OUT: Uuid = Uuid::from_u128(35);
    const TIMED_OUT: Uuid = Uuid::from_u128(36);
    const MUTED: Uuid = Uuid::from_u128(37);
    const REMOVED: Uuid = Uuid::from_u128(38);
    const STRANGER: Uuid = Uuid::from_u128(39);
    const PEOPLE: [Uuid; 10] =
        [OWNER, AN_ADMIN, A_HOST, GUEST, PLAIN, SHUT_OUT, TIMED_OUT, MUTED, REMOVED, STRANGER];

    const VIEW: Permissions = Permissions::VIEW_CHANNEL;

    fn usual() -> Permissions {
        VIEW | Permissions::CONNECT | Permissions::SPEAK | Permissions::WHISPER
    }

    async fn run(db: &PgPool, sql: String) {
        raw_sql(AssertSqlSafe(sql)).execute(db).await.unwrap();
    }

    async fn exception(
        db: &PgPool,
        (channel, group): (Option<Uuid>, Option<Uuid>),
        (role, user): (Option<Uuid>, Option<Uuid>),
        (allow, deny): (Permissions, Permissions),
    ) {
        query("INSERT INTO overrides VALUES ($1, $2, $3, $4, $5, $6, $7)")
            .bind(SERVER)
            .bind(channel)
            .bind(group)
            .bind(role)
            .bind(user)
            .bind(allow)
            .bind(deny)
            .execute(db)
            .await
            .unwrap();
    }

    async fn set_up(db: &PgPool) {
        for id in PEOPLE {
            run(db, format!("INSERT INTO users VALUES ('{id}', '{id}', '', '')")).await;
        }
        run(db, format!("INSERT INTO servers VALUES ('{SERVER}', '', '{OWNER}')")).await;
        for id in PEOPLE.into_iter().filter(|id| *id != STRANGER) {
            run(
                db,
                format!(
                    "INSERT INTO members (server_id, user_id, joined_seq)
                         VALUES ('{SERVER}', '{id}', 0)"
                ),
            )
            .await;
        }
        let roles =
            [(EVERYONE, usual()), (HOST, Permissions::NONE), (ADMIN, Permissions::ADMINISTRATOR)];
        for (position, (id, permissions)) in (0i32..).zip(roles) {
            query(
                "INSERT INTO roles (id, server_id, name, position, permissions)
                     VALUES ($1, $2, '', $3, $4)",
            )
            .bind(id)
            .bind(SERVER)
            .bind(position)
            .bind(permissions)
            .execute(db)
            .await
            .unwrap();
        }
        run(
            db,
            format!(
                "INSERT INTO member_roles (server_id, user_id, role_id) VALUES
                     ('{SERVER}', '{AN_ADMIN}', '{ADMIN}'), ('{SERVER}', '{A_HOST}', '{HOST}');
                 INSERT INTO channel_groups (id, server_id, name, position)
                     VALUES ('{GROUP}', '{SERVER}', '', 0);
                 INSERT INTO channels
                     (id, server_id, name, topic, position, kind, group_id, follows_group) VALUES
                     ('{INSIDE}', '{SERVER}', '', '', 0, 'voice', '{GROUP}', true),
                     ('{OPEN}', '{SERVER}', '', '', 1, 'voice', NULL, false);
                 INSERT INTO timeouts (server_id, user_id, reason, until) VALUES
                     ('{SERVER}', '{TIMED_OUT}', '', now() + interval '1 hour'),
                     ('{SERVER}', '{PLAIN}', '', now() - interval '1 hour');
                 INSERT INTO call_limits (server_id, channel_id, user_id, kind) VALUES
                     ('{SERVER}', '{OPEN}', '{MUTED}', 'muted'),
                     ('{SERVER}', '{OPEN}', '{REMOVED}', 'removed')"
            ),
        )
        .await;
        let group = (None, Some(GROUP));
        let (allow, deny) = ((VIEW, Permissions::NONE), (Permissions::NONE, VIEW));
        exception(db, group, (Some(EVERYONE), None), deny).await;
        exception(db, group, (Some(HOST), None), allow).await;
        exception(db, group, (None, Some(GUEST)), allow).await;
        exception(db, (Some(OPEN), None), (None, Some(SHUT_OUT)), deny).await;
    }

    #[sqlx::test]
    async fn people_looked_up_together_keep_their_own_permissions(db: PgPool) {
        set_up(&db).await;
        let mut db = db.acquire().await.unwrap();
        let all = Access::find_all(&mut db, SERVER, &PEOPLE).await.unwrap();

        let (none, everything) = (Permissions::NONE, Permissions::ALL);
        let silent = !(Permissions::SPEAK | Permissions::WHISPER);
        // What each may do in the open channel, and in the one inside the group.
        let expected = [
            (OWNER, everything, everything),
            (AN_ADMIN, everything, everything),
            (A_HOST, usual(), usual()),
            (GUEST, usual(), usual()),
            (PLAIN, usual(), none),
            (SHUT_OUT, none, none),
            (TIMED_OUT, VIEW, none),
            (MUTED, usual() & silent, none),
            (REMOVED, usual() & !Permissions::CONNECT, none),
        ];
        assert_eq!(all.len(), expected.len(), "a stranger is left out");
        for (person, open, inside) in expected {
            let access = &all[&person];
            assert_eq!(access.user_id, person);
            assert_eq!(access.is_owner, person == OWNER);
            assert_eq!(access.channel(OPEN), open, "{person} in the open channel");
            assert_eq!(access.channel(INSIDE), inside, "{person} inside the group");
            assert_eq!(access.can_view(GROUP), inside.contains(VIEW), "{person} and the group");
        }
        assert_eq!(all[&A_HOST].highest_role, 1);
        assert_eq!(all[&PLAIN].highest_role, 0);
        assert!(all[&A_HOST].has_role(HOST) && !all[&GUEST].has_role(HOST));

        assert!(Access::find(&mut db, SERVER, STRANGER).await.unwrap().is_none());
        assert!(Access::find_all(&mut db, SERVER, &[]).await.unwrap().is_empty());
        assert!(Access::find_all(&mut db, OPEN, &PEOPLE).await.unwrap().is_empty());
    }

    #[sqlx::test]
    async fn taking_a_right_away_counts_for_that_person_at_once(db: PgPool) {
        set_up(&db).await;
        let look = async || {
            let mut db = db.acquire().await.unwrap();
            let pair = [A_HOST, GUEST];
            let all = Access::find_all(&mut db, SERVER, &pair).await.unwrap();
            pair.map(|id| all.get(&id).is_some_and(|access| access.can_view(INSIDE)))
        };
        assert_eq!(look().await, [true, true]);
        run(&db, format!("DELETE FROM overrides WHERE user_id = '{GUEST}'")).await;
        assert_eq!(look().await, [true, false]);
        run(&db, format!("DELETE FROM member_roles WHERE user_id = '{A_HOST}'")).await;
        assert_eq!(look().await, [false, false]);
        run(&db, format!("INSERT INTO member_roles VALUES ('{SERVER}', '{GUEST}', '{HOST}')"))
            .await;
        assert_eq!(look().await, [false, true]);
        run(&db, format!("DELETE FROM members WHERE user_id = '{GUEST}'")).await;
        assert_eq!(look().await, [false, false]);
    }

    /// Splitting the broad permissions must leave everyone with exactly the access they had,
    /// and every part must follow the broad permission that it came from.
    #[sqlx::test(migrations = false)]
    async fn splitting_permissions_changes_nobodys_access(db: PgPool) {
        // On GitHub a new database has all tables already. See `empty` in tests/api/common.rs.
        run(&db, "DROP SCHEMA public CASCADE; CREATE SCHEMA public".into()).await;
        let (before, after): (Vec<_>, Vec<_>) =
            crate::MIGRATOR.iter().filter(|m| m.version <= 31).partition(|m| m.version < 31);
        // `Access` reads these columns and tables, which came later and are empty at first.
        let read = [44, 49, 79, 83, 85, 105, 109, 121, 122, 124];
        let later = crate::MIGRATOR.iter().filter(|m| read.contains(&m.version));
        for migration in before.into_iter().chain(later) {
            raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
        }
        set_up(&db).await;
        let look = async || {
            let mut db = db.acquire().await.unwrap();
            Access::find_all(&mut db, SERVER, &PEOPLE).await.unwrap()
        };
        const LAST_OLD: u32 = 21;
        let old: Vec<Permissions> = Permissions::ALL.each().map(|(p, _)| p).take(22).collect();
        assert_eq!(old[LAST_OLD as usize], Permissions::PRIORITY_SPEAKER);
        let old_ones = old.iter().fold(Permissions::NONE, |all, p| all | *p);
        // Added since, by migrations of their own.
        let later =
            Permissions::MANAGE_EMOJI | Permissions::TURN_OFF_BANNERS | Permissions::EDIT_WELCOME;
        let parts = Permissions::PARTS.map(|(broad, parts)| (broad, parts & !later));

        // Different settings each time, the same in every run.
        let mut state = 1u64;
        let mut pick = |from: Permissions, one_in: u64| {
            old.iter().skip(1).fold(Permissions::NONE, |all, p| {
                state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
                let chosen = (state >> 33).is_multiple_of(one_in) && from.contains(*p);
                if chosen { all | *p } else { all }
            })
        };
        let in_channels = Permissions::CHANNEL & old_ones;
        let place = |place| if place == OPEN { (Some(OPEN), None) } else { (None, Some(GROUP)) };
        for round in 0..40 {
            run(&db, "DROP FUNCTION IF EXISTS may_use_join_sound; DELETE FROM overrides".into())
                .await;
            let view = if round % 4 == 0 { Permissions::NONE } else { VIEW };
            for (role, allowed) in [(EVERYONE, view | pick(old_ones, 2)), (HOST, pick(old_ones, 3))]
            {
                query("UPDATE roles SET permissions = $2 WHERE id = $1")
                    .bind(role)
                    .bind(allowed)
                    .execute(&db)
                    .await
                    .unwrap();
            }
            for (id, subject) in [OPEN, GROUP].into_iter().flat_map(|id| {
                [
                    (Some(EVERYONE), None),
                    (Some(HOST), None),
                    (None, Some(GUEST)),
                    (None, Some(PLAIN)),
                ]
                .map(|subject| (id, subject))
            }) {
                let allow = pick(in_channels, 4);
                let deny = pick(in_channels & !allow, 5);
                if !(allow | deny).is_empty() {
                    exception(&db, place(id), subject, (allow, deny)).await;
                }
            }

            let was = look().await;
            for migration in &after {
                raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
            }
            let is = look().await;
            assert_eq!(is.len(), was.len());
            for (person, is) in &is {
                let was = &was[person];
                for (what, was, is, settable) in [
                    ("server", was.server, is.server, Permissions::ALL),
                    ("open", was.channel(OPEN), is.channel(OPEN), Permissions::CHANNEL),
                    ("inside", was.channel(INSIDE), is.channel(INSIDE), Permissions::CHANNEL),
                    ("group", was.group(GROUP), is.group(GROUP), Permissions::CHANNEL),
                ] {
                    let about = format!("round {round}, {person}, {what}");
                    assert_eq!(is & old_ones, was & old_ones, "{about}");
                    for (broad, parts) in parts {
                        // Pinning, and giving roles in a channel, came later.
                        let mut parts = parts & settable & !Permissions::PIN_MESSAGES;
                        if settable == Permissions::CHANNEL {
                            parts = parts & !Permissions::GIVE_ROLES;
                        }
                        let expected = if was.contains(broad) { parts } else { Permissions::NONE };
                        assert_eq!(is & parts, expected, "{about}");
                    }
                }
                let recorded = was.channel(OPEN).contains(Permissions::CONNECT);
                assert!(!recorded || is.channel(OPEN).contains(Permissions::RECORD_CALLS));
            }
        }
    }
}
