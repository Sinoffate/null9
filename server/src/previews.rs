//! Shows what permissions lead to: why someone may do something, what others see, and
//! what a change would do before it is saved.
//!
//! Nothing here may name or count a channel that the person asking cannot see.

use std::collections::{BTreeMap, BTreeSet, HashMap};

use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Deserializer, Serialize, de};
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, Postgres, Transaction};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access, Reason, everywhere},
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path, Query},
    layers::Layer,
    overrides::{self, Place},
    permissions::Permissions,
    place_roles::Settings,
    protection::{self, Act, Protection},
    role_givers,
    role_limits::{Limit, Limits},
    roles::{self, Role},
};

type State = axum::extract::State<App>;

/// How many people a trial run names.
const PEOPLE: usize = 200;

/// One permission, and what settled it.
#[derive(Serialize)]
pub struct Explanation {
    permission: &'static str,
    allowed: bool,
    decided_by: &'static str,
    /// The roles, or the roles in an override, that led to this.
    role_ids: Vec<Uuid>,
    /// Whether they may give it to others here, as far as their roles go. They also need a
    /// permission to change roles or overrides.
    may_give: bool,
}

/// A role of theirs that says who may act on them.
#[derive(Serialize)]
pub struct ExplainedProtection {
    role_id: Uuid,
    /// For each act, the roles whose people may do it.
    protection: Protection,
}

#[derive(Serialize)]
pub struct Explained {
    /// The group whose overrides these are, if they are not the channel's own.
    group_id: Option<Uuid>,
    permissions: Vec<Explanation>,
    /// Those of their roles, which are the same in every channel.
    limits: Vec<ExplainedLimit>,
    /// Whoever acts on them has to be allowed by each of these, or be an administrator.
    protected_by: Vec<ExplainedProtection>,
    /// The roles that they may hand out because those name a role of theirs.
    hands_out: Vec<Uuid>,
}

/// The most that someone may do of one thing, and the roles that settle it.
#[derive(Serialize)]
pub struct ExplainedLimit {
    limit: &'static str,
    /// None means that only the server's own limit applies.
    most: Option<i64>,
    role_ids: Vec<Uuid>,
}

/// Why someone may or may not do each thing in a channel.
pub async fn explain(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Explained>> {
    // One transaction, so that the answer and its reasons cannot disagree.
    let mut tx = snapshot(&app).await?;
    let access = access::for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::EXPLAIN_ACCESS)?;
    let person = Access::load(&mut tx, access.server_id, user_id).await?;
    let everyone = roles::everyone(&mut tx, access.server_id).await?;
    let overrides = overrides::in_force(&mut tx, channel_id).await?;
    let group_id = overrides::followed_group(&mut tx, channel_id).await?;

    let grantable = person.grantable_in(channel_id);
    let permissions = Permissions::CHANNEL
        .each()
        .map(|(permission, name)| {
            let allowed = person.channel(channel_id).contains(permission);
            let (decided_by, role_ids) = match person.reason(channel_id, permission) {
                Reason::Closed => ("closed", vec![]),
                Reason::Owner => ("owner", vec![]),
                Reason::Administrator(roles) => ("administrator", roles),
                Reason::CannotView => ("cannot_view", vec![]),
                Reason::Timeout => ("timeout", vec![]),
                Reason::NewHere => ("new_here", vec![]),
                Reason::Lockdown => ("lockdown", vec![]),
                Reason::Muted => ("mute", vec![]),
                Reason::CameraStopped => ("camera_stop", vec![]),
                Reason::Removed => ("removal", vec![]),
                Reason::Never(roles) => ("never", roles),
                Reason::Always(roles) => ("always", roles),
                Reason::Roles(roles) => ("roles", roles),
                Reason::HeldHere(roles) => ("role_held_here", roles),
                Reason::Override(layer) => {
                    let involved = overrides
                        .iter()
                        .filter(|o| {
                            let about = o.layer(user_id, everyone, |id| person.has_role(id));
                            let says = if allowed { o.allow } else { o.deny };
                            about == Some(layer) && says.contains(permission)
                        })
                        .filter_map(|o| o.role_id);
                    let decided_by = match layer {
                        Layer::Everyone => "override_for_everyone",
                        // Those say nothing in an override.
                        Layer::Roles | Layer::HeldHere => "override_for_roles",
                        Layer::Person => "override_for_person",
                    };
                    (decided_by, involved.collect())
                }
            };
            let may_give = grantable.contains(permission);
            Explanation { permission: name, allowed, decided_by, role_ids, may_give }
        })
        .collect();
    let limits = Limit::ALL.iter().map(|&limit| ExplainedLimit {
        limit: limit.name(),
        most: person.limits.get(limit),
        role_ids: person.limited_by(limit),
    });
    // Nothing binds who may act on the owner, because nobody may.
    let protecting = if person.is_owner {
        vec![]
    } else {
        protection::protecting(&mut tx, access.server_id, &[user_id], Some(channel_id)).await?
    };
    let protected_by = protecting
        .into_iter()
        .map(|one| ExplainedProtection { role_id: one.role_id, protection: one.protection });
    let hands_out = hands_out(&mut tx, &person).await?;
    Ok(Json(Explained {
        group_id,
        permissions,
        limits: limits.collect(),
        protected_by: protected_by.collect(),
        hands_out,
    }))
}

