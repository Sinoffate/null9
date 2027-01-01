//! One line on a voice channel that says what the people in the call are doing right now, so
//! that others know before they join. It is kept in memory for as long as the call goes on,
//! and never stored or logged.

use std::{
    collections::{HashMap, HashSet},
    sync::{Mutex, MutexGuard},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path},
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const CHARS: usize = 60;

#[derive(Clone, PartialEq, Serialize)]
pub struct Line {
    text: String,
    /// Who wrote it. They may have left the call since.
    user_id: Uuid,
}

/// By channel.
#[derive(Default)]
pub struct Lines(Mutex<HashMap<Uuid, Line>>);

impl Lines {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Line>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Call this at each change of who is in a call.
    pub fn keep_only(&self, channel_id: Uuid, people: &HashSet<Uuid>) {
        if people.is_empty() {
            self.lock().remove(&channel_id);
        }
    }

    pub fn of(&self, channel_id: Uuid) -> Option<Line> {
        self.lock().get(&channel_id).cloned()
    }
}

#[derive(Deserialize)]
pub struct Write {
    text: String,
}

/// The newest one counts, whoever wrote the one before. An empty one takes it away.
pub async fn write(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Write>,
) -> Result<StatusCode> {
    let text = text::line("The line", &body.text, CHARS)?;
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    let device = (caller.user_id, caller.session_id);
    if !app.keys.is_in_call(device, channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    // Not `connect`: someone who was let in for a visit can write it too.
    access.require_in(channel_id, Permissions::SPEAK)?;
    if !text.is_empty() {
        access.require_not_read_only(channel_id)?;
    }
    app.limits.call_line(caller.user_id)?;
    if text.is_empty() {
        app.lines.lock().remove(&channel_id);
    } else {
        app.lines.lock().insert(channel_id, Line { text, user_id: caller.user_id });
    }
    // The call may have ended since the look above, and then nothing else would end this.
    app.lines.keep_only(channel_id, &app.keys.people_in(channel_id));
    Ok(StatusCode::NO_CONTENT)
}

/// For whoever looks after the channel, also from outside the call.
pub async fn remove(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    app.lines.lock().remove(&channel_id);
    Ok(StatusCode::NO_CONTENT)
}
