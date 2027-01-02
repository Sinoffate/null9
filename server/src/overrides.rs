//! Overrides change what roles allow, in one channel or in a whole channel group, for a
//! role or for one person. A channel uses its group's overrides or has its own, and so does
//! a group in another group.
//!
//! Every change here must be made with the server locked. For each stored override that
//! changes, the person changing it must rank above the role or person it is about, and
//! must hold every permission that differs.

use std::collections::{HashMap, HashSet};

use axum::response::Response;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access, require_grantable},
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Query},
    layers::Layer,
    log::Entry,
    permissions::{Permissions, Rules},
    place_roles::{self, Settings},
    previews::{self, Trial},
    role_givers, roles, self_roles, temporary,
};

type State = axum::extract::State<App>;

/// Roles have a limit of their own.
const PEOPLE_PER_PLACE: i64 = 100;

#[derive(Clone, Copy)]
pub enum Place {
    Channel(Uuid),
    Group(Uuid),
}

impl Place {
    pub fn ids(self) -> (Option<Uuid>, Option<Uuid>) {
        match self {
            Place::Channel(id) => (Some(id), None),
            Place::Group(id) => (None, Some(id)),
        }
    }

    /// Fails with `NotFound` when it is not in this server.
    pub async fn require_in(self, db: &mut PgConnection, server_id: Uuid) -> Result<()> {
        let id = match self {
            Place::Group(id) => return require_group(db, server_id, id).await,
            Place::Channel(id) => id,
        };
        sqlx::query_scalar::<_, i32>("SELECT 1 FROM channels WHERE id = $1 AND server_id = $2")
            .bind(id)
            .bind(server_id)
            .fetch_one(db)
            .await?;
        Ok(())
    }

    pub fn id(self) -> Uuid {
        match self {
            Place::Channel(id) | Place::Group(id) => id,
        }
    }
}

/// Who an override is about.
#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Subject {
    Role(Uuid),
    Person(Uuid),
}

/// Names a role or a person, never both.
#[derive(Serialize, Deserialize, sqlx::FromRow)]
pub struct Override {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub role_id: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    user_id: Option<Uuid>,
    #[serde(default)]
    pub allow: Permissions,
    #[serde(default)]
    pub deny: Permissions,
    /// In a request: whether the app knows the parts of the broad permissions. See
    /// `Rules::read_older_app`.
    #[serde(default, skip_serializing)]
    #[sqlx(skip)]
    knows_parts: bool,
}

impl Override {
    /// From an app that knows the parts.
    pub fn of_role(role_id: Uuid, Rules { allow, deny }: Rules) -> Self {
        Self::new(Subject::Role(role_id), Body { allow, deny, knows_parts: true })
    }

    fn new(subject: Subject, Body { allow, deny, knows_parts }: Body) -> Self {
        let (role_id, user_id) = match subject {
            Subject::Role(id) => (Some(id), None),
            Subject::Person(id) => (None, Some(id)),
        };
        Self { role_id, user_id, allow, deny, knows_parts }
    }

    /// How it applies to someone, or None when it is not about them.
    pub fn layer(
        &self,
        user_id: Uuid,
        everyone: Uuid,
        has_role: impl Fn(Uuid) -> bool,
    ) -> Option<Layer> {
        match (self.role_id, self.user_id) {
            (Some(id), _) if id == everyone => Some(Layer::Everyone),
            (Some(id), _) if has_role(id) => Some(Layer::Roles),
            (_, Some(id)) if id == user_id => Some(Layer::Person),
            _ => None,
        }
    }

    fn subject(&self) -> Result<Subject> {
        match (self.role_id, self.user_id) {
            (Some(id), None) => Ok(Subject::Role(id)),
            (None, Some(id)) => Ok(Subject::Person(id)),
            _ => invalid("An override needs either a role_id or a user_id."),
        }
    }
}

/// Replaces what an override says. Send both lists empty to remove it.
#[derive(Default, Deserialize)]
#[serde(default)]
pub struct Body {
    allow: Permissions,
    deny: Permissions,
    knows_parts: bool,
}

