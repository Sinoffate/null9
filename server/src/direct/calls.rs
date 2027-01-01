//! Calls in a private conversation. They work as in a voice channel, but being in the
//! conversation takes the place of every permission, and nobody can moderate.

use std::collections::HashSet;

use sqlx::PgConnection;
use uuid::Uuid;

use super::{DEVICES_PER_PERSON, NOT_APPROVED, NOT_REACHABLE, PEOPLE, State};
use crate::{
    App,
    auth::Caller,
    calls::{self, Call, Extra, Wanted},
    config::CallConfig,
    error::{Error, Result},
    extract::{Json, Path, Query},
    media,
    permissions::Permissions,
    stand_ins,
};

/// What everyone in a conversation may do in its calls. Nothing else: there is nobody who could
/// allow or forbid it.
pub const RIGHTS: Permissions = Permissions::PRIVATE_CALL;
pub const MOST_DEVICES: usize = PEOPLE * DEVICES_PER_PERSON;

/// Which of these devices may be in the call of the conversation they are asked for, by
/// conversation and session. Gives the conversation, user and session.
///
/// It has to be in the group that there is **now**, signed in, and not about to be taken out.
/// Its person must have accepted the conversation, and nobody may have closed it.
pub async fn may_call(
    db: &mut PgConnection,
    devices: &[(Uuid, Uuid)],
) -> Result<HashSet<(Uuid, Uuid, Uuid)>> {
    let (conversations, sessions): (Vec<Uuid>, Vec<Uuid>) = devices.iter().copied().unzip();
    let found: Vec<(Uuid, Uuid, Uuid)> = sqlx::query_as(concat!(
        "SELECT c.id, m.user_id, m.session_id
         FROM unnest($1::uuid[], $2::uuid[]) AS asked (conversation_id, session_id)
         JOIN conversations c ON c.id = asked.conversation_id AND c.kind <> 'own'
         JOIN direct_groups g ON g.conversation_id = c.id
         JOIN direct_members m ON m.conversation_id = c.id AND m.session_id = asked.session_id
         JOIN conversation_people own ON own.conversation_id = c.id AND own.user_id = m.user_id
         WHERE own.accepted AND NOT own.declined AND NOT m.is_going AND ",
        is_there!(),
        " AND NOT ",
        is_closed!(),
    ))
    .bind(conversations)
    .bind(sessions)
    .fetch_all(db)
    .await?;
    Ok(found.into_iter().collect())
}

pub async fn is_there(db: &mut PgConnection, id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM conversations WHERE id = $1)";
    Ok(sqlx::query_scalar(query).bind(id).fetch_one(db).await?)
}

/// Fails unless this device may be in the call now, and then gives the name of its person.
async fn require(app: &App, caller: Caller, id: Uuid) -> Result<String> {
    let mut db = app.db.acquire().await?;
    // `NotFound` for someone who is not in it.
    let (name, is_member, has_accepted): (String, bool, bool) = sqlx::query_as(
        "SELECT u.display_name, p.accepted, EXISTS (SELECT FROM direct_members m
             WHERE m.conversation_id = p.conversation_id AND m.session_id = $3)
         FROM conversation_people p JOIN users u ON u.id = p.user_id
         JOIN conversations c ON c.id = p.conversation_id AND c.kind <> 'own'
         WHERE p.conversation_id = $1 AND p.user_id = $2 AND NOT p.declined",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(caller.session_id)
    .fetch_one(&mut *db)
    .await
    .map(|(name, accepted, member): (String, bool, bool)| (name, member, accepted))?;
    if !is_member {
        return Err(NOT_APPROVED);
    }
    if !has_accepted {
        return Err(Error::Forbidden("Accept the request first."));
    }
    if may_call(&mut db, &[(id, caller.session_id)]).await?.is_empty() {
        return Err(NOT_REACHABLE);
    }
    Ok(name)
}

fn config(app: &App) -> Result<&CallConfig> {
    app.config.calls.as_ref().ok_or(Error::Unavailable("Calls are not set up on this server."))
}

/// Lets a device into the call on the media server. A call that goes directly from one device
/// to the other doesn't need this.
pub async fn join(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Call>> {
    let name = require(&app, caller, id).await?;
    stand_ins::owner_is_here(&app.db, caller.user_id).await?;
    let device = (caller.user_id, caller.session_id);
    // As in `calls::join`.
    app.sound_checks.end(caller.session_id);
    calls::let_in(config(&app)?, id, device, name, RIGHTS).map(Json)
}

/// The same as `calls::share`.
pub async fn share(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Extra>> {
    require(&app, caller, id).await?;
    let config = config(&app)?;
    if !app.keys.is_member((caller.user_id, caller.session_id), id) {
        return Err(Error::Conflict("This device is not in that call."));
    }
    let sources: &[_] = if wanted.sound { &media::SHARE_WITH_SOUND } else { &media::SHARE_SOURCES };
    calls::extra(config, id, identity(caller, media::SHARE_SUFFIX), sources)
}

/// The same as `calls::share_voice`.
pub async fn share_voice(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Extra>> {
    require(&app, caller, id).await?;
    let config = config(&app)?;
    if !app.keys.is_sharer((caller.user_id, caller.session_id), id) {
        return Err(Error::Conflict("This device shares nothing in that call."));
    }
    let identity = identity(caller, media::SHARE_VOICE_SUFFIX);
    calls::extra(config, id, identity, &media::SHARE_VOICE_SOURCES)
}

/// The same as `calls::watch`.
pub async fn watch(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Extra>> {
    require(&app, caller, id).await?;
    let config = config(&app)?;
    if !app.keys.is_viewer((caller.user_id, caller.session_id), id) {
        return Err(Error::Conflict("This device watches nothing in that call."));
    }
    calls::extra(config, id, identity(caller, media::WATCH_SUFFIX), &[])
}

fn identity(caller: Caller, suffix: &str) -> String {
    format!("{}:{}{suffix}", caller.user_id, caller.session_id)
}
