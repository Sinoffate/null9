//! Lets two devices agree on a direct connection. What they send for that holds their
//! internet addresses. It is passed on and then forgotten: it never reaches the database or
//! a log, so nothing here can be printed.

use std::sync::Arc;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::State;
use crate::{
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path},
};

const MOST_BYTES: usize = 16 * 1024;

/// On its way to one device.
#[derive(Clone)]
pub struct Signal {
    pub to: Uuid,
    pub news: Arc<SignalNews>,
}

/// What that device is told.
#[derive(Serialize)]
pub struct SignalNews {
    conversation_id: Uuid,
    /// The device that sent it.
    from: Uuid,
    connection: Uuid,
    data: String,
}

#[derive(Deserialize)]
pub struct Send {
    to: Uuid,
    connection: Uuid,
    data: String,
}

/// To any other device in the conversation, also one of the same person: a message goes directly
/// only if it reaches all of them. Answers the same whether or not it was passed on. Otherwise it would say who has blocked
/// someone, and who is there.
pub async fn send(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Send>,
) -> Result<StatusCode> {
    app.limits.signal(caller.session_id)?;
    if body.data.len() > MOST_BYTES {
        return invalid("That is too large.");
    }
    let may_pass: Option<bool> = sqlx::query_scalar(concat!(
        "SELECT ",
        is_direct!(),
        " AND EXISTS (SELECT FROM direct_devices d WHERE d.session_id = $3 AND d.state = 'approved')
          AND EXISTS (SELECT FROM direct_devices d
             JOIN sessions s ON s.id = d.session_id AND s.expires_at > now()
             JOIN conversation_people other ON other.user_id = d.user_id
             WHERE d.session_id = $4 AND d.session_id <> $3 AND d.state = 'approved'
                 AND other.conversation_id = c.id)
         FROM conversations c JOIN conversation_people me ON me.conversation_id = c.id
         WHERE c.id = $1 AND me.user_id = $2 AND NOT me.declined"
    ))
    .bind(id)
    .bind(caller.user_id)
    .bind(caller.session_id)
    .bind(body.to)
    .fetch_optional(&app.db)
    .await?;
    if may_pass.ok_or(Error::NotFound)? {
        let news = Arc::new(SignalNews {
            conversation_id: id,
            from: caller.session_id,
            connection: body.connection,
            data: body.data,
        });
        // Fails only when nobody is connected.
        let _ = app.signals.send(Signal { to: body.to, news });
    }
    Ok(StatusCode::NO_CONTENT)
}
