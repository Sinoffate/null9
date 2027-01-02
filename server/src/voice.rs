//! What moderators can do to someone in a call: mute them, stop their camera, take them out,
//! or move them to another voice channel. `access` takes away `speak`, `use_camera` or
//! `connect` for the first three, and `calls::enforce` brings the call itself in line within about a second.
//!
//! Nothing here can turn a microphone or camera on. Ending a limit only allows it again.

use std::time::Duration;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    error::{Error, Result},
    events::{self, Personal},
    extract::{Json, Path, Query},
    guests,
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    protection::{self, Act},
    temporary,
};

type State = axum::extract::State<App>;

/// How long the media server gets to let go of someone's devices. Every other change to
/// the server waits for this.
pub const MOVE_WITHIN: Duration = Duration::from_secs(3);

#[derive(Clone, Copy, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Limit {
    Muted,
    Removed,
    CameraStopped,
}

impl Limit {
    /// What it takes to set or end it.
    fn permission(self) -> Permissions {
        match self {
            Limit::Muted | Limit::CameraStopped => Permissions::MUTE_MEMBERS,
            Limit::Removed => Permissions::TAKE_OUT_MEMBERS,
        }
    }
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Limited {
    user_id: Uuid,
    kind: Limit,
    set_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Move {
    channel_id: Uuid,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Wanted {
    /// Apps from before take every limit that is not a removal for a mute.
    #[serde(default)]
    cameras: bool,
}

/// Who is limited in this channel, also while they are not in the call.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Vec<Limited>>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let any = Permissions::MUTE_MEMBERS | Permissions::MOVE_MEMBERS | Permissions::TAKE_OUT_MEMBERS;
    if !access.channel(channel_id).has_any(any) {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    let limited = sqlx::query_as(
        "SELECT user_id, kind, set_by, created_at FROM call_limits
         WHERE channel_id = $1 AND (kind <> 'camera_stopped' OR $2)
         ORDER BY created_at, user_id, kind",
    )
    .bind(channel_id)
    .bind(wanted.cameras)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(limited))
}

pub async fn mute(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    set(app, caller, path, Limit::Muted).await
}

pub async fn unmute(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    end(app, caller, path, Limit::Muted).await
}

pub async fn stop_camera(
    app: State,
    caller: Caller,
    path: Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    set(app, caller, path, Limit::CameraStopped).await
}

pub async fn allow_camera(
    app: State,
    caller: Caller,
    path: Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    end(app, caller, path, Limit::CameraStopped).await
}

pub async fn take_out(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    set(app, caller, path, Limit::Removed).await
}

pub async fn let_in(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    end(app, caller, path, Limit::Removed).await
}

/// Only saves it. Asking the media server here would lose it whenever that is away.
async fn set(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
    limit: Limit,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    if guests::is_in(&mut tx, channel_id, user_id).await? {
        let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
        access.require_in(channel_id, limit.permission())?;
        match limit {
            Limit::Muted => guests::mute(&mut tx, &access, channel_id, user_id, true).await?,
            Limit::Removed => guests::take_out(&mut tx, &access, user_id).await?,
            // They have none.
            Limit::CameraStopped => return Err(Error::NotFound),
        }
        tx.commit().await?;
        return Ok(StatusCode::NO_CONTENT);
    }
    let access = control(&mut tx, caller, channel_id, user_id, limit.permission()).await?;
    require_voice(&mut tx, channel_id).await?;
    Access::load(&mut tx, access.server_id, user_id).await?;
    let changed = sqlx::query(
        "INSERT INTO call_limits (server_id, channel_id, user_id, kind, set_by)
         VALUES ($1, $2, $3, $4, $5) ON CONFLICT DO NOTHING",
    )
    .bind(access.server_id)
    .bind(channel_id)
    .bind(user_id)
    .bind(limit)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        let by = caller.user_id;
        let (action, news) = match limit {
            Limit::Muted => ("member_muted", Personal::CallMuted { channel_id, by }),
            Limit::Removed => ("member_taken_out", Personal::CallRemoved { channel_id, by }),
            Limit::CameraStopped => {
                ("member_camera_stopped", Personal::CallCameraStopped { channel_id, by })
            }
        };
        record(&mut tx, &access, action, channel_id, user_id).await?;
        events::tell_person(&mut tx, user_id, news).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn end(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
    limit: Limit,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    if limit == Limit::Muted && guests::is_in(&mut tx, channel_id, user_id).await? {
        let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
        access.require_in(channel_id, limit.permission())?;
        guests::mute(&mut tx, &access, channel_id, user_id, false).await?;
        tx.commit().await?;
        return Ok(StatusCode::NO_CONTENT);
    }
    let access = control(&mut tx, caller, channel_id, user_id, limit.permission()).await?;
    let ended =
        sqlx::query("DELETE FROM call_limits WHERE channel_id = $1 AND user_id = $2 AND kind = $3")
            .bind(channel_id)
            .bind(user_id)
            .bind(limit)
            .execute(&mut *tx)
            .await?;
    if ended.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    let by = caller.user_id;
    let (action, news) = match limit {
        Limit::Muted => ("member_unmuted", Personal::CallUnmuted { channel_id, by }),
        Limit::Removed => ("member_let_in", Personal::CallLetIn { channel_id, by }),
        Limit::CameraStopped => {
            ("member_camera_allowed", Personal::CallCameraAllowed { channel_id, by })
        }
    };
    record(&mut tx, &access, action, channel_id, user_id).await?;
    events::tell_person(&mut tx, user_id, news).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Disconnects someone from one call and tells their app to join the other. The media
/// server never carries them over, so nothing they send arrives before they choose to.
pub async fn move_to(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Move>,
) -> Result<StatusCode> {
    let to = body.channel_id;
    let mut tx = app.db.begin().await?;
    let access = control(&mut tx, caller, channel_id, user_id, Permissions::MOVE_MEMBERS).await?;
    let server_id: Uuid = sqlx::query_scalar("SELECT server_id FROM channels WHERE id = $1")
        .bind(to)
        .fetch_one(&mut *tx)
        .await?;
    if server_id != access.server_id {
        return Err(Error::NotFound);
    }
    access.require_in(to, Permissions::MOVE_MEMBERS)?;
    access.require_above_member_in(&mut tx, Place::Channel(to), user_id).await?;
    protection::require(&mut tx, &access, user_id, Act::Move, Some(to)).await?;
    require_voice(&mut tx, to).await?;
    if to == channel_id {
        return Err(Error::Conflict("They are in that channel already."));
    }
    let person = Access::load(&mut tx, server_id, user_id).await?;
    if !person.channel(to).contains(Permissions::CONNECT) {
        return Err(Error::Forbidden("They may not join that channel."));
    }
    temporary::require_seat(&app, &mut tx, &person, to).await?;
    let Some(media) = &app.media else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    // Before saving anything, so that a move that fails is not announced or logged.
    let unreachable = || Error::Unavailable("The call could not be reached. Try again.");
    // A stream does not need the call that they leave.
    let goes_on = |device| app.keys.streams(device, channel_id);
    let moved = media.remove_person(channel_id, user_id, goes_on);
    let moved = tokio::time::timeout(MOVE_WITHIN, moved)
        .await
        .map_err(|_| unreachable())?
        .map_err(|error| {
            tracing::warn!(?error, "could not move someone");
            unreachable()
        })?;
    if !moved {
        return Err(Error::Conflict("They are not in that call."));
    }
    // One for each channel, because a reader of the log may see only one of them.
    record(&mut tx, &access, "member_moved_out", channel_id, user_id).await?;
    record(&mut tx, &access, "member_moved_in", to, user_id).await?;
    let news = Personal::CallMoved { channel_id, to_channel_id: to, by: caller.user_id };
    events::tell_person(&mut tx, user_id, news).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Locks the server, and checks a permission in the channel and that the person ranks
/// below the caller.
async fn control(
    db: &mut PgConnection,
    caller: Caller,
    channel_id: Uuid,
    user_id: Uuid,
    permission: Permissions,
) -> Result<Access> {
    let access = access::lock_for_channel(db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, permission)?;
    access.require_above_member_in(db, Place::Channel(channel_id), user_id).await?;
    let act = if permission == Permissions::MUTE_MEMBERS { Act::Mute } else { Act::Move };
    protection::require(db, &access, user_id, act, Some(channel_id)).await?;
    Ok(access)
}

pub async fn require_voice(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(db)
        .await?;
    if kind != Kind::Voice {
        return Err(Error::Forbidden("Text channels do not hold calls."));
    }
    Ok(())
}

async fn record(
    db: &mut PgConnection,
    access: &Access,
    action: &'static str,
    channel_id: Uuid,
    user_id: Uuid,
) -> Result<()> {
    Entry::new(action).place(Place::Channel(channel_id)).person(user_id).add(db, access).await
}