pub async fn list_for_channel(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Override>>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::CHANGE_CHANNEL_PERMISSIONS)?;
    in_force(&mut db, channel_id).await.map(Json)
}

pub async fn list_for_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Vec<Override>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    require_group(&mut db, server_id, group_id).await?;
    access.require_in(group_id, Permissions::CHANGE_CHANNEL_PERMISSIONS)?;
    in_force_in_group(&mut db, group_id).await.map(Json)
}

pub async fn set_channel_role(
    app: State,
    caller: Caller,
    Path((channel_id, role_id)): Path<(Uuid, Uuid)>,
    Query(trial): Query<Trial>,
    Json(body): Json<Body>,
) -> Result<Response> {
    let change = Override::new(Subject::Role(role_id), body);
    set_in_channel(app, caller, channel_id, Change::One(change), trial).await
}

pub async fn set_channel_member(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
    Query(trial): Query<Trial>,
    Json(body): Json<Body>,
) -> Result<Response> {
    let change = Override::new(Subject::Person(user_id), body);
    set_in_channel(app, caller, channel_id, Change::One(change), trial).await
}

pub async fn set_group_role(
    app: State,
    caller: Caller,
    Path((server_id, group_id, role_id)): Path<(Uuid, Uuid, Uuid)>,
    Query(trial): Query<Trial>,
    Json(body): Json<Body>,
) -> Result<Response> {
    let change = Override::new(Subject::Role(role_id), body);
    set_in_group(app, caller, server_id, group_id, Change::One(change), trial).await
}

pub async fn set_group_member(
    app: State,
    caller: Caller,
    Path((server_id, group_id, user_id)): Path<(Uuid, Uuid, Uuid)>,
    Query(trial): Query<Trial>,
    Json(body): Json<Body>,
) -> Result<Response> {
    let change = Override::new(Subject::Person(user_id), body);
    set_in_group(app, caller, server_id, group_id, Change::One(change), trial).await
}

/// Takes the settings of another channel or group in this server.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CopyFrom {
    channel_id: Option<Uuid>,
    group_id: Option<Uuid>,
    /// Whether to copy the exceptions for people too. Without it, those here stay.
    #[serde(default)]
    people: bool,
}

pub async fn copy_to_channel(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(trial): Query<Trial>,
    Json(from): Json<CopyFrom>,
) -> Result<Response> {
    set_in_channel(app, caller, channel_id, Change::Copy(from), trial).await
}

pub async fn copy_to_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id)): Path<(Uuid, Uuid)>,
    Query(trial): Query<Trial>,
    Json(from): Json<CopyFrom>,
) -> Result<Response> {
    set_in_group(app, caller, server_id, group_id, Change::Copy(from), trial).await
}

enum Change {
    One(Override),
    Copy(CopyFrom),
}

impl Change {
    /// The overrides to write, where `before` are those in force now.
    async fn list(
        self,
        db: &mut PgConnection,
        access: &Access,
        before: &[Override],
    ) -> Result<Vec<Override>> {
        let from = match self {
            Change::One(change) => return Ok(vec![change]),
            Change::Copy(from) => from,
        };
        // Seeing the settings there takes as much as listing them.
        let source = match (from.channel_id, from.group_id) {
            (Some(id), None) => {
                Place::Channel(id).require_in(db, access.server_id).await?;
                access.require_in(id, Permissions::CHANGE_CHANNEL_PERMISSIONS)?;
                in_force(db, id).await?
            }
            (None, Some(id)) => {
                require_group(db, access.server_id, id).await?;
                access.require_in(id, Permissions::CHANGE_CHANNEL_PERMISSIONS)?;
                in_force_in_group(db, id).await?
            }
            _ => return invalid("Choose either a channel_id or a group_id."),
        };
        let (old, new) = (by_subject(before)?, by_subject(&source)?);
        let mut changes = Vec::new();
        // First what goes, to make room for what comes.
        let gone = old.keys().filter(|subject| !new.contains_key(subject));
        for (subject, rules) in gone
            .map(|subject| (*subject, Rules::default()))
            .chain(new.iter().map(|(s, r)| (*s, *r)))
        {
            if old.get(&subject).copied().unwrap_or_default() == rules {
                continue;
            }
            if let Subject::Person(id) = subject
                && (!from.people
                    // For someone who left, an exception can only be taken away.
                    || rules != Rules::default()
                        && Access::find(db, access.server_id, id).await?.is_none())
            {
                continue;
            }
            let Rules { allow, deny } = rules;
            changes.push(Override::new(subject, Body { allow, deny, knows_parts: true }));
        }
        Ok(changes)
    }
}