/// The roles that someone may give in the whole server because they are named for it.
async fn hands_out(db: &mut PgConnection, person: &Access) -> Result<Vec<Uuid>> {
    let roles = roles::all(db, person.server_id).await?;
    let named = roles.into_iter().filter(|role| role_givers::is_named(person, role));
    Ok(named.map(|role| role.id).collect())
}

/// Roles that someone could have together, separated by commas in an address.
pub struct RoleIds(Vec<Uuid>);

impl<'de> Deserialize<'de> for RoleIds {
    fn deserialize<D: Deserializer<'de>>(d: D) -> std::result::Result<Self, D::Error> {
        let ids = String::deserialize(d)?;
        let ids = ids.split(',').map(|id| id.parse().map_err(de::Error::custom));
        ids.collect::<std::result::Result<_, _>>().map(Self)
    }
}

impl RoleIds {
    /// Checks that all of them are roles of this server that rank below this person.
    async fn require_below(&self, db: &mut PgConnection, access: &Access) -> Result<()> {
        let roles = roles::all(db, access.server_id).await?;
        for id in &self.0 {
            let role = roles.iter().find(|role| role.id == *id).ok_or(Error::NotFound)?;
            access.require_above(role.position)?;
        }
        Ok(())
    }
}

#[derive(Deserialize)]
pub struct Whom {
    role_id: Option<Uuid>,
    /// As if someone had all of these.
    role_ids: Option<RoleIds>,
    user_id: Option<Uuid>,
    /// With a role: as if someone held it only in this channel or group.
    channel_id: Option<Uuid>,
    group_id: Option<Uuid>,
}

#[derive(Serialize)]
pub struct Seen {
    permissions: Permissions,
    /// Those of `permissions` that they may not give to others.
    own_only: Permissions,
    /// The roles that they may hand out because those name a role of theirs.
    hands_out: Vec<Uuid>,
    limits: Limits,
    channels: Vec<SeenChannel>,
}

#[derive(Serialize)]
pub struct SeenChannel {
    id: Uuid,
    permissions: Permissions,
}

/// What a role or person ranked below the caller can see and do.
pub async fn see_as(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(whom): Query<Whom>,
) -> Result<Json<Seen>> {
    let mut tx = snapshot(&app).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::EXPLAIN_ACCESS)?;
    let place = match (whom.channel_id, whom.group_id) {
        (None, None) => None,
        (Some(id), None) => Some(Place::Channel(id)),
        (None, Some(id)) => Some(Place::Group(id)),
        _ => return invalid("Choose either a channel_id or a group_id."),
    };
    let other = match (whom.role_id, whom.role_ids, whom.user_id) {
        (Some(id), None, None) => {
            let role = roles::find(&mut tx, server_id, id).await?;
            access.require_above(role.position)?;
            match place {
                None => Access::of_roles(&mut tx, server_id, &[id]).await?,
                Some(place) => {
                    place.require_in(&mut tx, server_id).await?;
                    access.require_in(place.id(), Permissions::VIEW_CHANNEL)?;
                    if role.position == 0 {
                        return invalid("Everyone already has that role.");
                    }
                    Access::of_role_in(&mut tx, server_id, place, id).await?
                }
            }
        }
        (None, _, _) if place.is_some() => {
            return invalid("A channel_id or group_id goes with a role_id.");
        }
        (None, Some(roles), None) => {
            roles.require_below(&mut tx, &access).await?;
            Access::of_roles(&mut tx, server_id, &roles.0).await?
        }
        (None, None, Some(id)) => {
            let person = Access::load(&mut tx, server_id, id).await?;
            access.require_above_member(&mut tx, id).await?;
            person
        }
        _ => return invalid("Choose either a role_id, role_ids or a user_id."),
    };
    let visible = access.visible_channels(&mut tx).await?;
    Ok(Json(Seen::by(&mut tx, &other, &visible).await?))
}

