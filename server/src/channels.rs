use std::collections::HashSet;

use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access, require_changes},
    ai,
    auth::Caller,
    backgrounds::{self, Background},
    color::Color,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Query, present},
    forms, guests,
    incidents::{self, Incident},
    log::{self, Entry},
    order,
    overrides::{self, Override, Place},
    permissions::Permissions,
    pets::{self, Pet},
    place_roles::{self, Settings},
    previews::{self, Trial},
    slow_mode,
    sound::Sound,
    spacers::{self, Spacer},
    temporary::{self, Temporary},
    text,
};

type State = axum::extract::State<App>;

pub const CHANNELS_PER_SERVER: i64 = 500;
pub const GROUPS_PER_SERVER: i64 = 100;

#[derive(Serialize, sqlx::FromRow)]
pub struct Group {
    id: Uuid,
    /// The group that this one lies in.
    parent_id: Option<Uuid>,
    /// Whether it uses the overrides of that group instead of having its own.
    follows_parent: bool,
    name: String,
    /// Its place among the groups that this person sees, where those in a group come right
    /// after it. The stored number would show that others lie in between.
    position: i32,
    /// What this person may do here, and in every channel that follows the group.
    #[sqlx(skip)]
    permissions: Permissions,
}

/// Text channels hold messages. Voice channels hold calls and screen shares.
#[derive(Clone, Copy, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Kind {
    Text,
    Voice,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Channel {
    pub id: Uuid,
    group_id: Option<Uuid>,
    name: String,
    topic: String,
    /// Its place among the channels and spacers that this person sees, for the same reason.
    pub position: i32,
    kind: Kind,
    /// Only voice channels use it.
    #[sqlx(flatten)]
    sound: Sound,
    /// Shown with the name in the list.
    emoji: Option<String>,
    /// The color of its icon in the list.
    color: Option<Color>,
    /// What stands behind its messages.
    #[sqlx(skip)]
    background: Option<Background>,
    /// How long everyone waits between two messages. 0 when slow mode is off.
    slow_mode_seconds: i32,
    /// How many seconds this person still has to wait before they can write here.
    #[sqlx(skip)]
    slow_mode_wait: i32,
    /// Whether people inside can let in someone who lacks `connect`, for one visit.
    allows_visitors: bool,
    /// Its forms, without their fields.
    forms: sqlx::types::Json<Vec<forms::Short>>,
    /// Whether a new message outside threads needs one of them.
    form_only: bool,
    /// Whether it uses its group's overrides instead of having its own.
    follows_group: bool,
    /// The newest message this person has read.
    read_seq: i64,
    /// Unread messages outside threads, counted up to 100.
    unread: i64,
    /// Unread messages outside threads that mention this person, up to 100.
    mentions: i64,
    /// What this person may do here.
    #[sqlx(skip)]
    permissions: Permissions,
    /// A moderator muted this person here, until a moderator ends it.
    #[sqlx(skip)]
    muted: bool,
    /// The same for their camera.
    #[sqlx(skip)]
    camera_stopped: bool,
    /// A moderator took this person out of the call here. They can come back once it has
    /// ended, or when a moderator lets them.
    #[sqlx(skip)]
    removed: bool,
    /// Set for a channel that goes away once it has been empty for a while.
    #[sqlx(skip)]
    pub temporary: Option<Temporary>,
    /// Set where the host's own AI is allowed.
    #[sqlx(skip)]
    ai: Option<ai::Allowed>,
    /// Set for the text channel of something broken. Left out otherwise.
    #[sqlx(skip)]
    #[serde(skip_serializing_if = "Option::is_none")]
    incident: Option<Incident>,
    /// Only a voice channel can have one.
    #[sqlx(skip)]
    pet: Option<Pet>,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    kind: Kind,
    #[serde(default)]
    topic: String,
    group_id: Option<Uuid>,
    /// Set these here to create a private channel that is never briefly public.
    #[serde(default)]
    overrides: Vec<Override>,
    /// Left out: follows the group, if there is one. With overrides, or when this is
    /// false, the channel starts with a copy of the group's overrides, changed by these.
    follows_group: Option<bool>,
    /// Left out: the normal one. Only for a voice channel that stays.
    sound: Option<Sound>,
    /// Makes a voice channel that goes away by itself.
    temporary: Option<temporary::Create>,
}

/// A channel keeps its kind, because what it holds depends on it.
#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    topic: Option<String>,
    /// Left out: no change. Null: take the channel out of its group.
    #[serde(default, deserialize_with = "present")]
    group_id: Option<Option<Uuid>>,
    /// The channel or spacer in the same group that this one should come right after. Null:
    /// first.
    /// Left out: a channel that moves to another group comes last there.
    #[serde(default, deserialize_with = "present")]
    after: Option<Option<Uuid>>,
    /// True drops the channel's own overrides for those of its group. False copies the
    /// group's, and stops following.
    follows_group: Option<bool>,
    /// Only for a voice channel.
    sound: Option<Sound>,
    /// Left out: no change. Null: none.
    #[serde(default, deserialize_with = "present")]
    emoji: Option<Option<String>>,
    #[serde(default, deserialize_with = "present")]
    color: Option<Option<Color>>,
    /// 0 turns slow mode off.
    slow_mode_seconds: Option<i32>,
    /// Only for a voice channel that stays.
    allows_visitors: Option<bool>,
    /// Whether a new message needs a form. Only for a channel that has one.
    form_only: Option<bool>,
}