/// A channel that follows its group first gets a copy of the group's overrides.
async fn set_in_channel(
    app: State,
    caller: Caller,
    channel_id: Uuid,
    change: Change,
    mut trial: Trial,
) -> Result<Response> {
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::CHANGE_CHANNEL_PERMISSIONS)?;
    temporary::keep_following(&mut tx, channel_id).await?;
    let before = trial.start(&mut tx, &access, Place::Channel(channel_id)).await?;
    stop_following(&mut tx, &[channel_id]).await?;
    let held = access.grantable_in(channel_id);
    for change in change.list(&mut tx, &access, &before.settings.overrides).await? {
        write(&mut tx, &access, Place::Channel(channel_id), held, &change).await?;
    }
    events::emit(&mut tx, access.server_id, Event::AccessChanged).await?;
    let after = Settings::of_channel(&mut tx, channel_id).await?;
    previews::finish(tx, &access, trial, before, &after, Place::Channel(channel_id)).await
}

/// One that follows the group around it first gets a copy of the overrides there.
async fn set_in_group(
    app: State,
    caller: Caller,
    server_id: Uuid,
    group_id: Uuid,
    change: Change,
    mut trial: Trial,
) -> Result<Response> {
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    require_group(&mut tx, server_id, group_id).await?;
    access.require_in(group_id, Permissions::CHANGE_CHANNEL_PERMISSIONS)?;
    let before = trial.start(&mut tx, &access, Place::Group(group_id)).await?;
    stop_following_parent(&mut tx, &[group_id]).await?;
    let held = access.grantable_in_group(group_id);
    for change in change.list(&mut tx, &access, &before.settings.overrides).await? {
        write(&mut tx, &access, Place::Group(group_id), held, &change).await?;
    }
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    let after = Settings::of_group(&mut tx, group_id).await?;
    previews::finish(tx, &access, trial, before, &after, Place::Group(group_id)).await
}

