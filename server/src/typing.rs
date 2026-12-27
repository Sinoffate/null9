//! Tells people who else is typing in a channel. This is passed on and then forgotten: it
//! never reaches the database or a log.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid},
    permissions::Permissions,
};

/// Longer than any of these messages. Those about calls can be large, and are not worth
/// reading twice.
const MOST_BYTES: usize = 512;

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    Typing {
        #[serde(flatten)]
        news: News,
    },
}

/// Someone started to type, still does, or stopped.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
pub struct News {
    channel_id: Uuid,
    /// The message that started the thread, if they type a reply in one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    root_id: Option<Uuid>,
    typing: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct Typing {
    pub server_id: Uuid,
    pub user_id: Uuid,
    pub news: News,
}

impl Typing {
    pub fn channel_id(&self) -> Uuid {
        self.news.channel_id
    }
}

/// Handles a message, if it is about typing, and answers whether it was. The app never hears
/// that one was refused: the answer could tell it that a hidden channel exists.
pub async fn receive(app: &App, caller: &Caller, text: &str) -> bool {
    if text.len() > MOST_BYTES {
        return false;
    }
    let Ok(FromApp::Typing { news }) = serde_json::from_str(text) else { return false };
    match check(app, caller, news).await {
        Ok(typing) => {
            // Fails only when nobody is connected.
            let _ = app.typing.send(typing);
        }
        Err(Error::Internal(detail)) => tracing::error!(detail, "could not pass on typing"),
        Err(_) => {}
    }
    true
}

/// Only someone who could send the message now may say that they are typing it.
async fn check(app: &App, caller: &Caller, news: News) -> Result<Typing> {
    app.limits.typing(caller.session_id)?;
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, news.channel_id, caller.user_id).await?;
    access.require_in(news.channel_id, Permissions::SEND_MESSAGES)?;
    let (kind, has_thread): (Kind, bool) = sqlx::query_as(
        "SELECT kind, $2::uuid IS NULL OR EXISTS (
             SELECT FROM messages WHERE id = $2 AND channel_id = c.id
                 AND thread_root_id IS NULL AND deleted_at IS NULL)
         FROM channels c WHERE id = $1",
    )
    .bind(news.channel_id)
    .bind(news.root_id)
    .fetch_one(&mut *db)
    .await?;
    // A voice channel only holds the chats of streams, which are threads.
    if !has_thread || kind != Kind::Text && news.root_id.is_none() {
        return invalid("Nobody can write there.");
    }
    Ok(Typing { server_id: access.server_id, user_id: caller.user_id, news })
}
