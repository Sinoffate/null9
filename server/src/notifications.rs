//! What each person wants to be notified about. Apps decide with it which messages to
//! show, from the live updates they already get.

use std::collections::{HashMap, HashSet};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::{Error, Result},
    events::{self, Personal},
    extract::{Json, Path},
    statuses::{self, Availability},
    stream_follows,
};

type State = axum::extract::State<App>;

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Level {
    All,
    /// Mentions, and replies in followed threads.
    Mentions,
    Nothing,
}

#[derive(Default, Serialize)]
pub struct Settings {
    do_not_disturb: bool,
    /// Whether others can poke this person.
    accepts_pokes: bool,
    /// Whether to remind this person of events they come to.
    event_reminders: bool,
    /// Every server the person is in.
    servers: HashMap<Uuid, Level>,
    /// Only the channels that differ from their server.
    channels: HashMap<Uuid, Level>,
    /// These notify about nothing, whatever the levels say.
    muted_servers: HashSet<Uuid>,
    muted_channels: HashSet<Uuid>,
    /// The people whose streams they want to hear of.
    stream_follows: Vec<Uuid>,
}

#[derive(Deserialize)]
pub struct SetDoNotDisturb {
    on: bool,
}

#[derive(Deserialize)]
pub struct SetMuted {
    on: bool,
}

#[derive(Deserialize)]
pub struct SetServer {
    level: Level,
}

#[derive(Deserialize)]
pub struct SetChannel {
    /// Null makes the channel follow its server.
    level: Option<Level>,
}

impl Settings {
    pub fn silences(&self) -> bool {
        self.do_not_disturb
    }

    pub fn level(&self, server_id: Uuid, channel_id: Uuid) -> Level {
        if self.muted_servers.contains(&server_id) || self.muted_channels.contains(&channel_id) {
            return Level::Nothing;
        }
        let own = self.channels.get(&channel_id).or_else(|| self.servers.get(&server_id));
        own.copied().unwrap_or(Level::Nothing)
    }
}

pub async fn get(app: State, caller: Caller) -> Result<Json<Settings>> {
    let mut db = app.db.acquire().await?;
    Ok(Json(load(&mut db, caller.user_id).await?))
}

pub async fn load(db: &mut PgConnection, user_id: Uuid) -> Result<Settings> {
    let (do_not_disturb, accepts_pokes, event_reminders) = sqlx::query_as(
        "SELECT do_not_disturb, accepts_pokes, event_reminders FROM users WHERE id = $1",
    )
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    let servers: Vec<(Uuid, Level, bool)> =
        sqlx::query_as("SELECT server_id, notify, notify_muted FROM members WHERE user_id = $1")
            .bind(user_id)
            .fetch_all(&mut *db)
            .await?;
    let channels: Vec<(Uuid, Option<Level>, bool)> =
        sqlx::query_as("SELECT channel_id, level, muted FROM channel_notify WHERE user_id = $1")
            .bind(user_id)
            .fetch_all(&mut *db)
            .await?;
    Ok(Settings {
        do_not_disturb,
        accepts_pokes,
        event_reminders,
        servers: servers.iter().map(|&(id, level, _)| (id, level)).collect(),
        channels: channels.iter().filter_map(|&(id, level, _)| Some((id, level?))).collect(),
        muted_servers: servers.iter().filter(|server| server.2).map(|server| server.0).collect(),
        muted_channels: channels.iter().filter(|channel| channel.2).map(|c| c.0).collect(),
        stream_follows: stream_follows::of(db, user_id).await?,
    })
}

pub async fn set_do_not_disturb(
    app: State,
    caller: Caller,
    Json(body): Json<SetDoNotDisturb>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    sqlx::query("UPDATE users SET do_not_disturb = $2 WHERE id = $1")
        .bind(caller.user_id)
        .bind(body.on)
        .execute(&mut *tx)
        .await?;
    // Checked while the account is locked, so that no status can come in between.
    let status = statuses::availability(&mut tx, caller.user_id).await?;
    if !body.on && status == Availability::DoNotDisturb {
        // That locks the person's servers, which have to come before the account.
        tx.rollback().await?;
        statuses::end_do_not_disturb(&app, caller.user_id).await?;
        return Ok(StatusCode::NO_CONTENT);
    }
    tell(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn set_server(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<SetServer>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let changed =
        sqlx::query("UPDATE members SET notify = $3 WHERE server_id = $1 AND user_id = $2")
            .bind(server_id)
            .bind(caller.user_id)
            .bind(body.level)
            .execute(&mut *tx)
            .await?;
    if changed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    tell(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn mute_server(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<SetMuted>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let changed =
        sqlx::query("UPDATE members SET notify_muted = $3 WHERE server_id = $1 AND user_id = $2")
            .bind(server_id)
            .bind(caller.user_id)
            .bind(body.on)
            .execute(&mut *tx)
            .await?;
    if changed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    tell(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn set_channel(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<SetChannel>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    // Locked, so that someone who is being removed can't leave a setting behind.
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    sqlx::query(
        "INSERT INTO channel_notify (user_id, channel_id, server_id, level)
         VALUES ($1, $2, $3, $4)
         ON CONFLICT (user_id, channel_id) DO UPDATE SET level = excluded.level",
    )
    .bind(caller.user_id)
    .bind(channel_id)
    .bind(access.server_id)
    .bind(body.level)
    .execute(&mut *tx)
    .await?;
    forget_usual(&mut tx, caller, channel_id).await?;
    tell(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn mute_channel(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<SetMuted>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    // Locked for the same reason as above.
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    sqlx::query(
        "INSERT INTO channel_notify (user_id, channel_id, server_id, muted)
         VALUES ($1, $2, $3, $4)
         ON CONFLICT (user_id, channel_id) DO UPDATE SET muted = excluded.muted",
    )
    .bind(caller.user_id)
    .bind(channel_id)
    .bind(access.server_id)
    .bind(body.on)
    .execute(&mut *tx)
    .await?;
    forget_usual(&mut tx, caller, channel_id).await?;
    tell(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Keeps nothing about a channel that is as its server again.
async fn forget_usual(db: &mut PgConnection, caller: Caller, channel_id: Uuid) -> Result<()> {
    sqlx::query(
        "DELETE FROM channel_notify
         WHERE user_id = $1 AND channel_id = $2 AND level IS NULL AND NOT muted",
    )
    .bind(caller.user_id)
    .bind(channel_id)
    .execute(db)
    .await?;
    Ok(())
}

async fn tell(db: &mut PgConnection, caller: Caller) -> Result<()> {
    events::tell_person(db, caller.user_id, Personal::NotificationsChanged).await
}
