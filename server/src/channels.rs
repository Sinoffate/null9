use axum::http::StatusCode;
use serde::{Deserialize, Deserializer, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access, require_grantable},
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    permissions::Permissions,
    roles, text,
};

type State = axum::extract::State<App>;

const CHANNELS_PER_SERVER: i64 = 500;
const GROUPS_PER_SERVER: i64 = 100;

#[derive(Serialize, sqlx::FromRow)]
pub struct Group {
    id: Uuid,
    name: String,
    position: i32,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Channel {
    pub id: Uuid,
    group_id: Option<Uuid>,
    name: String,
    topic: String,
    position: i32,
    has_text: bool,
    has_voice: bool,
    /// The newest message this person has read.
    read_seq: i64,
    /// Unread messages outside threads, counted up to 100.
    unread: i64,
    /// Unread messages that mention this person, threads included, up to 100.
    mentions: i64,
    /// What this person may do here.
    #[sqlx(skip)]
    permissions: Permissions,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    #[serde(default)]
    topic: String,
    group_id: Option<Uuid>,
    #[serde(default)]
    position: i32,
    #[serde(default = "yes")]
    has_text: bool,
    #[serde(default = "yes")]
    has_voice: bool,
    /// Set these here to create a private channel that is never briefly public.
    #[serde(default)]
    overrides: Vec<Override>,
}

fn yes() -> bool {
    true
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    topic: Option<String>,
    /// Left out: no change. Null: take the channel out of its group.
    #[serde(default, deserialize_with = "present")]
    group_id: Option<Option<Uuid>>,
    position: Option<i32>,
    has_text: Option<bool>,
    has_voice: Option<bool>,
}

fn present<'de, D: Deserializer<'de>>(d: D) -> Result<Option<Option<Uuid>>, D::Error> {
    Option::deserialize(d).map(Some)
}

/// Changes what one role may do in one channel.
#[derive(Serialize, Deserialize, sqlx::FromRow)]
pub struct Override {
    role_id: Uuid,
    #[serde(default)]
    allow: Permissions,
    #[serde(default)]
    deny: Permissions,
}

#[derive(Deserialize)]
pub struct SetOverride {
    #[serde(default)]
    allow: Permissions,
    #[serde(default)]
    deny: Permissions,
}

#[derive(Deserialize)]
pub struct CreateGroup {
    name: String,
    #[serde(default)]
    position: i32,
}

#[derive(Deserialize)]
pub struct UpdateGroup {
    name: Option<String>,
    position: Option<i32>,
}

/// The channels that `access` can see, each with its unread counts.
pub async fn visible(db: &mut PgConnection, access: &Access) -> Result<Vec<Channel>> {
    let ids: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM channels WHERE server_id = $1")
        .bind(access.server_id)
        .fetch_all(&mut *db)
        .await?;
    let ids: Vec<Uuid> = ids.into_iter().filter(|id| access.can_view(*id)).collect();
    let mut channels: Vec<Channel> = sqlx::query_as(
        "SELECT c.id, c.group_id, c.name, c.topic, c.position, c.has_text, c.has_voice,
             read.seq AS read_seq, unread.count AS unread, mentioned.count AS mentions
         FROM channels c
         JOIN members m ON m.server_id = c.server_id AND m.user_id = $2
         LEFT JOIN read_markers r ON r.channel_id = c.id AND r.user_id = $2
         CROSS JOIN LATERAL (SELECT greatest(r.seq, m.joined_seq) AS seq) read
         CROSS JOIN LATERAL (
             SELECT count(*) FROM (
                 SELECT FROM messages x
                 WHERE x.channel_id = c.id AND x.thread_root_id IS NULL AND x.seq > read.seq
                     AND x.deleted_at IS NULL AND x.author_id <> $2
                 LIMIT 100) few) unread
         CROSS JOIN LATERAL (
             SELECT count(*) FROM (
                 SELECT FROM mentions x
                 WHERE x.user_id = $2 AND x.channel_id = c.id AND x.seq > read.seq
                 LIMIT 100) few) mentioned
         WHERE c.id = ANY($1) ORDER BY c.position, c.id",
    )
    .bind(&ids)
    .bind(access.user_id)
    .fetch_all(db)
    .await?;
    for channel in &mut channels {
        channel.permissions = access.channel(channel.id);
    }
    Ok(channels)
}

/// Leaves out groups that hold nothing the person can see, because the name alone
/// could give a private group away.
pub async fn groups(
    db: &mut PgConnection,
    access: &Access,
    channels: &[Channel],
) -> Result<Vec<Group>> {
    let groups: Vec<Group> = sqlx::query_as(
        "SELECT id, name, position FROM channel_groups WHERE server_id = $1 ORDER BY position, id",
    )
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    let manages = access.server.contains(Permissions::MANAGE_CHANNELS);
    Ok(groups
        .into_iter()
        .filter(|g| manages || channels.iter().any(|c| c.group_id == Some(g.id)))
        .collect())
}

/// Gives a new server somewhere to start.
pub async fn insert_first(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    sqlx::query(
        "INSERT INTO channels (id, server_id, name, topic, position, has_text, has_voice)
         VALUES ($1, $2, 'general', '', 0, true, true)",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .execute(db)
    .await?;
    Ok(())
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Channel>)> {
    let name = text::name("The channel name", &body.name, 60)?;
    let topic = text::line("The topic", &body.topic, 250)?;
    require_use(body.has_text, body.has_voice)?;
    let mut tx = app.db.begin().await?;
    let access = manage(&mut tx, server_id, caller).await?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM channels WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= CHANNELS_PER_SERVER {
        return Err(Error::Conflict("This server has too many channels."));
    }
    require_group(&mut tx, server_id, body.group_id).await?;
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO channels
             (id, server_id, group_id, name, topic, position, has_text, has_voice)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
    )
    .bind(id)
    .bind(server_id)
    .bind(body.group_id)
    .bind(&name)
    .bind(&topic)
    .bind(body.position)
    .bind(body.has_text)
    .bind(body.has_voice)
    .execute(&mut *tx)
    .await?;
    if !body.overrides.is_empty() {
        access.require(Permissions::MANAGE_ROLES)?;
    }
    for change in &body.overrides {
        write_override(&mut tx, &access, id, change).await?;
    }
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    let channel = Channel {
        id,
        group_id: body.group_id,
        name,
        topic,
        position: body.position,
        has_text: body.has_text,
        has_voice: body.has_voice,
        read_seq: 0,
        unread: 0,
        mentions: 0,
        permissions: Access::load(&mut *app.db.acquire().await?, server_id, caller.user_id)
            .await?
            .channel(id),
    };
    Ok((StatusCode::CREATED, Json(channel)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<StatusCode> {
    let name = body.name.map(|n| text::name("The channel name", &n, 60)).transpose()?;
    let topic = body.topic.map(|t| text::line("The topic", &t, 250)).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = manage_one(&mut tx, channel_id, caller, Permissions::MANAGE_CHANNELS).await?;
    if let Some(group_id) = body.group_id {
        require_group(&mut tx, access.server_id, group_id).await?;
    }
    let (has_text, has_voice): (bool, bool) = sqlx::query_as(
        "UPDATE channels SET
             name = coalesce($2, name),
             topic = coalesce($3, topic),
             group_id = CASE WHEN $4 THEN $5 ELSE group_id END,
             position = coalesce($6, position),
             has_text = coalesce($7, has_text),
             has_voice = coalesce($8, has_voice)
         WHERE id = $1 RETURNING has_text, has_voice",
    )
    .bind(channel_id)
    .bind(name)
    .bind(topic)
    .bind(body.group_id.is_some())
    .bind(body.group_id.flatten())
    .bind(body.position)
    .bind(body.has_text)
    .bind(body.has_voice)
    .fetch_one(&mut *tx)
    .await?;
    require_use(has_text, has_voice)?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Deletes the channel and every message in it.
pub async fn delete(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = manage_one(&mut tx, channel_id, caller, Permissions::MANAGE_CHANNELS).await?;
    sqlx::query("DELETE FROM channels WHERE id = $1").bind(channel_id).execute(&mut *tx).await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn overrides(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Override>>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_ROLES)?;
    let overrides =
        sqlx::query_as("SELECT role_id, allow, deny FROM channel_overrides WHERE channel_id = $1")
            .bind(channel_id)
            .fetch_all(&mut *db)
            .await?;
    Ok(Json(overrides))
}

/// Replaces what a role may do here. Send both lists empty to go back to normal.
pub async fn set_override(
    app: State,
    caller: Caller,
    Path((channel_id, role_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<SetOverride>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = manage_one(&mut tx, channel_id, caller, Permissions::MANAGE_ROLES).await?;
    let change = Override { role_id, allow: body.allow, deny: body.deny };
    write_override(&mut tx, &access, channel_id, &change).await?;
    events::emit(&mut tx, access.server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn write_override(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    change: &Override,
) -> Result<()> {
    let Override { role_id, allow, deny } = *change;
    if !(allow & deny).is_empty() {
        return invalid("A permission cannot be both allowed and denied.");
    }
    if !Permissions::CHANNEL.contains(allow | deny) {
        return invalid("One of those permissions cannot be set for a single channel.");
    }
    let role = roles::find(db, access.server_id, role_id).await?;
    access.require_above(role.position)?;
    let (old_allow, old_deny): (Permissions, Permissions) = sqlx::query_as(
        "SELECT allow, deny FROM channel_overrides WHERE channel_id = $1 AND role_id = $2",
    )
    .bind(channel_id)
    .bind(role_id)
    .fetch_optional(&mut *db)
    .await?
    .unwrap_or_default();
    require_grantable(access.channel(channel_id), (old_allow ^ allow) | (old_deny ^ deny))?;
    sqlx::query(
        "INSERT INTO channel_overrides (server_id, channel_id, role_id, allow, deny)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (channel_id, role_id) DO UPDATE SET allow = $4, deny = $5",
    )
    .bind(access.server_id)
    .bind(channel_id)
    .bind(role_id)
    .bind(allow)
    .bind(deny)
    .execute(&mut *db)
    .await?;
    sqlx::query("DELETE FROM channel_overrides WHERE channel_id = $1 AND allow = 0 AND deny = 0")
        .bind(channel_id)
        .execute(db)
        .await?;
    Ok(())
}

pub async fn create_group(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<CreateGroup>,
) -> Result<(StatusCode, Json<Group>)> {
    let name = text::name("The group name", &body.name, 60)?;
    let mut tx = app.db.begin().await?;
    manage(&mut tx, server_id, caller).await?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM channel_groups WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= GROUPS_PER_SERVER {
        return Err(Error::Conflict("This server has too many channel groups."));
    }
    let group = sqlx::query_as(
        "INSERT INTO channel_groups (id, server_id, name, position) VALUES ($1, $2, $3, $4)
         RETURNING id, name, position",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(name)
    .bind(body.position)
    .fetch_one(&mut *tx)
    .await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(group)))
}

pub async fn update_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<UpdateGroup>,
) -> Result<Json<Group>> {
    let name = body.name.map(|n| text::name("The group name", &n, 60)).transpose()?;
    let mut tx = app.db.begin().await?;
    manage(&mut tx, server_id, caller).await?;
    let group = sqlx::query_as(
        "UPDATE channel_groups SET name = coalesce($3, name), position = coalesce($4, position)
         WHERE id = $1 AND server_id = $2 RETURNING id, name, position",
    )
    .bind(group_id)
    .bind(server_id)
    .bind(name)
    .bind(body.position)
    .fetch_one(&mut *tx)
    .await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(Json(group))
}

/// Deletes only the group. Its channels stay, without a group.
pub async fn delete_group(
    app: State,
    caller: Caller,
    Path((server_id, group_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    manage(&mut tx, server_id, caller).await?;
    let deleted = sqlx::query("DELETE FROM channel_groups WHERE id = $1 AND server_id = $2")
        .bind(group_id)
        .bind(server_id)
        .execute(&mut *tx)
        .await?;
    if deleted.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn manage(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Access> {
    events::lock_server(db, server_id).await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_CHANNELS)?;
    Ok(access)
}

/// Locks the channel's server, then checks a permission in that channel.
async fn manage_one(
    db: &mut PgConnection,
    channel_id: Uuid,
    caller: Caller,
    permission: Permissions,
) -> Result<Access> {
    let server_id = access::for_channel(db, channel_id, caller.user_id).await?.server_id;
    events::lock_server(db, server_id).await?;
    let access = access::for_channel(db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, permission)?;
    Ok(access)
}

async fn require_group(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Option<Uuid>,
) -> Result<()> {
    let Some(group_id) = group_id else { return Ok(()) };
    let exists: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM channel_groups WHERE id = $1 AND server_id = $2)",
    )
    .bind(group_id)
    .bind(server_id)
    .fetch_one(db)
    .await?;
    if exists { Ok(()) } else { invalid("That channel group does not exist.") }
}

fn require_use(has_text: bool, has_voice: bool) -> Result<()> {
    if has_text || has_voice { Ok(()) } else { invalid("A channel needs text, voice or both.") }
}
