//! Who has turned on "priority speaker" in a call. While such a person talks, each app
//! makes the others quieter for its own listener. This server only says who they are, and
//! never learns when they talk. Nothing is stored, so a restart turns it off for everyone.

use std::{
    collections::HashSet,
    sync::{Mutex, MutexGuard},
};

use axum::http::StatusCode;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result},
    extract::Path,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

const NEEDED: Permissions = Permissions::PRIORITY_SPEAKER;

/// The channel, user and session of every device that has it on.
#[derive(Default)]
pub struct Speakers(Mutex<HashSet<(Uuid, Uuid, Uuid)>>);

impl Speakers {
    fn all(&self) -> MutexGuard<'_, HashSet<(Uuid, Uuid, Uuid)>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn end(&self, channel_id: Uuid, user_id: Uuid) {
        self.all().retain(|on| (on.0, on.1) != (channel_id, user_id));
    }

    /// Ends it for every device that has left this call. Call this at each change, so that
    /// it is off for someone who leaves and comes straight back.
    pub fn keep_only(&self, channel_id: Uuid, is_in_call: impl Fn((Uuid, Uuid)) -> bool) {
        self.all().retain(|(channel, user, session)| {
            *channel != channel_id || is_in_call((*user, *session))
        });
    }
}

pub async fn start(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, NEEDED)?;
    drop(db);
    let device = (caller.user_id, caller.session_id);
    // Before looking, so that leaving at this moment ends it too.
    app.priority.all().insert((channel_id, device.0, device.1));
    if !app.keys.is_in_call(device, channel_id) {
        app.priority.all().remove(&(channel_id, device.0, device.1));
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Also for the person's other devices in the call, because everyone sees one person.
pub async fn stop(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    app.priority.end(channel_id, caller.user_id);
    StatusCode::NO_CONTENT
}

/// The channel and user of everyone who has it on and still may. The others lose it, and
/// have to turn it on again if they get the permission back.
pub async fn find(app: &App) -> Result<HashSet<(Uuid, Uuid)>> {
    let mut speakers: HashSet<(Uuid, Uuid)> =
        app.priority.all().iter().map(|on| (on.0, on.1)).collect();
    if speakers.is_empty() {
        return Ok(speakers);
    }
    let mut db = app.db.acquire().await?;
    for (channel_id, user_id) in speakers.clone() {
        let server_id: Option<Uuid> =
            sqlx::query_scalar("SELECT server_id FROM channels WHERE id = $1")
                .bind(channel_id)
                .fetch_optional(&mut *db)
                .await?;
        let access = match server_id {
            Some(server_id) => Access::find(&mut db, server_id, user_id).await?,
            None => None,
        };
        if !access.is_some_and(|access| access.channel(channel_id).contains(NEEDED)) {
            app.priority.end(channel_id, user_id);
            speakers.remove(&(channel_id, user_id));
        }
    }
    Ok(speakers)
}
