//! Makes the roles, groups and channels that a group brings from Discord or TeamSpeak, or
//! that the app has ready-made, all at once or not at all.
//!
//! The app reads the old server and sends only the result. So this server never learns an
//! address or key of the old one, and everything here is checked like something that a
//! person typed.

use std::collections::HashSet;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{Access, require_grantable},
    auth::Caller,
    channels::{self, Kind, New},
    color::Color,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::{self, Entry},
    order,
    overrides::{self, Fresh, Place},
    permissions::{Permissions, Rules},
    role_limits::{Limits, require_settable},
    roles,
    sound::Sound,
    spacers, text,
};

type State = axum::extract::State<App>;

/// The largest request. All other limits together stay below it for real servers.
pub const BYTES: usize = 1024 * 1024;

/// Each takes a few steps in the database, while the server is locked.
const MOST_OVERRIDES: usize = 2_000;

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Source {
    Discord,
    Teamspeak,
    /// Nothing old. The app has these lists itself.
    ReadyMade,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveIn {
    from: Source,
    /// Left out: what everyone may do stays as it is.
    everyone: Option<Permissions>,
    /// The highest first. They come above "everyone" and below all roles that are there.
    #[serde(default)]
    roles: Vec<Role>,
    /// Outside every group, in order.
    #[serde(default)]
    rows: Vec<Row>,
    #[serde(default)]
    groups: Vec<Group>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Role {
    name: String,
    #[serde(default)]
    permissions: Permissions,
    color: Option<Color>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Group {
    name: String,
    #[serde(default)]
    overrides: Vec<Exception>,
    #[serde(default)]
    rows: Vec<Row>,
    /// They come below the rows, and can't hold groups themselves.
    #[serde(default)]
    groups: Vec<InnerGroup>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct InnerGroup {
    name: String,
    /// Left out: follows the group around it. Otherwise these are all it has.
    overrides: Option<Vec<Exception>>,
    #[serde(default)]
    rows: Vec<Row>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum Row {
    Channel(Channel),
    Spacer(spacers::Look),
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Channel {
    name: String,
    kind: Kind,
    #[serde(default)]
    topic: String,
    /// Only for a voice channel. Left out: the normal one.
    sound: Option<Sound>,
    /// Left out: follows its group, if it is in one. Otherwise these are all it has, and
    /// nothing comes from the group.
    overrides: Option<Vec<Exception>>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Exception {
    /// There is no way to leave it out, so that a mistake can't open something to everyone.
    to: To,
    #[serde(default)]
    allow: Permissions,
    #[serde(default)]
    deny: Permissions,
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Deserialize)]
#[serde(rename_all = "snake_case")]
enum To {
    Everyone,
    /// One of `roles`, counted from 0.
    Role(usize),
}

#[derive(Serialize)]
pub struct Made {
    /// The ids of the new roles, in the order they were sent.
    roles: Vec<Uuid>,
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<MoveIn>,
) -> Result<(StatusCode, Json<Made>)> {
    app.limits.move_in(caller.user_id)?;
    let wanted = body.check()?;
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let made = wanted.make(&mut tx, access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(made)))
}

/// With clean names, and without anything that is wrong for everyone.
pub struct Checked(MoveIn);

impl Checked {
    /// Lock the server first, unless it is new. Whoever calls this undoes everything when it
    /// fails.
    pub async fn make(self, db: &mut PgConnection, access: Access) -> Result<Made> {
        let Self(wanted) = self;
        wanted.require_allowed(&access)?;
        wanted.require_room(db, access.server_id).await?;
        // First, so that it comes before what it made in the log.
        Entry::new("moved_in").detail("from", wanted.from).add(db, &access).await?;
        if let Some(permissions) = wanted.everyone {
            roles::set_everyone(db, &access, permissions).await?;
        }
        let (roles, entries) = wanted.make_roles(db, &access).await?;
        // The new roles moved the others up, also those of the caller.
        let access = Access::load(db, access.server_id, access.user_id).await?;
        let everyone = roles::everyone(db, access.server_id).await?;
        let server_id = access.server_id;
        let mut maker =
            Maker { server_id, everyone, roles, entries, apart: vec![], overrides: vec![] };
        maker.rows(db, None, &wanted.rows).await?;
        for group in &wanted.groups {
            let id = maker.group(db, None, &group.name, Some(&group.overrides)).await?;
            maker.rows(db, Some(id), &group.rows).await?;
            for inner in &group.groups {
                let own = inner.overrides.as_deref();
                let inside = maker.group(db, Some(id), &inner.name, own).await?;
                maker.rows(db, Some(inside), &inner.rows).await?;
            }
        }
        let roles = maker.finish(db, &access).await?;
        events::emit(db, server_id, Event::AccessChanged).await?;
        events::emit(db, server_id, Event::ChannelsChanged).await?;
        Ok(Made { roles })
    }
}

impl MoveIn {
    /// Everything that can be checked without the database, so that a mistake never makes
    /// anyone wait for the server.
    pub fn check(mut self) -> Result<Checked> {
        // Nobody becomes an administrator without someone choosing them here.
        let administers = |p: &Permissions| p.contains(Permissions::ADMINISTRATOR);
        if self.everyone.iter().chain(self.roles.iter().map(|r| &r.permissions)).any(administers) {
            return invalid("Administrator rights cannot be moved in.");
        }
        if self.all_overrides().count() > MOST_OVERRIDES {
            return invalid("These channels have too many settings for roles.");
        }
        for role in &mut self.roles {
            role.name = text::name("The role name", &role.name, 40)?;
        }
        for group in &mut self.groups {
            group.name = text::name("The group name", &group.name, 60)?;
            check_overrides(&group.overrides, self.roles.len())?;
            for inner in &mut group.groups {
                inner.name = text::name("The group name", &inner.name, 60)?;
                check_overrides(inner.overrides.iter().flatten(), self.roles.len())?;
            }
        }
        let in_groups = self.groups.iter_mut().flat_map(|group| {
            let inner = group.groups.iter_mut().flat_map(|inner| &mut inner.rows);
            group.rows.iter_mut().chain(inner)
        });
        for row in self.rows.iter_mut().chain(in_groups) {
            match row {
                Row::Spacer(look) => look.check()?,
                Row::Channel(channel) => {
                    channel.name = text::name("The channel name", &channel.name, 60)?;
                    channel.topic = text::line("The topic", &channel.topic, 250)?;
                    if let Some(sound) = channel.sound {
                        channels::require_voice(channel.kind)?;
                        sound.check()?;
                    }
                    check_overrides(channel.overrides.iter().flatten(), self.roles.len())?;
                }
            }
        }
        Ok(Checked(self))
    }

    fn channels(&self) -> impl Iterator<Item = &Channel> {
        self.all_rows().filter_map(|row| match row {
            Row::Channel(channel) => Some(channel),
            Row::Spacer(_) => None,
        })
    }

    fn all_rows(&self) -> impl Iterator<Item = &Row> {
        let in_groups = self.groups.iter().flat_map(|group| &group.rows);
        self.rows.iter().chain(in_groups).chain(self.inner_groups().flat_map(|group| &group.rows))
    }

    fn inner_groups(&self) -> impl Iterator<Item = &InnerGroup> {
        self.groups.iter().flat_map(|group| &group.groups)
    }

    fn all_overrides(&self) -> impl Iterator<Item = &Exception> {
        let groups = self.groups.iter().flat_map(|group| &group.overrides);
        let inner = self.inner_groups().flat_map(|group| group.overrides.iter().flatten());
        groups
            .chain(inner)
            .chain(self.channels().flat_map(|channel| channel.overrides.iter().flatten()))
    }

    /// Everything is new, so what counts is what the person may do in the server as a whole.
    /// What a role or override allows is checked where it is made.
    fn require_allowed(&self, access: &Access) -> Result<()> {
        let has_channels = self.channels().next().is_some();
        let has_spacers = self.all_rows().any(|row| matches!(row, Row::Spacer(_)));
        let changes_sound =
            self.channels().any(|c| c.sound.is_some_and(|sound| sound != Sound::default()));
        // A channel in a group with settings of its own does not follow, even without any.
        let sets_access = self.all_overrides().next().is_some()
            || self.channels().any(|channel| channel.overrides.is_some())
            || self.inner_groups().any(|group| group.overrides.is_some());
        for (needed, permission) in [
            (self.everyone.is_some() || !self.roles.is_empty(), Permissions::MANAGE_ROLES),
            (has_channels, Permissions::MAKE_CHANNELS),
            (has_spacers || !self.groups.is_empty(), Permissions::ARRANGE_CHANNELS),
            (changes_sound, Permissions::CHANGE_CHANNEL_SOUND),
            (sets_access, Permissions::CHANGE_CHANNEL_PERMISSIONS),
        ] {
            if needed {
                access.require(permission)?;
            }
        }
        Ok(())
    }

    async fn require_room(&self, db: &mut PgConnection, server_id: Uuid) -> Result<()> {
        let (channels, groups, spacers): (i64, i64, i64) = sqlx::query_as(
            "SELECT (SELECT count(*) FROM channels WHERE server_id = $1),
                 (SELECT count(*) FROM channel_groups WHERE server_id = $1),
                 (SELECT count(*) FROM spacers WHERE server_id = $1)",
        )
        .bind(server_id)
        .fetch_one(&mut *db)
        .await?;
        let new_channels = self.channels().count();
        let new_spacers = self.all_rows().count() - new_channels;
        let roles = i64::from(roles::top_position(db, server_id).await?);
        for (there, new, most, too_many) in [
            (
                channels,
                new_channels,
                channels::CHANNELS_PER_SERVER,
                "This server would have too many channels.",
            ),
            (
                groups,
                self.groups.len() + self.inner_groups().count(),
                channels::GROUPS_PER_SERVER,
                "This server would have too many channel groups.",
            ),
            (
                spacers,
                new_spacers,
                spacers::SPACERS_PER_SERVER,
                "This server would have too many spacers.",
            ),
            (
                roles,
                self.roles.len(),
                i64::from(roles::ROLES_PER_SERVER),
                "This server would have too many roles.",
            ),
        ] {
            // Nothing new always fits.
            if new > 0 && there + new as i64 > most {
                return Err(Error::Conflict(too_many));
            }
        }
        Ok(())
    }

    /// Their ids, and what to put in the log.
    async fn make_roles(
        &self,
        db: &mut PgConnection,
        access: &Access,
    ) -> Result<(Vec<Uuid>, Vec<Entry>)> {
        if self.roles.is_empty() {
            return Ok((vec![], vec![]));
        }
        access.require_above(0)?;
        let count = self.roles.len() as i32;
        roles::make_room(db, access.server_id, count).await?;
        let (mut ids, mut entries) = (Vec::new(), Vec::new());
        for (role, position) in self.roles.iter().zip((1..=count).rev()) {
            require_grantable(access.grantable(), role.permissions)?;
            let nothing = (Permissions::NONE, &Limits::NONE);
            require_settable(&access.limits, nothing, (role.permissions, &Limits::NONE))?;
            let role = roles::insert(
                db,
                access.server_id,
                &role.name,
                position,
                role.permissions,
                role.color,
            )
            .await?;
            entries.push(roles::created(&role));
            ids.push(role.id);
        }
        Ok((ids, entries))
    }
}

fn check_overrides<'a>(all: impl IntoIterator<Item = &'a Exception>, roles: usize) -> Result<()> {
    let mut done = HashSet::new();
    for Exception { to, allow, deny } in all {
        if matches!(to, To::Role(index) if *index >= roles) {
            return invalid("There is no role with that number.");
        }
        // The second one would replace the first, and could open what that one closed.
        if !done.insert(*to) {
            return invalid("A role has two settings in the same place.");
        }
        overrides::require_possible(Rules { allow: *allow, deny: *deny })?;
    }
    Ok(())
}

/// Makes channels once the roles are there. What is written many times is kept for
/// `finish`, because the server is locked meanwhile.
struct Maker {
    server_id: Uuid,
    everyone: Uuid,
    roles: Vec<Uuid>,
    entries: Vec<Entry>,
    /// Channels that don't follow their group.
    apart: Vec<Uuid>,
    overrides: Vec<Fresh>,
}

impl Maker {
    async fn rows(
        &mut self,
        db: &mut PgConnection,
        group_id: Option<Uuid>,
        rows: &[Row],
    ) -> Result<()> {
        let first = order::last_channel(db, self.server_id, group_id).await?;
        for (position, row) in (first..).zip(rows) {
            match row {
                Row::Channel(channel) => self.channel(db, group_id, position, channel).await?,
                Row::Spacer(look) => {
                    let spacer = look.insert(db, self.server_id, group_id, position).await?;
                    self.entries.push(spacers::entry("spacer_created", &spacer));
                }
            }
        }
        Ok(())
    }

    /// In `parent_id`, one without overrides of its `own` follows that.
    async fn group(
        &mut self,
        db: &mut PgConnection,
        parent_id: Option<Uuid>,
        name: &str,
        own: Option<&[Exception]>,
    ) -> Result<Uuid> {
        let id = channels::insert_group(db, self.server_id, parent_id, own.is_none(), name).await?;
        self.entries.push(channels::group_created(id, name));
        self.plan(Place::Group(id), own.unwrap_or_default());
        Ok(id)
    }

    async fn channel(
        &mut self,
        db: &mut PgConnection,
        group_id: Option<Uuid>,
        position: i32,
        channel: &Channel,
    ) -> Result<()> {
        let new = New {
            group_id,
            name: &channel.name,
            topic: &channel.topic,
            position,
            kind: channel.kind,
            sound: channel.sound.unwrap_or_default(),
        };
        let id = new.insert(db, self.server_id).await?;
        self.entries.push(new.entry(id));
        if let Some(own) = &channel.overrides {
            self.apart.push(id);
            self.plan(Place::Channel(id), own);
        }
        Ok(())
    }

    fn plan(&mut self, place: Place, exceptions: &[Exception]) {
        self.overrides.extend(exceptions.iter().map(|Exception { to, allow, deny }| {
            let role_id = match to {
                To::Everyone => self.everyone,
                // `check_overrides` saw that it is there.
                To::Role(index) => self.roles[*index],
            };
            Fresh { place, role_id, rules: Rules { allow: *allow, deny: *deny } }
        }));
    }

    /// Returns the ids of the roles.
    async fn finish(mut self, db: &mut PgConnection, access: &Access) -> Result<Vec<Uuid>> {
        sqlx::query("UPDATE channels SET follows_group = false WHERE id = ANY($1)")
            .bind(&self.apart)
            .execute(&mut *db)
            .await?;
        self.entries.extend(overrides::insert_fresh(db, access, self.overrides).await?);
        log::add_all(self.entries, db, self.server_id, Some(access.user_id)).await?;
        Ok(self.roles)
    }
}