impl Seen {
    /// Out of `channels`, which are those that the person asking can see.
    async fn by(db: &mut PgConnection, other: &Access, channels: &[Uuid]) -> Result<Self> {
        let seen = channels.iter().copied().filter(|id| other.can_view(*id));
        Ok(Self {
            permissions: other.server,
            own_only: other.server & !other.grantable(),
            hands_out: hands_out(db, other).await?,
            limits: other.limits,
            channels: seen.map(|id| SeenChannel { id, permissions: other.channel(id) }).collect(),
        })
    }
}

/// What someone with some roles sees before a change that is only tried, to compare with what
/// they see after it.
pub struct Looking {
    server_id: Uuid,
    roles: RoleIds,
    /// Those that the person asking sees without the change, so that trying one shows no others.
    channels: Vec<Uuid>,
    before: Seen,
}

impl Looking {
    /// Call it before the change. Takes what `see_as` takes.
    async fn start(
        db: &mut PgConnection,
        access: &Access,
        see_as: Option<RoleIds>,
        dry_run: bool,
    ) -> Result<Option<Self>> {
        let Some(roles) = see_as else { return Ok(None) };
        if !dry_run {
            return invalid("see_as goes with dry_run=true.");
        }
        access.require(Permissions::EXPLAIN_ACCESS)?;
        roles.require_below(db, access).await?;
        let channels = access.visible_channels(db).await?;
        let other = Access::of_roles(db, access.server_id, &roles.0).await?;
        let before = Seen::by(db, &other, &channels).await?;
        Ok(Some(Self { server_id: access.server_id, roles, channels, before }))
    }
}

#[derive(Serialize)]
pub struct Compared {
    before: Seen,
    after: Seen,
}

/// Call it after the change, and before undoing it.
pub async fn compare(db: &mut PgConnection, looking: Option<Looking>) -> Result<Option<Compared>> {
    let Some(Looking { server_id, roles, channels, before }) = looking else { return Ok(None) };
    let other = Access::of_roles(db, server_id, &roles.0).await?;
    let after = Seen::by(db, &other, &channels).await?;
    Ok(Some(Compared { before, after }))
}

/// Everything read in it is from the same moment.
async fn snapshot(app: &App) -> Result<Transaction<'static, Postgres>> {
    Ok(app.db.begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY").await?)
}

/// Goes in the address of a request that changes permissions.
///
/// Unknown names are refused, or a misspelled `dry_run` would save the change.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Trial {
    /// Answer with what the change would do, and save nothing.
    #[serde(default)]
    pub dry_run: bool,
    /// The `check` from an earlier trial run. Save only if it would still do the same.
    expect: Option<String>,
    /// With `dry_run`: say also what someone with these roles would see.
    see_as: Option<RoleIds>,
}

/// How things are before a change.
pub struct Before {
    pub settings: Settings,
    looking: Option<Looking>,
}

impl Trial {
    /// Call it before changing anything in that place, and pass the result to `finish`.
    pub async fn start(
        &mut self,
        db: &mut PgConnection,
        access: &Access,
        place: Place,
    ) -> Result<Before> {
        let settings = match place {
            Place::Channel(id) => Settings::of_channel(db, id).await?,
            Place::Group(id) => Settings::of_group(db, id).await?,
        };
        let looking = Looking::start(db, access, self.see_as.take(), self.dry_run).await?;
        Ok(Before { settings, looking })
    }
}

/// What a change does, the same in every one of `channels`.
#[derive(Serialize)]
pub struct Effect {
    channels: Vec<Uuid>,
    /// Channels in the same group, or in a group in it, that the change does not reach.
    unchanged_channels: Vec<Uuid>,
    people: Vec<Person>,
    /// Whether more people are affected than are listed.
    more_people: bool,
    check: String,
    /// For `see_as`.
    #[serde(skip_serializing_if = "Option::is_none")]
    seen: Option<Compared>,
}

