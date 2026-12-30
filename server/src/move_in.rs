//! Makes the roles, groups and channels that a group brings from Discord or TeamSpeak, all
//! at once or not at all.
//!
//! The app reads the old server and sends only the result. So this server never learns an
//! address or key of the old one, and everything here is checked like something that a
//! person typed.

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
    log::Entry,
    order,
    overrides::{self, Override, Place},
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

#[derive(Clone, Copy, Deserialize)]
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
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let made = body.make(&mut tx, access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(made)))
}

impl MoveIn {
    /// Lock the server first, unless it is new. Whoever calls this undoes everything when it
    /// fails.
    pub async fn make(&self, db: &mut PgConnection, access: Access) -> Result<Made> {
        self.require_allowed(&access)?;
        self.require_room(db, access.server_id).await?;
        // First, so that it comes before what it made in the log.
        Entry::new("moved_in").detail("from", self.from).add(db, &access).await?;
        if let Some(permissions) = self.everyone {
            roles::set_everyone(db, &access, permissions).await?;
        }
        let roles = self.make_roles(db, &access).await?;
        // The new roles moved the others up, also those of the caller.
        let access = Access::load(db, access.server_id, access.user_id).await?;
        let maker = Maker { everyone: roles::everyone(db, access.server_id).await?, access, roles };
        maker.rows(db, None, &self.rows).await?;
        for group in &self.groups {
            let name = text::name("The group name", &group.name, 60)?;
            let id = channels::insert_group(db, &maker.access, &name).await?;
            maker.overrides(db, Place::Group(id), &group.overrides).await?;
            maker.rows(db, Some(id), &group.rows).await?;
        }
        let server_id = maker.access.server_id;
        events::emit(db, server_id, Event::AccessChanged).await?;
        events::emit(db, server_id, Event::ChannelsChanged).await?;
        Ok(Made { roles: maker.roles })
    }

    fn channels(&self) -> impl Iterator<Item = &Channel> {
        self.all_rows().filter_map(|row| match row {
            Row::Channel(channel) => Some(channel),
            Row::Spacer(_) => None,
        })
    }

    fn all_rows(&self) -> impl Iterator<Item = &Row> {
        self.rows.iter().chain(self.groups.iter().flat_map(|group| &group.rows))
    }

    fn all_overrides(&self) -> impl Iterator<Item = &Exception> {
        let groups = self.groups.iter().flat_map(|group| &group.overrides);
        groups.chain(self.channels().flat_map(|channel| channel.overrides.iter().flatten()))
    }

    /// Everything is new, so what counts is what the person may do in the server as a whole.
    /// What a role or override allows is checked where it is made.
    fn require_allowed(&self, access: &Access) -> Result<()> {
        // Nobody becomes an administrator without someone choosing them here.
        let administers = |p: &Permissions| p.contains(Permissions::ADMINISTRATOR);
        if self.everyone.iter().chain(self.roles.iter().map(|r| &r.permissions)).any(administers) {
            return invalid("Administrator rights cannot be moved in.");
        }
        let has_channels = self.channels().next().is_some();
        let has_spacers = self.all_rows().any(|row| matches!(row, Row::Spacer(_)));
        let changes_sound =
            self.channels().any(|c| c.sound.is_some_and(|sound| sound != Sound::default()));
        // A channel in a group with settings of its own does not follow, even without any.
        let sets_access = self.all_overrides().next().is_some()
            || self.channels().any(|channel| channel.overrides.is_some());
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
        if self.all_overrides().count() > MOST_OVERRIDES {
            return invalid("These channels have too many settings for roles.");
        }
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
                self.groups.len(),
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

    async fn make_roles(&self, db: &mut PgConnection, access: &Access) -> Result<Vec<Uuid>> {
        if self.roles.is_empty() {
            return Ok(vec![]);
        }
        access.require_above(0)?;
        let count = self.roles.len() as i32;
        roles::make_room(db, access.server_id, count).await?;
        let mut ids = Vec::new();
        for (role, position) in self.roles.iter().zip((1..=count).rev()) {
            let name = text::name("The role name", &role.name, 40)?;
            require_grantable(access.server, role.permissions)?;
            let nothing = (Permissions::NONE, &Limits::NONE);
            require_settable(&access.limits, nothing, (role.permissions, &Limits::NONE))?;
            let role =
                roles::insert(db, access.server_id, &name, position, role.permissions, role.color)
                    .await?;
            roles::created(&role).add(db, access).await?;
            ids.push(role.id);
        }
        Ok(ids)
    }
}

/// Makes channels once the roles are there.
struct Maker {
    access: Access,
    everyone: Uuid,
    roles: Vec<Uuid>,
}

impl Maker {
    async fn rows(
        &self,
        db: &mut PgConnection,
        group_id: Option<Uuid>,
        rows: &[Row],
    ) -> Result<()> {
        let server_id = self.access.server_id;
        let first = order::last_channel(db, server_id, group_id).await?;
        for (position, row) in (first..).zip(rows) {
            match row {
                Row::Channel(channel) => self.channel(db, group_id, position, channel).await?,
                Row::Spacer(look) => {
                    let spacer = look.insert(db, server_id, group_id, position).await?;
                    spacers::entry("spacer_created", &spacer).add(db, &self.access).await?;
                }
            }
        }
        Ok(())
    }

    async fn channel(
        &self,
        db: &mut PgConnection,
        group_id: Option<Uuid>,
        position: i32,
        channel: &Channel,
    ) -> Result<()> {
        if channel.sound.is_some() {
            channels::require_voice(channel.kind)?;
        }
        let new = New {
            group_id,
            name: &text::name("The channel name", &channel.name, 60)?,
            topic: &text::line("The topic", &channel.topic, 250)?,
            position,
            kind: channel.kind,
            sound: channel.sound.unwrap_or_default().check()?,
        };
        let id = new.insert(db, self.access.server_id).await?;
        new.entry(id).add(db, &self.access).await?;
        let Some(own) = &channel.overrides else { return Ok(()) };
        sqlx::query("UPDATE channels SET follows_group = false WHERE id = $1")
            .bind(id)
            .execute(&mut *db)
            .await?;
        self.overrides(db, Place::Channel(id), own).await
    }

    async fn overrides(
        &self,
        db: &mut PgConnection,
        place: Place,
        exceptions: &[Exception],
    ) -> Result<()> {
        let mut done = Vec::new();
        for Exception { to, allow, deny } in exceptions {
            let role_id = match to {
                To::Everyone => self.everyone,
                To::Role(index) => match self.roles.get(*index) {
                    Some(id) => *id,
                    None => return invalid("There is no role with that number."),
                },
            };
            // The second one would replace the first, and could open what that one closed.
            if done.contains(&role_id) {
                return invalid("A role has two settings in the same place.");
            }
            done.push(role_id);
            let change = Override::of_role(role_id, Rules { allow: *allow, deny: *deny });
            // Nothing is in force here yet, so it takes having the permission in the server.
            overrides::write(db, &self.access, place, self.access.server, &change).await?;
        }
        Ok(())
    }
}