/// Locks the server and loads what the caller may do in it.
pub async fn lock(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Access> {
    events::lock_server(db, server_id).await?;
    Access::load(db, server_id, caller.user_id).await
}

/// Fails with `NotFound` when the group is not in this server.
pub async fn require_group(db: &mut PgConnection, server_id: Uuid, group_id: Uuid) -> Result<()> {
    sqlx::query_scalar::<_, i32>("SELECT 1 FROM channel_groups WHERE id = $1 AND server_id = $2")
        .bind(group_id)
        .bind(server_id)
        .fetch_one(db)
        .await?;
    Ok(())
}

/// Checks and saves one override. `held` is what the caller may give to others in that place.
pub async fn write(
    db: &mut PgConnection,
    access: &Access,
    place: Place,
    held: Permissions,
    change: &Override,
) -> Result<()> {
    let subject = change.subject()?;
    let mut new = Rules { allow: change.allow, deny: change.deny };
    require_possible(new)?;
    let (channel_id, group_id) = place.ids();
    let old: Option<Rules> = sqlx::query_as(
        "SELECT allow, deny FROM overrides
         WHERE (channel_id = $1 OR group_id = $2) AND (role_id = $3 OR user_id = $4)",
    )
    .bind(channel_id)
    .bind(group_id)
    .bind(change.role_id)
    .bind(change.user_id)
    .fetch_optional(&mut *db)
    .await?;
    if !change.knows_parts {
        new = new.read_older_app(old.unwrap_or_default(), Permissions::CHANNEL);
    }
    if let Subject::Person(user_id) = subject {
        // For someone who left, what they were denied can be lifted but not changed.
        let is_member = Access::find(db, access.server_id, user_id).await?.is_some();
        if !is_member && (old.is_none() || new != Rules::default()) {
            return Err(Error::NotFound);
        }
        if old.is_none() {
            let people: i64 = sqlx::query_scalar(
                "SELECT count(user_id) FROM overrides WHERE channel_id = $1 OR group_id = $2",
            )
            .bind(channel_id)
            .bind(group_id)
            .fetch_one(&mut *db)
            .await?;
            if people >= PEOPLE_PER_PLACE {
                return Err(Error::Conflict("Too many people have an exception here. Use a role."));
            }
        }
    }
    let old = old.unwrap_or_default();
    require_change(db, access, place, held, subject, old, new).await?;

    sqlx::query(
        "DELETE FROM overrides
         WHERE (channel_id = $1 OR group_id = $2) AND (role_id = $3 OR user_id = $4)",
    )
    .bind(channel_id)
    .bind(group_id)
    .bind(change.role_id)
    .bind(change.user_id)
    .execute(&mut *db)
    .await?;
    if new != Rules::default() {
        sqlx::query(
            "INSERT INTO overrides
                 (server_id, channel_id, group_id, role_id, user_id, allow, deny)
             VALUES ($1, $2, $3, $4, $5, $6, $7)",
        )
        .bind(access.server_id)
        .bind(channel_id)
        .bind(group_id)
        .bind(change.role_id)
        .bind(change.user_id)
        .bind(new.allow)
        .bind(new.deny)
        .execute(&mut *db)
        .await?;
    }
    if change.role_id.is_some() {
        role_givers::require_sound(db, access.server_id).await?;
    }
    changed(place, change, old, new).add_if_changed(db, access).await
}

/// For the log.
fn changed(place: Place, change: &Override, old: Rules, new: Rules) -> Entry {
    Entry::new("override_changed")
        .place(place)
        .role(change.role_id)
        .person(change.user_id)
        .change("allow", old.allow, new.allow)
        .change("deny", old.deny, new.deny)
}

pub fn require_possible(rules: Rules) -> Result<()> {
    if !(rules.allow & rules.deny).is_empty() {
        return invalid("A permission cannot be both allowed and denied.");
    }
    if !Permissions::CHANNEL.contains(rules.allow | rules.deny) {
        return invalid("One of those permissions cannot be set for a channel or group.");
    }
    Ok(())
}

/// What a role gets in a place that was just made, so that nothing is stored there yet.
pub struct Fresh {
    pub place: Place,
    pub role_id: Uuid,
    pub rules: Rules,
}

/// Saves many at once, with the checks of `write`. Nothing is in force there yet, so it
/// takes having the permissions in the server. Returns what to put in the log.
pub async fn insert_fresh(
    db: &mut PgConnection,
    access: &Access,
    mut all: Vec<Fresh>,
) -> Result<Vec<Entry>> {
    // The rank of a role counts the same everywhere, so it is looked up once.
    let mut ranked = HashSet::new();
    for Fresh { place, role_id, rules } in &all {
        require_possible(*rules)?;
        let subject = Subject::Role(*role_id);
        if ranked.insert(*role_id) {
            let (old, held) = (Rules::default(), access.grantable());
            require_change(db, access, *place, held, subject, old, *rules).await?;
        } else {
            require_grantable(access.grantable(), rules.allow | rules.deny)
                .map_err(|error| blocked(error, subject))?;
            self_roles::require_override(db, access.server_id, *role_id, *rules)
                .await
                .map_err(|error| blocked(error, subject))?;
        }
    }
    // One that says nothing is not stored, as in `write`.
    all.retain(|fresh| fresh.rules != Rules::default());
    let (channels, groups): (Vec<_>, Vec<_>) = all.iter().map(|fresh| fresh.place.ids()).unzip();
    sqlx::query(
        "INSERT INTO overrides (server_id, channel_id, group_id, role_id, allow, deny)
         SELECT $1, * FROM unnest($2::uuid[], $3::uuid[], $4::uuid[], $5::bigint[], $6::bigint[])",
    )
    .bind(access.server_id)
    .bind(channels)
    .bind(groups)
    .bind(all.iter().map(|fresh| fresh.role_id).collect::<Vec<_>>())
    .bind(all.iter().map(|fresh| fresh.rules.allow).collect::<Vec<_>>())
    .bind(all.iter().map(|fresh| fresh.rules.deny).collect::<Vec<_>>())
    .execute(db)
    .await?;
    let entry = |Fresh { place, role_id, rules }| {
        changed(place, &Override::of_role(role_id, rules), Rules::default(), rules)
    };
    Ok(all.into_iter().map(entry).collect())
}

/// Checks that the caller may change what is stored about one role or person. A refusal
/// says which one it was, because following a group can change many at once.
async fn require_change(
    db: &mut PgConnection,
    access: &Access,
    place: Place,
    held: Permissions,
    subject: Subject,
    old: Rules,
    new: Rules,
) -> Result<()> {
    let checked = check_change(db, access, place, held, subject, old, new).await;
    checked.map_err(|error| blocked(error, subject))
}

fn blocked(error: Error, subject: Subject) -> Error {
    match (error, subject) {
        (Error::Forbidden(message), Subject::Role(id)) => {
            Error::Blocked { message, role_id: Some(id), user_id: None }
        }
        (Error::Forbidden(message), Subject::Person(id)) => {
            Error::Blocked { message, role_id: None, user_id: Some(id) }
        }
        (error, _) => error,
    }
}

async fn check_change(
    db: &mut PgConnection,
    access: &Access,
    place: Place,
    held: Permissions,
    subject: Subject,
    old: Rules,
    new: Rules,
) -> Result<()> {
    match subject {
        Subject::Role(id) => {
            let position = roles::find(db, access.server_id, id).await?.position;
            access.require_above_in(place.id(), position)?;
            self_roles::require_override(db, access.server_id, id, new).await?;
        }
        Subject::Person(id) if id == access.user_id => {
            // Someone who became the owner may tidy up what was set for them before.
            if !access.is_owner {
                return Err(Error::Forbidden("You cannot change an exception for yourself."));
            }
        }
        Subject::Person(id) => access.require_above_member_in(db, place, id).await?,
    }
    require_grantable(held, (old.allow ^ new.allow) | (old.deny ^ new.deny))
}

/// Drops the own overrides of a channel or group, and the roles held only there, so that it uses
/// those of `group_id`. The caller must be allowed to make each change that this comes down to.
/// Whoever calls this also stores what group it is in now.
pub async fn follow(
    db: &mut PgConnection,
    access: &Access,
    place: Place,
    group_id: Uuid,
) -> Result<()> {
    let (old, held) = match place {
        Place::Channel(id) => (in_force(db, id).await?, access.grantable_in(id)),
        Place::Group(id) => (in_force_in_group(db, id).await?, access.grantable_in_group(id)),
    };
    let old = by_subject(&old)?;
    let new = by_subject(&in_force_in_group(db, group_id).await?)?;
    let subjects: HashSet<Subject> = old.keys().chain(new.keys()).copied().collect();
    for subject in subjects {
        let before = old.get(&subject).copied().unwrap_or_default();
        let after = new.get(&subject).copied().unwrap_or_default();
        if before != after {
            require_change(db, access, place, held, subject, before, after).await?;
        }
    }
    place_roles::follow(db, access, place, group_id).await?;
    let (channel_id, group_id) = place.ids();
    sqlx::query("DELETE FROM overrides WHERE channel_id = $1 OR group_id = $2")
        .bind(channel_id)
        .bind(group_id)
        .execute(db)
        .await?;
    Ok(())
}

/// Gives each of these channels that follows its group a copy of the group's overrides, and of
/// the roles held there, instead. This changes nothing about who may do what, so it needs no check.
pub async fn stop_following(db: &mut PgConnection, channels: &[Uuid]) -> Result<()> {
    sqlx::query(
        "INSERT INTO overrides (server_id, channel_id, role_id, user_id, allow, deny)
         SELECT o.server_id, c.id, o.role_id, o.user_id, o.allow, o.deny
         FROM channels c JOIN channel_groups g ON g.id = c.group_id
         JOIN overrides o
             ON o.group_id = CASE WHEN g.follows_parent THEN g.parent_id ELSE g.id END
         WHERE c.id = ANY($1) AND c.follows_group",
    )
    .bind(channels)
    .execute(&mut *db)
    .await?;
    place_roles::copy_from_group(db, channels).await?;
    sqlx::query("UPDATE channels SET follows_group = false WHERE id = ANY($1)")
        .bind(channels)
        .execute(db)
        .await?;
    Ok(())
}

/// The same for groups that follow the group around them. The channels that follow such a
/// group go on doing so.
pub async fn stop_following_parent(db: &mut PgConnection, groups: &[Uuid]) -> Result<()> {
    sqlx::query(
        "INSERT INTO overrides (server_id, group_id, role_id, user_id, allow, deny)
         SELECT o.server_id, g.id, o.role_id, o.user_id, o.allow, o.deny
         FROM channel_groups g JOIN overrides o ON o.group_id = g.parent_id
         WHERE g.id = ANY($1) AND g.follows_parent",
    )
    .bind(groups)
    .execute(&mut *db)
    .await?;
    place_roles::copy_from_parent(db, groups).await?;
    sqlx::query("UPDATE channel_groups SET follows_parent = false WHERE id = ANY($1)")
        .bind(groups)
        .execute(db)
        .await?;
    Ok(())
}

/// For someone who left: they lose what they were allowed. What they were denied stays,
/// so that leaving and coming back is no way around it.
pub async fn forget_allowed(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM overrides WHERE server_id = $1 AND user_id = $2 AND deny = 0")
        .bind(server_id)
        .bind(user_id)
        .execute(&mut *db)
        .await?;
    sqlx::query("UPDATE overrides SET allow = 0 WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(user_id)
        .execute(db)
        .await?;
    Ok(())
}

/// The overrides that a channel uses: its own, or its group's.
pub async fn in_force(db: &mut PgConnection, channel_id: Uuid) -> Result<Vec<Override>> {
    match followed_group(db, channel_id).await? {
        Some(group_id) => stored(db, group_id).await,
        None => stored(db, channel_id).await,
    }
}

/// The group whose overrides a channel uses. That can be the one around its own group. `None`
/// if the channel has its own.
pub async fn followed_group(db: &mut PgConnection, channel_id: Uuid) -> Result<Option<Uuid>> {
    let group_id = sqlx::query_scalar(
        "SELECT CASE WHEN g.follows_parent THEN g.parent_id ELSE g.id END
         FROM channels c LEFT JOIN channel_groups g ON g.id = c.group_id AND c.follows_group
         WHERE c.id = $1",
    )
    .bind(channel_id)
    .fetch_one(db)
    .await?;
    Ok(group_id)
}

/// The overrides that a group uses: its own, or those of the group around it.
pub async fn in_force_in_group(db: &mut PgConnection, group_id: Uuid) -> Result<Vec<Override>> {
    let place: Uuid = sqlx::query_scalar(
        "SELECT CASE WHEN follows_parent THEN parent_id ELSE id END FROM channel_groups
         WHERE id = $1",
    )
    .bind(group_id)
    .fetch_one(&mut *db)
    .await?;
    stored(db, place).await
}

/// `place` is the id of a channel or group.
async fn stored(db: &mut PgConnection, place: Uuid) -> Result<Vec<Override>> {
    let overrides = sqlx::query_as(
        "SELECT role_id, user_id, allow, deny FROM overrides
         WHERE channel_id = $1 OR group_id = $1 ORDER BY role_id, user_id",
    )
    .bind(place)
    .fetch_all(db)
    .await?;
    Ok(overrides)
}

fn by_subject(overrides: &[Override]) -> Result<HashMap<Subject, Rules>> {
    overrides.iter().map(|o| Ok((o.subject()?, Rules { allow: o.allow, deny: o.deny }))).collect()
}