#[derive(Serialize)]
struct Person {
    user_id: Uuid,
    gained: Permissions,
    lost: Permissions,
}

/// Saves a change that was made in `tx`, or for a trial run undoes it and says what it
/// would have done. `before` and `after` are the settings in force in that place.
pub async fn finish(
    mut tx: Transaction<'static, Postgres>,
    access: &Access,
    trial: Trial,
    before: Before,
    after: &Settings,
    place: Place,
) -> Result<Response> {
    if let Some(effect) = tried(&mut tx, access, trial, before, after, place).await? {
        tx.rollback().await?;
        return Ok(Json(effect).into_response());
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT.into_response())
}

/// For a trial run, what the change did. Then it must be undone. Fails when the change would
/// not do what the caller expects.
pub async fn tried(
    db: &mut PgConnection,
    access: &Access,
    trial: Trial,
    before: Before,
    after: &Settings,
    place: Place,
) -> Result<Option<Effect>> {
    if !trial.dry_run && trial.expect.is_none() {
        return Ok(None);
    }
    let mut effect = effect(db, access, &before.settings, after, place).await?;
    if !trial.dry_run && trial.expect.is_some_and(|expected| expected != effect.check) {
        return Err(Error::Conflict("This would now do something else. Look again first."));
    }
    effect.seen = compare(db, before.looking).await?;
    Ok(trial.dry_run.then_some(effect))
}

/// Like `Trial`, for giving someone a role in one place or taking it away.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RoleTrial {
    #[serde(default)]
    pub dry_run: bool,
}

/// Like `Trial`, for a change to a role.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct UpdateTrial {
    #[serde(default)]
    pub dry_run: bool,
    see_as: Option<RoleIds>,
}

impl UpdateTrial {
    /// Call it before the change, and pass the result to `compare`.
    pub async fn looking(
        &mut self,
        db: &mut PgConnection,
        access: &Access,
    ) -> Result<Option<Looking>> {
        Looking::start(db, access, self.see_as.take(), self.dry_run).await
    }
}

/// What a change to a role does for the people who have it, in the server as a whole and in
/// the channels that the person asking can see.
#[derive(Serialize)]
pub struct RoleEffect {
    /// Those that someone here could not see before.
    opened_channels: Vec<Uuid>,
    people: Vec<RolePerson>,
    more_people: bool,
    /// What a change to the role itself does for others. Missing when someone gets or loses it.
    #[serde(flatten)]
    for_others: Option<ForOthers>,
    /// For `see_as`.
    #[serde(skip_serializing_if = "Option::is_none")]
    seen: Option<Compared>,
}

/// What a change to a role does for people who may not even have it.
#[derive(Serialize)]
pub struct ForOthers {
    /// The roles whose people may hand out more than before, and what that is.
    handed_out_by: Vec<Uuid>,
    handed_out: Permissions,
    /// For each act that changes, who may no longer do it to the people of this role, and who
    /// now may.
    protection: BTreeMap<&'static str, Actors>,
}

#[derive(Default, Serialize)]
struct Actors {
    stopped: Vec<Uuid>,
    allowed: Vec<Uuid>,
    more_people: bool,
}