#[derive(Deserialize)]
pub struct CreateGroup {
    name: String,
    /// The group to put it in. It follows that one.
    parent_id: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct UpdateGroup {
    name: Option<String>,
    /// Left out: no change. Null: take it out of the group around it.
    #[serde(default, deserialize_with = "present")]
    parent_id: Option<Option<Uuid>>,
    /// True drops the group's own overrides for those of the group around it. False copies
    /// those, and stops following.
    follows_parent: Option<bool>,
    /// The group in the same place that this one should come right after. Null: first.
    /// Left out: a group that moves comes last there.
    #[serde(default, deserialize_with = "present")]
    after: Option<Option<Uuid>>,
}

/// What one person sees in the channel list.
pub struct Listed {
    pub groups: Vec<Group>,
    pub channels: Vec<Channel>,
    pub spacers: Vec<Spacer>,
}

pub async fn listed(db: &mut PgConnection, access: &Access) -> Result<Listed> {
    let mut channels = visible(&mut *db, access).await?;
    let groups = groups(&mut *db, access, &channels).await?;
    let mut spacers = spacers::visible(db, access).await?;
    // A group without anything to open in it is left out, and so are its spacers.
    spacers.retain(|s| s.group_id.is_none_or(|id| groups.iter().any(|g| g.id == id)));
    order::number(&mut channels, &mut spacers);
    // Apps show them in this order, and the channels of teams are stored last.
    channels.sort_by_key(|channel| channel.position);
    Ok(Listed { groups, channels, spacers })
}

/// The channels that `access` can see, each with its unread counts and the position that is
/// stored.
async fn visible(db: &mut PgConnection, access: &Access) -> Result<Vec<Channel>> {
    let ids = access.visible_channels(&mut *db).await?;
    let mut channels: Vec<Channel> = sqlx::query_as(
        "SELECT c.id, c.group_id, c.name, c.topic, c.position, c.kind, c.emoji, c.color,
             c.sound_mode, c.sound_kbps, c.slow_mode_seconds,
             c.allows_visitors, c.follows_group, c.form_only,
             coalesce((SELECT json_agg(json_build_object('id', f.id, 'version', f.version,
                     'name', f.name) ORDER BY f.id)
                 FROM forms f WHERE f.channel_id = c.id), '[]') AS forms,
             read.seq AS read_seq, unread.count AS unread, mentioned.count AS mentions
         FROM channels c
         JOIN members m ON m.server_id = c.server_id AND m.user_id = $2
         LEFT JOIN read_markers r ON r.channel_id = c.id AND r.user_id = $2
         CROSS JOIN LATERAL (SELECT greatest(r.seq, m.joined_seq) AS seq) read
         CROSS JOIN LATERAL (
             SELECT count(*) FROM (
                 SELECT FROM messages x
                 WHERE x.channel_id = c.id AND x.thread_root_id IS NULL AND x.seq > read.seq
                     -- A new stream makes nothing unread.
                     AND c.kind = 'text'
                     AND x.deleted_at IS NULL
                     -- Nobody wrote the message that starts a talk of a game club.
                     AND NOT x.is_talk
                     -- The server's own lines are news to all but whoever caused them.
                     AND coalesce(x.author_id, x.by_id) IS DISTINCT FROM $2
                 LIMIT 100) few) unread
         CROSS JOIN LATERAL (
             SELECT count(*) FROM (
                 SELECT FROM mentions x JOIN messages w ON w.id = x.message_id
                 WHERE x.user_id = $2 AND x.channel_id = c.id AND x.seq > read.seq
                     AND w.thread_root_id IS NULL
                 LIMIT 100) few) mentioned
         WHERE c.id = ANY($1) ORDER BY c.position, c.id",
    )
    .bind(&ids)
    .bind(access.user_id)
    .fetch_all(&mut *db)
    .await?;
    let mut temporary = temporary::among(&mut *db, &ids).await?;
    let mut backgrounds = backgrounds::among(&mut *db, &ids).await?;
    let mut incidents = incidents::among(&mut *db, access, &ids).await?;
    let mut pets = pets::among(&mut *db, &ids).await?;
    let waits = slow_mode::waits(&mut *db, access, &ids).await?;
    let mut allowed = ai::allowed_in(&mut *db, &ids).await?;
    for channel in &mut channels {
        let ai = allowed.iter().position(|ai| ai.channel_id == channel.id);
        channel.ai = ai.map(|at| allowed.swap_remove(at));
        channel.pet = pets.remove(&channel.id);
        channel.slow_mode_wait = waits.get(&channel.id).copied().unwrap_or(0);
        channel.background = backgrounds.remove(&channel.id);
        channel.temporary = temporary.remove(&channel.id);
        channel.incident = incidents.remove(&channel.id);
        channel.permissions = access.channel(channel.id);
        channel.muted = access.is_muted_in(channel.id);
        channel.camera_stopped = access.has_camera_stopped_in(channel.id);
        channel.removed = access.is_removed_from(channel.id);
    }
    Ok(channels)
}

/// Whoever has any of these in a group may know that it is there.
const MANAGING: Permissions = Permissions::ANY_OF_CHANNELS.and(
    Permissions::MANAGE_ROLES
        .and(Permissions::CHANGE_CHANNEL_PERMISSIONS)
        .and(Permissions::EXPLAIN_ACCESS),
);

/// Leaves out groups that hold nothing the person can see or manage, because the name
/// alone could give a private group away. A group in a group counts as something in it.
async fn groups(
    db: &mut PgConnection,
    access: &Access,
    channels: &[Channel],
) -> Result<Vec<Group>> {
    // Each group comes right before those in it, also for apps that know of no such groups.
    let mut groups: Vec<Group> = sqlx::query_as(
        "SELECT g.id, g.parent_id, g.follows_parent, g.name, g.position
         FROM channel_groups g LEFT JOIN channel_groups p ON p.id = g.parent_id
         WHERE g.server_id = $1
         ORDER BY coalesce(p.position, g.position), coalesce(p.id, g.id),
             g.parent_id IS NOT NULL, g.position, g.id",
    )
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    for group in &mut groups {
        group.permissions = access.group(group.id);
    }
    let shown = |g: &Group| {
        g.permissions.has_any(MANAGING) || channels.iter().any(|c| c.group_id == Some(g.id))
    };
    let around: HashSet<Uuid> =
        groups.iter().filter(|g| shown(g)).filter_map(|g| g.parent_id).collect();
    groups.retain(|g| around.contains(&g.id) || shown(g));
    for (place, group) in (0..).zip(&mut groups) {
        group.position = place;
    }
    Ok(groups)
}

/// Checks that this many more channels fit. Lock the server first.
pub async fn require_room(db: &mut PgConnection, server_id: Uuid, more: i64) -> Result<()> {
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM channels WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    if count + more > CHANNELS_PER_SERVER {
        return Err(Error::Conflict("This server has too many channels."));
    }
    Ok(())
}

/// Gives a new server somewhere to start.
pub async fn insert_first(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    sqlx::query(
        "INSERT INTO channels (id, server_id, name, topic, position, kind)
         VALUES ($1, $3, 'general', '', 0, 'text'), ($2, $3, 'Lounge', '', 0, 'voice')",
    )
    .bind(Uuid::now_v7())
    .bind(Uuid::now_v7())
    .bind(server_id)
    .execute(db)
    .await?;
    Ok(())
}

/// A channel to add. Its texts are checked already.
pub struct New<'a> {
    pub group_id: Option<Uuid>,
    pub name: &'a str,
    pub topic: &'a str,
    pub position: i32,
    pub kind: Kind,
    pub sound: Sound,
}

