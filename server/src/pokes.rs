//! Lets someone poke a person who is online: their apps show it over everything else and
//! ask for attention. This is passed on and then forgotten: it never reaches the database
//! or a log.

use std::sync::Arc;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::{Json, Path},
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const MESSAGE_CHARS: usize = 100;

/// On its way to every device of one person.
#[derive(Clone, Debug)]
pub struct Poke {
    pub to: Uuid,
    pub news: Arc<News>,
}

/// What those devices are told.
#[derive(Debug, Serialize)]
pub struct News {
    server_id: Uuid,
    /// Who did it.
    user_id: Uuid,
    user_name: String,
    /// Nobody else can take this one, unlike the name.
    username: String,
    /// May be empty.
    message: String,
}

#[derive(Deserialize)]
pub struct Send {
    #[serde(default)]
    message: String,
}

#[derive(Deserialize)]
pub struct Set {
    on: bool,
}

pub async fn send(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Send>,
) -> Result<StatusCode> {
    if user_id == caller.user_id {
        return invalid("You can't poke yourself.");
    }
    let message = text::line("The message", &body.message, MESSAGE_CHARS)?;
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?.require(Permissions::POKE)?;
    // Fails with "not found" for someone who is not in this server.
    Access::load(&mut db, server_id, user_id).await?;
    app.limits.poke(caller.user_id, user_id)?;
    let (accepts, is_blocked, user_name, username): (bool, bool, String, String) = sqlx::query_as(
        "SELECT target.accepts_pokes, EXISTS (
             SELECT FROM whisper_blocks WHERE user_id = $1 AND blocked_id = $2),
             caller.display_name, caller.username
         FROM users target, users caller WHERE target.id = $1 AND caller.id = $2",
    )
    .bind(user_id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    drop(db);
    if !app.connections.has(user_id) {
        return Err(Error::Conflict("They are not online now."));
    }
    if !accepts {
        return Err(Error::Conflict("They have turned pokes off."));
    }
    // Nobody is told that they are blocked.
    if !is_blocked {
        let news =
            Arc::new(News { server_id, user_id: caller.user_id, user_name, username, message });
        // Fails only when nobody is connected any more.
        let _ = app.pokes.send(Poke { to: user_id, news });
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Whether the caller accepts pokes at all.
pub async fn set(app: State, caller: Caller, Json(body): Json<Set>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    sqlx::query("UPDATE users SET accepts_pokes = $2 WHERE id = $1")
        .bind(caller.user_id)
        .bind(body.on)
        .execute(&mut *tx)
        .await?;
    events::tell_person(&mut tx, caller.user_id, Personal::NotificationsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