/// `old` and `new` are the same role. Call it before undoing the change.
pub async fn for_others(
    db: &mut PgConnection,
    server_id: Uuid,
    old: &Role,
    new: &Role,
) -> Result<ForOthers> {
    let newly_named = new.givers.iter().any(|giver| !old.givers.contains(giver));
    let handed_out = match (new.givers.is_empty(), newly_named) {
        (true, _) => Permissions::NONE,
        (false, true) => new.permissions,
        (false, false) => new.permissions & !old.permissions,
    };
    let handed_out_by =
        match (handed_out.is_empty(), (new.permissions & !old.permissions).is_empty()) {
            (true, _) => vec![],
            // The others could already hand out all of it.
            (false, true) => {
                new.givers.iter().filter(|giver| !old.givers.contains(giver)).copied().collect()
            }
            (false, false) => new.givers.clone(),
        };
    let mut protection = BTreeMap::new();
    let acts: Vec<Act> = old.protection.changed(&new.protection).collect();
    if !acts.is_empty() {
        let people: Vec<Uuid> =
            sqlx::query_scalar("SELECT user_id FROM members WHERE server_id = $1 ORDER BY user_id")
                .bind(server_id)
                .fetch_all(&mut *db)
                .await?;
        let all = Access::find_all(db, server_id, &people).await?;
        for act in acts {
            let mut actors = Actors::default();
            let could = people.iter().filter_map(|id| all.get(id)).filter(|person| {
                let above = act == Act::Whisper || person.highest_role > new.position;
                above && !person.is_unrestricted() && person.lasting().has_any(act.permissions())
            });
            for person in could {
                let roles = person.role_ids_in(None);
                match (old.protection.allows(act, &roles), new.protection.allows(act, &roles)) {
                    (true, false) => actors.stopped.push(person.user_id),
                    (false, true) => actors.allowed.push(person.user_id),
                    _ => {}
                }
            }
            actors.more_people = actors.stopped.len().max(actors.allowed.len()) > PEOPLE;
            actors.stopped.truncate(PEOPLE);
            actors.allowed.truncate(PEOPLE);
            protection.insert(act.name(), actors);
        }
    }
    Ok(ForOthers { handed_out_by, handed_out, protection })
}

#[derive(Serialize)]
struct RolePerson {
    user_id: Uuid,
    /// In the server or in one of the channels.
    gained: Permissions,
    lost: Permissions,
    /// The same for what they may give to others.
    gained_to_give: Permissions,
    lost_to_give: Permissions,
    /// The limits that change, of those that count for this person.
    old_limits: Changed,
    new_limits: Changed,
}

/// Limits by their name, also those that are not set.
type Changed = BTreeMap<&'static str, Option<i64>>;

/// `before` and `after` are the same people, and `channels` are those to look at. Leaves out those for whom nothing changes, and
/// timeouts, because the change will still be there when they end.
pub fn role_effect(
    before: &HashMap<Uuid, Access>,
    after: &HashMap<Uuid, Access>,
    channels: &[Uuid],
    for_others: Option<ForOthers>,
    seen: Option<Compared>,
) -> RoleEffect {
    let mut opened = BTreeSet::new();
    let mut people: Vec<RolePerson> = before
        .iter()
        .filter_map(|(id, old)| {
            let new = after.get(id)?;
            let (had, has) = (old.lasting(), new.lasting());
            let (mut gained, mut lost) = (has & !had, had & !has);
            let (had, has) = (old.lasting_grantable(None), new.lasting_grantable(None));
            let (mut gained_to_give, mut lost_to_give) = (has & !had, had & !has);
            for &channel in channels {
                let (had, has) = (old.lasting_in(channel), new.lasting_in(channel));
                gained = gained | (has & !had);
                lost = lost | (had & !has);
                if (has & !had).contains(Permissions::VIEW_CHANNEL) {
                    opened.insert(channel);
                }
                let place = Some(channel);
                let (had, has) = (old.lasting_grantable(place), new.lasting_grantable(place));
                gained_to_give = gained_to_give | (has & !had);
                lost_to_give = lost_to_give | (had & !has);
            }
            let changed = |of: &Access| -> Changed {
                let differ = |l: &&Limit| old.limits.get(**l) != new.limits.get(**l);
                let changed = Limit::ALL.iter().filter(differ);
                changed.map(|l| (l.name(), of.limits.get(*l))).collect()
            };
            let any = gained | lost | gained_to_give | lost_to_give;
            let differs = !any.is_empty() || old.limits != new.limits;
            differs.then(|| RolePerson {
                user_id: *id,
                gained,
                lost,
                gained_to_give,
                lost_to_give,
                old_limits: changed(old),
                new_limits: changed(new),
            })
        })
        .collect();
    people.sort_by_key(|person| person.user_id);
    let more_people = people.len() > PEOPLE;
    people.truncate(PEOPLE);
    let opened_channels = opened.into_iter().collect();
    RoleEffect { opened_channels, people, more_people, for_others, seen }
}