impl New<'_> {
    /// It follows its group, if it is in one.
    pub async fn insert(&self, db: &mut PgConnection, server_id: Uuid) -> Result<Uuid> {
        let id = Uuid::now_v7();
        sqlx::query(
            "INSERT INTO channels
                 (id, server_id, group_id, name, topic, position, kind, follows_group,
                  sound_mode, sound_kbps)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
        )
        .bind(id)
        .bind(server_id)
        .bind(self.group_id)
        .bind(self.name)
        .bind(self.topic)
        .bind(self.position)
        .bind(self.kind)
        .bind(self.group_id.is_some())
        .bind(self.sound.mode())
        .bind(self.sound.kbps())
        .execute(db)
        .await?;
        Ok(id)
    }

    /// For the log.
    pub fn entry(&self, id: Uuid) -> Entry {
        Entry::new("channel_created")
            .place(Place::Channel(id))
            .detail("name", self.name)
            .detail("kind", self.kind)
            .detail_if("topic", (!self.topic.is_empty()).then_some(self.topic))
    }
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Channel>)> {
    let name = text::name("The channel name", &body.name, 60)?;
    let topic = text::line("The topic", &body.topic, 250)?;
    if body.sound.is_some() {
        require_voice(body.kind)?;
    }
    let sound = body.sound.unwrap_or_default().check()?;
    if body.temporary.is_some() {
        app.limits.temporary_channel(caller.user_id)?;
        let plain = body.overrides.is_empty() && body.follows_group != Some(false);
        // A higher bitrate costs the host more, so only who manages channels chooses it.
        let plain = plain && body.sound.is_none();
        if body.kind != Kind::Voice || body.group_id.is_none() || !plain || !topic.is_empty() {
            return invalid(
                "A temporary channel is a voice channel that follows a group. It has no topic or sound of its own.",
            );
        }
    }
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    // Someone who manages one group can add channels to that group only.
    let held = match (body.group_id, &body.temporary) {
        (Some(group_id), temporary) => {
            let allowed = match temporary {
                Some(_) => access.require_in(group_id, Permissions::MAKE_TEMPORARY_CHANNELS),
                None => access.require_managing(group_id, Permissions::MAKE_CHANNELS),
            };
            enter_group(&mut tx, &access, group_id, allowed).await?;
            access.group(group_id)
        }
        (None, _) => {
            access.require(Permissions::MAKE_CHANNELS)?;
            access.server
        }
    };
    let grantable =
        body.group_id.map_or(access.grantable(), |group| access.grantable_in_group(group));
    let in_group = body.group_id.is_some();
    if body.follows_group == Some(true) && !in_group {
        return invalid("Only a channel in a group can follow one.");
    }
    // Overrides, or a choice not to follow the group.
    let own = !body.overrides.is_empty() || (in_group && body.follows_group == Some(false));
    let sound_changed = body.sound.is_some() && sound != Sound::default();
    if own && !held.contains(Permissions::CHANGE_CHANNEL_PERMISSIONS)
        || sound_changed && !held.contains(Permissions::CHANGE_CHANNEL_SOUND)
    {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    require_room(&mut tx, server_id, 1).await?;
    if let Some(temporary) = &body.temporary {
        temporary.check(&app, &mut tx, &access).await?;
    }
    // Only people who manage channels decide the order, so these stay last.
    let position = match &body.temporary {
        Some(_) => i32::MAX,
        None => order::last_channel(&mut tx, server_id, body.group_id).await?,
    };
    let new = New {
        group_id: body.group_id,
        name: &name,
        topic: &topic,
        position,
        kind: body.kind,
        sound,
    };
    let id = new.insert(&mut tx, server_id).await?;
    let mut entry = new.entry(id);
    let mut temporary = None;
    if let Some(wanted) = &body.temporary {
        temporary = Some(wanted.save(&mut tx, id, caller.user_id).await?);
        entry = entry.detail("temporary", true);
    }
    entry.add(&mut tx, &access).await?;
    if temporary.is_some() {
        place_roles::give_to_maker(&mut tx, server_id, id, caller.user_id).await?;
    }
    // It starts with what the group says. So lifting any of that takes an override, which is
    // checked like any other.
    if own {
        overrides::stop_following(&mut tx, &[id]).await?;
    }
    for change in &body.overrides {
        overrides::write(&mut tx, &access, Place::Channel(id), grantable, change).await?;
    }
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let seen = listed(&mut db, &access).await?.channels;
    let channel = Channel {
        id,
        group_id: body.group_id,
        name,
        topic,
        position: seen.iter().find(|c| c.id == id).map_or(0, |c| c.position),
        kind: body.kind,
        sound,
        emoji: None,
        color: None,
        background: None,
        slow_mode_seconds: 0,
        slow_mode_wait: 0,
        allows_visitors: false,
        forms: sqlx::types::Json(Vec::new()),
        form_only: false,
        follows_group: in_group && !own,
        read_seq: 0,
        unread: 0,
        mentions: 0,
        permissions: access.channel(id),
        muted: false,
        camera_stopped: false,
        removed: false,
        temporary,
        ai: None,
        incident: None,
        pet: None,
    };
    Ok((StatusCode::CREATED, Json(channel)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(mut trial): Query<Trial>,
    Json(body): Json<Update>,
) -> Result<Response> {
    let name = body.name.map(|n| text::name("The channel name", &n, 60)).transpose()?;
    let emoji = body.emoji.map(|e| e.map(|e| one_emoji(&e)).transpose()).transpose()?;
    let topic = body.topic.map(|t| text::line("The topic", &t, 250)).transpose()?;
    let sound = body.sound.map(Sound::check).transpose()?;
    let slow_mode = body.slow_mode_seconds.map(slow_mode::check).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let (kind, old_sound) = kind_and_sound(&mut tx, channel_id).await?;
    let sets_sound = sound.is_some();
    let sound = sound.unwrap_or(old_sound);
    let server_id = access.server_id;
    let (old_name, old_topic, old_group, followed): (String, String, Option<Uuid>, bool) =
        sqlx::query_as("SELECT name, topic, group_id, follows_group FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_one(&mut *tx)
            .await?;
    let (old_emoji, old_color, old_slow_mode, allowed_visitors, old_form_only): (
        Option<String>,
        Option<Color>,
        i32,
        bool,
        bool,
    ) = sqlx::query_as(
        "SELECT emoji, color, slow_mode_seconds, allows_visitors, form_only
         FROM channels WHERE id = $1",
    )
    .bind(channel_id)
    .fetch_one(&mut *tx)
    .await?;
    let emoji = emoji.unwrap_or_else(|| old_emoji.clone());
    let color = body.color.unwrap_or(old_color);
    let slow_mode = slow_mode.unwrap_or(old_slow_mode);
    let allows_visitors = body.allows_visitors.unwrap_or(allowed_visitors);
    let form_only = body.form_only.unwrap_or(old_form_only);
    let before = trial.start(&mut tx, &access, Place::Channel(channel_id)).await?;
    let group = body.group_id.unwrap_or(old_group);
    let moved = group != old_group;
    // A move alone never changes who can get in: the channel keeps what it had.
    let follow = body.follows_group.unwrap_or(followed && !moved);
    let new_overrides = follow && (moved || !followed);
    let changes_access = new_overrides || (followed && body.follows_group == Some(false));

    let mut needed = Permissions::NONE;
    let is_renamed = name.as_ref().is_some_and(|name| *name != old_name)
        || topic.as_ref().is_some_and(|topic| *topic != old_topic);
    let is_restyled = emoji != old_emoji || color != old_color;
    if is_renamed || is_restyled || form_only != old_form_only {
        needed = needed | Permissions::MANAGE_CHANNELS;
    }
    if sound != old_sound {
        needed = needed | Permissions::CHANGE_CHANNEL_SOUND;
    }
    if slow_mode != old_slow_mode {
        needed = needed | Permissions::MANAGE_MESSAGES;
    }
    if allows_visitors != allowed_visitors {
        // It decides who can get in, like an override.
        needed = needed | Permissions::CHANGE_CHANNEL_PERMISSIONS;
    }
    if allows_visitors && !allowed_visitors {
        // Nobody can hand out what they lack.
        needed = needed | Permissions::CONNECT;
    }
    if moved || body.after.is_some() {
        needed = needed | Permissions::ARRANGE_CHANNELS;
    }
    if changes_access {
        needed = needed | Permissions::CHANGE_CHANNEL_PERMISSIONS;
        if new_overrides || !moved {
            // Following shows who can get into the group, so it takes more.
            needed = needed | Permissions::MANAGE_CHANNELS;
        }
    }
    let mut any = Permissions::ANY_OF_CHANNELS;
    if body.slow_mode_seconds.is_some() {
        any = any | Permissions::MANAGE_MESSAGES;
    }
    require_changes(access.channel(channel_id), needed, any)?;
    if sets_sound {
        require_voice(kind)?;
    }
    if allows_visitors && !allowed_visitors {
        require_voice(kind)?;
        if temporary::find(&mut tx, channel_id).await?.is_some() {
            return Err(Error::Conflict("A temporary channel can't let in visitors."));
        }
    }
    if form_only && !old_form_only {
        forms::require_some(&mut tx, channel_id).await?;
    }

    if moved || follow != followed {
        temporary::keep_following(&mut tx, channel_id).await?;
    }
    // Also when it is already in the group: following shows who can get in there.
    if let Some(group_id) = group.filter(|_| moved || new_overrides) {
        let mut needed = Permissions::NONE;
        if moved {
            needed = needed | Permissions::ARRANGE_CHANNELS;
        }
        if new_overrides {
            needed = needed | Permissions::MANAGE_CHANNELS;
        }
        let allowed = access.require_managing(group_id, needed);
        enter_group(&mut tx, &access, group_id, allowed).await?;
    }
    if new_overrides {
        let Some(group_id) = group else {
            return invalid("The channel is not in a group.");
        };
        // Following shows who can get in there, so it takes seeing the group.
        if !access.can_view(group_id) {
            return invalid("There is no such channel group.");
        }
        overrides::follow(&mut tx, &access, Place::Channel(channel_id), group_id).await?;
    } else if followed && !follow {
        overrides::stop_following(&mut tx, &[channel_id]).await?;
    }
    let last = match body.after {
        None if moved => Some(order::last_channel(&mut tx, server_id, group).await?),
        _ => None,
    };
    sqlx::query(
        "UPDATE channels SET
             name = coalesce($2, name),
             topic = coalesce($3, topic),
             group_id = $4,
             follows_group = $5,
             position = coalesce($6, position),
             emoji = $7,
             color = $8,
             sound_mode = $9,
             sound_kbps = $10,
             slow_mode_seconds = $11,
             allows_visitors = $12,
             form_only = $13
         WHERE id = $1",
    )
    .bind(channel_id)
    .bind(&name)
    .bind(&topic)
    .bind(group)
    .bind(follow)
    .bind(last)
    .bind(&emoji)
    .bind(color)
    .bind(sound.mode())
    .bind(sound.kbps())
    .bind(slow_mode)
    .bind(allows_visitors)
    .bind(form_only)
    .execute(&mut *tx)
    .await?;
    let mut reordered = false;
    if let Some(after) = body.after {
        if temporary::find(&mut tx, channel_id).await?.is_some() {
            return Err(Error::Conflict("A temporary channel is always last in its group."));
        }
        reordered = order::place_channel(&mut tx, &access, group, channel_id, after).await?;
    }
    // Not which groups: the other one may be hidden from whoever reads this.
    Entry::new("channel_updated")
        .place(Place::Channel(channel_id))
        .change("name", &old_name, name.as_ref().unwrap_or(&old_name))
        .change("topic", &old_topic, topic.as_ref().unwrap_or(&old_topic))
        .change("emoji", &old_emoji, &emoji)
        .change("color", old_color, color)
        .change("moved", false, moved)
        .change("reordered", false, reordered && !moved)
        .change("follows_group", followed, follow)
        .change("allows_visitors", allowed_visitors, allows_visitors)
        .change("sound_mode", old_sound.mode(), sound.mode())
        .change("sound_kbps", old_sound.kbps(), sound.kbps())
        .change("slow_mode_seconds", old_slow_mode, slow_mode)
        .change("form_only", old_form_only, form_only)
        .add_if_changed(&mut tx, &access)
        .await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    if new_overrides {
        events::emit(&mut tx, access.server_id, Event::AccessChanged).await?;
    }
    let after = Settings::of_channel(&mut tx, channel_id).await?;
    let closes = allowed_visitors && !allows_visitors && !trial.dry_run;
    let place = Place::Channel(channel_id);
    let done = previews::finish(tx, &access, trial, before, &after, place).await?;
    if closes {
        // Those inside have to go already. This is for when it is allowed again at once.
        app.knocks.end_visits(channel_id);
    }
    Ok(done)
}

/// Deletes the channel and every message in it.
pub async fn delete(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::DELETE_CHANNELS)?;
    remove(&mut tx, access.server_id, channel_id, Some(caller.user_id)).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok(StatusCode::NO_CONTENT)
}

/// Lock the server first. `actor` is empty when the server does it by itself.
pub async fn remove(
    db: &mut PgConnection,
    server_id: Uuid,
    channel_id: Uuid,
    actor: Option<Uuid>,
) -> Result<()> {
    let place = Place::Channel(channel_id);
    let (name, topic, kind, messages): (String, String, Kind, i64) = sqlx::query_as(
        "SELECT name, topic, kind,
             (SELECT count(*) FROM messages m WHERE m.channel_id = c.id AND m.deleted_at IS NULL)
         FROM channels c WHERE id = $1",
    )
    .bind(channel_id)
    .fetch_one(&mut *db)
    .await?;
    Entry::new("channel_deleted")
        .place(place)
        .detail("name", name)
        .detail("kind", kind)
        .detail_if("topic", (!topic.is_empty()).then_some(topic))
        .detail("messages", messages)
        .add_by(db, server_id, actor)
        .await?;
    guests::end_in_channel(db, channel_id, actor).await?;
    log::before_deleting(db, server_id, place).await?;
    sqlx::query("DELETE FROM channels WHERE id = $1").bind(channel_id).execute(&mut *db).await?;
    events::emit(db, server_id, Event::ChannelsChanged).await?;
    Ok(())
}

/// Fails if this person can't have another temporary channel now. Whoever calls this checks the
/// permission, and locks the server first.
pub async fn check_temporary(app: &App, db: &mut PgConnection, access: &Access) -> Result<()> {
    require_room(db, access.server_id, 1).await?;
    temporary::Create::default().check(app, db, access).await?;
    app.limits.temporary_channel(access.user_id)
}

/// Makes a temporary channel for a game, as if this person had made it themselves. Call
/// `check_temporary` first.
pub async fn make_temporary(
    db: &mut PgConnection,
    access: &Access,
    group_id: Uuid,
    game: &str,
) -> Result<Uuid> {
    // As long as a name can be.
    let name: String = game.chars().take(60).collect();
    let new = New {
        group_id: Some(group_id),
        name: name.trim_end(),
        topic: "",
        position: i32::MAX,
        kind: Kind::Voice,
        sound: Sound::default(),
    };
    let id = new.insert(db, access.server_id).await?;
    temporary::Create::default().save(db, id, access.user_id).await?;
    new.entry(id).detail("temporary", true).add(db, access).await?;
    place_roles::give_to_maker(db, access.server_id, id, access.user_id).await?;
    events::emit(db, access.server_id, Event::ChannelsChanged).await?;
    Ok(id)
}

/// Makes a temporary channel in the same group as another one, with the same sound. It
/// belongs to nobody. Whoever calls this copies the overrides that the other one has.
pub async fn insert_like(db: &mut PgConnection, id: Uuid, other: Uuid, name: &str) -> Result<()> {
    sqlx::query(
        "INSERT INTO channels
             (id, server_id, group_id, name, topic, position, kind, follows_group,
              sound_mode, sound_kbps)
         SELECT $1, server_id, group_id, $3, '', $4, kind, follows_group, sound_mode, sound_kbps
         FROM channels WHERE id = $2",
    )
    .bind(id)
    .bind(other)
    .bind(name)
    .bind(i32::MAX)
    .execute(&mut *db)
    .await?;
    sqlx::query("INSERT INTO temporary_channels (channel_id) VALUES ($1)")
        .bind(id)
        .execute(db)
        .await?;
    Ok(())
}

pub fn require_voice(kind: Kind) -> Result<()> {
    if kind != Kind::Voice {
        return invalid("Only voice channels have that.");
    }
    Ok(())
}

async fn kind_and_sound(db: &mut PgConnection, channel_id: Uuid) -> Result<(Kind, Sound)> {
    #[derive(sqlx::FromRow)]
    struct Row {
        kind: Kind,
        #[sqlx(flatten)]
        sound: Sound,
    }
    let row: Row =
        sqlx::query_as("SELECT kind, sound_mode, sound_kbps FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_one(db)
            .await?;
    Ok((row.kind, row.sound))
}

pub async fn kind(db: &mut PgConnection, channel_id: Uuid) -> Result<Kind> {
    let kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(db)
        .await?;
    Ok(kind)
}

/// The server that a channel is in. It never changes.
pub async fn server_of(app: &App, channel_id: Uuid) -> Result<Uuid> {
    let id = sqlx::query_scalar("SELECT server_id FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&app.db)
        .await?;
    Ok(id)
}

pub async fn name(db: &mut PgConnection, channel_id: Uuid) -> Result<String> {
    let name = sqlx::query_scalar("SELECT name FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(db)
        .await?;
    Ok(name)
}

pub async fn create_group(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<CreateGroup>,
) -> Result<(StatusCode, Json<Group>)> {
    let name = text::name("The group name", &body.name, 60)?;
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    // Someone who manages one group can add groups to that group only.
    match body.parent_id {
        Some(parent_id) => {
            let allowed = access.require_managing(parent_id, Permissions::ARRANGE_CHANNELS);
            enter_group(&mut tx, &access, parent_id, allowed).await?;
            require_outer(&mut tx, parent_id).await?;
        }
        None => access.require(Permissions::ARRANGE_CHANNELS)?,
    }
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM channel_groups WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= GROUPS_PER_SERVER {
        return Err(Error::Conflict("This server has too many channel groups."));
    }
    let follows = body.parent_id.is_some();
    let id = insert_group(&mut tx, server_id, body.parent_id, follows, &name).await?;
    group_created(id, &name).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    let group = one_group(&mut tx, server_id, id, caller).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(group)))
}

/// Adds a group after all others, in `parent_id` if there is one. The name and whether the outer
/// one can hold groups are checked already.
pub async fn insert_group(
    db: &mut PgConnection,
    server_id: Uuid,
    parent_id: Option<Uuid>,
    follows_parent: bool,
    name: &str,
) -> Result<Uuid> {
    let position = order::last_group(&mut *db, server_id, parent_id).await?;
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO channel_groups (id, server_id, parent_id, follows_parent, name, position)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(id)
    .bind(server_id)
    .bind(parent_id)
    .bind(follows_parent)
    .bind(name)
    .bind(position)
    .execute(db)
    .await?;
    Ok(id)
}

/// For the log.
pub fn group_created(id: Uuid, name: &str) -> Entry {
    Entry::new("group_created").place(Place::Group(id)).detail("name", name)
}

pub async fn update_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id)): Path<(Uuid, Uuid)>,
    Query(mut trial): Query<Trial>,
    Json(body): Json<UpdateGroup>,
) -> Result<Response> {
    let name = body.name.map(|n| text::name("The group name", &n, 60)).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = manage_group(&mut tx, server_id, group_id, caller).await?;
    let (old_name, old_parent, followed): (String, Option<Uuid>, bool) =
        sqlx::query_as("SELECT name, parent_id, follows_parent FROM channel_groups WHERE id = $1")
            .bind(group_id)
            .fetch_one(&mut *tx)
            .await?;
    let before = trial.start(&mut tx, &access, Place::Group(group_id)).await?;
    let parent = body.parent_id.unwrap_or(old_parent);
    let moved = parent != old_parent;
    // As for a channel, a move alone never changes who can get in.
    let follow = body.follows_parent.unwrap_or(followed && !moved);
    let new_overrides = follow && (moved || !followed);
    if new_overrides || (followed && body.follows_parent == Some(false)) {
        let mut needed = Permissions::CHANGE_CHANNEL_PERMISSIONS;
        if new_overrides || !moved {
            needed = needed | Permissions::MANAGE_CHANNELS;
        }
        access.require_in(group_id, needed)?;
    }
    if let Some(parent_id) = parent.filter(|_| moved || new_overrides) {
        let mut needed = Permissions::NONE;
        if moved {
            needed = needed | Permissions::ARRANGE_CHANNELS;
        }
        if new_overrides {
            needed = needed | Permissions::MANAGE_CHANNELS;
        }
        let allowed = access.require_managing(parent_id, needed);
        enter_group(&mut tx, &access, parent_id, allowed).await?;
    }
    if let Some(parent_id) = parent.filter(|_| moved) {
        if parent_id == group_id {
            return invalid("A group cannot lie in itself.");
        }
        require_outer(&mut tx, parent_id).await?;
        require_no_groups_in(&mut tx, group_id).await?;
    }
    if new_overrides {
        let Some(parent_id) = parent else {
            return invalid("The group is not in another group.");
        };
        // Following shows who can get in there, so it takes seeing the group.
        if !access.can_view(parent_id) {
            return invalid("There is no such channel group.");
        }
        overrides::follow(&mut tx, &access, Place::Group(group_id), parent_id).await?;
    } else if followed && !follow {
        overrides::stop_following_parent(&mut tx, &[group_id]).await?;
    }
    let last = match body.after {
        None if moved => Some(order::last_group(&mut tx, server_id, parent).await?),
        _ => None,
    };
    let name = name.unwrap_or_else(|| old_name.clone());
    sqlx::query(
        "UPDATE channel_groups SET name = $2, parent_id = $3, follows_parent = $4,
             position = coalesce($5, position)
         WHERE id = $1",
    )
    .bind(group_id)
    .bind(&name)
    .bind(parent)
    .bind(follow)
    .bind(last)
    .execute(&mut *tx)
    .await?;
    let mut reordered = false;
    if let Some(after) = body.after {
        // The same answer for a group that is hidden from them as for no group.
        if let Some(id) = after {
            let listed = listed(&mut tx, &access).await?;
            if !listed.groups.iter().any(|g| g.id == id) {
                return invalid("There is no such channel group to put it after.");
            }
        }
        reordered = order::place_group(&mut tx, server_id, parent, group_id, after).await?;
    }
    // Not which groups: the other one may be hidden from whoever reads this.
    Entry::new("group_updated")
        .place(Place::Group(group_id))
        .change("name", old_name, &name)
        .change("moved", false, moved)
        .change("reordered", false, reordered && !moved)
        .change("follows_parent", followed, follow)
        .add_if_changed(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    if new_overrides {
        events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    }
    let after = Settings::of_group(&mut tx, group_id).await?;
    let place = Place::Group(group_id);
    if let Some(effect) = previews::tried(&mut tx, &access, trial, before, &after, place).await? {
        tx.rollback().await?;
        return Ok(Json(effect).into_response());
    }
    let group = one_group(&mut tx, server_id, group_id, caller).await?;
    tx.commit().await?;
    Ok(Json(group).into_response())
}

/// Checks that a group can hold others: groups go one level deep.
async fn require_outer(db: &mut PgConnection, group_id: Uuid) -> Result<()> {
    let is_inner: bool =
        sqlx::query_scalar("SELECT parent_id IS NOT NULL FROM channel_groups WHERE id = $1")
            .bind(group_id)
            .fetch_one(db)
            .await?;
    if is_inner {
        return invalid("A group that lies in another group cannot hold groups.");
    }
    Ok(())
}

async fn require_no_groups_in(db: &mut PgConnection, group_id: Uuid) -> Result<()> {
    let holds_groups: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT FROM channel_groups WHERE parent_id = $1)")
            .bind(group_id)
            .fetch_one(db)
            .await?;
    if holds_groups {
        return invalid("A group that holds groups cannot lie in another group.");
    }
    Ok(())
}

/// Deletes the group and its spacers. Its channels stay, and so do the groups in it: they go
/// to the group around it, or outside every group. Those that followed it keep a copy of its
/// overrides, so that nothing private opens.
pub async fn delete_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = manage_group(&mut tx, server_id, group_id, caller).await?;
    let followers: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM channels WHERE group_id = $1 AND follows_group")
            .bind(group_id)
            .fetch_all(&mut *tx)
            .await?;
    overrides::stop_following(&mut tx, &followers).await?;
    let following: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM channel_groups WHERE parent_id = $1 AND follows_parent")
            .bind(group_id)
            .fetch_all(&mut *tx)
            .await?;
    overrides::stop_following_parent(&mut tx, &following).await?;
    let place = Place::Group(group_id);
    let (name, parent): (String, Option<Uuid>) =
        sqlx::query_as("SELECT name, parent_id FROM channel_groups WHERE id = $1")
            .bind(group_id)
            .fetch_one(&mut *tx)
            .await?;
    order::empty_group(&mut tx, server_id, parent, group_id).await?;
    Entry::new("group_deleted").place(place).detail("name", name).add(&mut tx, &access).await?;
    log::before_deleting(&mut tx, server_id, place).await?;
    sqlx::query("DELETE FROM channel_groups WHERE id = $1")
        .bind(group_id)
        .execute(&mut *tx)
        .await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// A group as the caller sees it in the list, after a change to it.
async fn one_group(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Uuid,
    caller: Caller,
) -> Result<Group> {
    let access = Access::load(&mut *db, server_id, caller.user_id).await?;
    let listed = listed(db, &access).await?;
    listed.groups.into_iter().find(|g| g.id == group_id).ok_or(Error::NotFound)
}

/// Locks the server, then checks that the caller may arrange this group.
async fn manage_group(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Uuid,
    caller: Caller,
) -> Result<Access> {
    let access = overrides::lock(db, server_id, caller).await?;
    overrides::require_group(db, server_id, group_id).await?;
    access.require_managing(group_id, Permissions::ARRANGE_CHANNELS)?;
    Ok(access)
}

/// One spelling for each emoji.
fn one_emoji(value: &str) -> Result<String> {
    let Some(emoji) = emojis::get(value) else {
        return invalid("The emoji must be a single emoji.");
    };
    Ok(emoji.as_str().to_owned())
}

/// Checks that a channel may be put in this group, where `allowed` says whether the person
/// has the permission for it. A group that is hidden from them gives the same answer as
/// one that does not exist.
pub async fn enter_group(
    db: &mut PgConnection,
    access: &Access,
    group_id: Uuid,
    allowed: Result<()>,
) -> Result<()> {
    let found = overrides::require_group(db, access.server_id, group_id).await;
    match found.and(allowed) {
        Err(Error::NotFound) => invalid("There is no such channel group."),
        other => other,
    }
}
