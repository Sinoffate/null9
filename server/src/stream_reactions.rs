//! Emoji that float over a stream for everyone who watches it. They are counted for a moment,
//! passed on and then forgotten: they never reach the database or a log. Nobody is told who
//! sent one.

use std::{
    collections::{HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::Duration,
};

use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    emoji,
    error::{Error, Result, invalid},
    permissions::Permissions,
};

/// Longer than any of these messages, as in `typing`.
const MOST_BYTES: usize = 512;
/// How long they are counted before everyone hears of them. So however many people press, each
/// app gets at most four messages in a second about a stream.
const GATHERED_FOR: Duration = Duration::from_millis(250);
/// How many different emoji one message has. Nobody could tell more of them apart.
const KINDS: usize = 20;

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    StreamReaction {
        stream_id: Uuid,
        #[serde(default)]
        emoji: String,
        /// For an emoji of the server.
        custom_id: Option<Uuid>,
    },
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Shown {
    /// For an emoji of the server, its name between colons.
    emoji: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    custom_id: Option<Uuid>,
}

#[derive(Clone, Debug, Serialize)]
struct Counted {
    #[serde(flatten)]
    shown: Shown,
    count: u32,
}

/// What people pressed on one stream.
#[derive(Clone, Debug, Serialize)]
pub struct News {
    stream_id: Uuid,
    reactions: Vec<Counted>,
    /// The sessions of whoever watches it, and of whoever streams.
    #[serde(skip)]
    to: HashSet<Uuid>,
}

impl News {
    pub fn is_for(&self, session: Uuid) -> bool {
        self.to.contains(&session)
    }
}

pub struct StreamReactions {
    /// By stream, those that nobody has heard of yet.
    waiting: Mutex<HashMap<Uuid, Vec<Counted>>>,
    pub news: broadcast::Sender<News>,
}

impl Default for StreamReactions {
    fn default() -> Self {
        Self { waiting: Mutex::default(), news: broadcast::Sender::new(256) }
    }
}

impl StreamReactions {
    fn waiting(&self) -> MutexGuard<'_, HashMap<Uuid, Vec<Counted>>> {
        self.waiting.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// True for the first one, after which someone has to `take` them all.
    fn add(&self, stream_id: Uuid, shown: Shown) -> bool {
        let mut waiting = self.waiting();
        let is_first = !waiting.contains_key(&stream_id);
        let counted = waiting.entry(stream_id).or_default();
        if let Some(same) = counted.iter_mut().find(|one| one.shown == shown) {
            same.count += 1;
        } else if counted.len() < KINDS {
            counted.push(Counted { shown, count: 1 });
        }
        is_first
    }

    fn take(&self, stream_id: Uuid) -> Vec<Counted> {
        self.waiting().remove(&stream_id).unwrap_or_default()
    }
}

/// Handles a message, if it is a reaction to a stream, and answers whether it was. The app
/// never hears that one was refused, as in `typing`.
pub async fn receive(app: &App, caller: &Caller, text: &str) -> bool {
    if text.len() > MOST_BYTES {
        return false;
    }
    let Ok(FromApp::StreamReaction { stream_id, emoji, custom_id }) = serde_json::from_str(text)
    else {
        return false;
    };
    match check(app, caller, stream_id, &emoji, custom_id).await {
        Ok(shown) => {
            if app.stream_reactions.add(stream_id, shown) {
                tokio::spawn(pass_on(app.clone(), stream_id));
            }
        }
        Err(Error::Internal(detail)) => {
            tracing::error!(detail, "could not pass on a reaction to a stream");
        }
        Err(_) => {}
    }
    true
}

/// Only a device that has the keys of the picture may send one.
async fn check(
    app: &App,
    caller: &Caller,
    stream_id: Uuid,
    emoji: &str,
    custom_id: Option<Uuid>,
) -> Result<Shown> {
    app.limits.stream_reaction(caller.user_id)?;
    let audience = app.keys.audience(stream_id).ok_or(Error::NotFound)?;
    if !audience.viewers.contains(&caller.session_id) {
        return Err(Error::NotFound);
    }
    let standard = emojis::get(emoji).map(|known| known.as_str().to_owned());
    if custom_id.is_none() && standard.is_none() {
        return invalid("A reaction must be a single emoji.");
    }
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, audience.channel_id, caller.user_id).await?;
    access.require_in(audience.channel_id, Permissions::ADD_REACTIONS)?;
    let emoji = match (custom_id, standard) {
        (Some(id), _) => {
            let name = emoji::name_of(&mut db, access.server_id, id).await?;
            format!(":{}:", name.ok_or(Error::NotFound)?)
        }
        (None, standard) => standard.unwrap_or_default(),
    };
    Ok(Shown { emoji, custom_id })
}

async fn pass_on(app: App, stream_id: Uuid) {
    tokio::time::sleep(GATHERED_FOR).await;
    let reactions = app.stream_reactions.take(stream_id);
    // Looked up only now, so that whoever was taken out meanwhile hears nothing.
    let Some(audience) = app.keys.audience(stream_id) else { return };
    let mut to = audience.viewers;
    to.insert(audience.sharer);
    if !reactions.is_empty() {
        // Fails only when nobody is connected.
        let _ = app.stream_reactions.news.send(News { stream_id, reactions, to });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_flood_of_different_emoji_stays_small() {
        let all = StreamReactions::default();
        let stream = Uuid::new_v4();
        let shown = |n: usize| Shown { emoji: n.to_string(), custom_id: None };
        assert!(all.add(stream, shown(0)));
        for n in 0..1000 {
            assert!(!all.add(stream, shown(n)));
        }
        let taken = all.take(stream);
        assert_eq!((taken.len(), taken[0].count), (KINDS, 2));
        assert!(all.add(stream, shown(0)), "nothing is left behind");
    }
}