async fn effect(
    db: &mut PgConnection,
    access: &Access,
    before: &Settings,
    after: &Settings,
    place: Place,
) -> Result<Effect> {
    let (channels, unchanged_channels) = match place {
        Place::Channel(id) => (vec![id], vec![]),
        Place::Group(id) => {
            let all: Vec<(Uuid, bool)> = sqlx::query_as(
                "SELECT c.id, c.follows_group AND (g.id = $1 OR g.follows_parent)
                 FROM channels c JOIN channel_groups g ON g.id = c.group_id
                 WHERE g.id = $1 OR g.parent_id = $1 ORDER BY c.id",
            )
            .bind(id)
            .fetch_all(&mut *db)
            .await?;
            let (following, own): (Vec<_>, Vec<_>) =
                all.into_iter().filter(|c| access.can_view(c.0)).partition(|c| c.1);
            (following.iter().map(|c| c.0).collect(), own.iter().map(|c| c.0).collect())
        }
    };
    let mut people = if channels.is_empty() {
        vec![]
    } else {
        affected(db, access.server_id, before, after).await?
    };
    let check = serde_json::to_vec(&(&channels, &unchanged_channels, &people))
        .map_err(|e| Error::Internal(e.to_string()))?;
    let check = Sha256::digest(&check).iter().map(|byte| format!("{byte:02x}")).collect();
    let more_people = people.len() > PEOPLE;
    people.truncate(PEOPLE);
    Ok(Effect { channels, unchanged_channels, people, more_people, check, seen: None })
}

/// Compares what each member may do under the two sets of settings. Timeouts,
/// mutes and removals are left out, because the change will still be there when they end.
async fn affected(
    db: &mut PgConnection,
    server_id: Uuid,
    before: &Settings,
    after: &Settings,
) -> Result<Vec<Person>> {
    let everyone = roles::everyone(db, server_id).await?;
    let people = members(db, server_id, everyone).await?.into_iter().filter_map(|member| {
        let (old, new) = (member.under(before, everyone), member.under(after, everyone));
        (old != new).then(|| Person { user_id: member.id, gained: new & !old, lost: old & !new })
    });
    Ok(people.collect())
}

/// The ids of everyone who can see a channel. Whoever can see it may know them.
pub async fn viewers(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Uuid>>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let settings = Settings::of_channel(&mut db, channel_id).await?;
    let everyone = roles::everyone(&mut db, access.server_id).await?;
    let mut members = members(&mut db, access.server_id, everyone).await?;
    members.retain(|m| m.under(&settings, everyone).contains(Permissions::VIEW_CHANNEL));
    Ok(Json(members.into_iter().map(|m| m.id).collect()))
}

/// A member, with what their roles add up to.
#[derive(sqlx::FromRow)]
struct Member {
    id: Uuid,
    is_owner: bool,
    held: Permissions,
    always: Permissions,
    never: Permissions,
    role_ids: Vec<Uuid>,
}

impl Member {
    /// What they may do where these settings are in force. Leaves out timeouts, mutes and
    /// removals, none of which hides a channel.
    fn under(&self, settings: &Settings, everyone: Uuid) -> Permissions {
        let (held, mut layers) = everywhere(self.is_owner, self.held, self.always, self.never);
        if held == Permissions::ALL {
            return held;
        }
        for o in &settings.overrides {
            if let Some(layer) = o.layer(self.id, everyone, |id| self.role_ids.contains(&id)) {
                layers.add(layer, o.allow, o.deny);
            }
        }
        for role in settings.roles.iter().filter(|role| role.user_id == self.id) {
            layers.add_role(role.permissions, role.always, role.never);
        }
        layers.apply(held)
    }
}

async fn members(db: &mut PgConnection, server_id: Uuid, everyone: Uuid) -> Result<Vec<Member>> {
    let members = sqlx::query_as(
        "SELECT m.user_id AS id, m.user_id = s.owner_id AS is_owner,
             bit_or(r.permissions) AS held, bit_or(r.always) AS always,
             bit_or(r.never) AS never, array_agg(r.id) AS role_ids
         FROM servers s
         JOIN members m ON m.server_id = s.id
         CROSS JOIN LATERAL (
             SELECT $2::uuid AS id
             UNION ALL
             SELECT role_id FROM member_roles
             WHERE server_id = m.server_id AND user_id = m.user_id) held
         JOIN roles r ON r.id = held.id
         WHERE s.id = $1 GROUP BY m.user_id, s.owner_id ORDER BY m.user_id",
    )
    .bind(server_id)
    .bind(everyone)
    .fetch_all(db)
    .await?;
    Ok(members)
}
