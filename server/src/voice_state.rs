//! Who muted or deafened themselves in a call, and who changes their voice with an effect.
//! Each app says it about its own device, so that others can see it. It is kept in memory for as long as that
//! device is connected, and never stored or logged.

use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
};

use serde::Deserialize;
use uuid::Uuid;

use crate::App;

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    VoiceState {
        /// Or of a private conversation.
        #[serde(alias = "conversation_id")]
        channel_id: Uuid,
        #[serde(flatten)]
        closed: Closed,
    },
}

/// What someone did to their own microphone and speakers on one device.
#[derive(Clone, Copy, Debug, Default, PartialEq, Deserialize)]
pub struct Closed {
    pub muted: bool,
    pub deafened: bool,
    /// Older apps have no effects and leave it out.
    #[serde(default)]
    pub voice_effect: bool,
}

/// What each device said last.
#[derive(Default)]
pub struct Said(Mutex<HashMap<Uuid, Entry>>);

struct Entry {
    connection: Uuid,
    channel_id: Uuid,
    closed: Closed,
}

impl Said {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Entry>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn say(&self, session: Uuid, connection: Uuid, channel_id: Uuid, closed: Closed) {
        self.lock().insert(session, Entry { connection, channel_id, closed });
    }

    /// To call when a live connection ends. A device that lost its connection may have said
    /// something over a new one by then, and that stays.
    pub fn forget(&self, session: Uuid, connection: Uuid) {
        let said = &mut self.lock();
        if said.get(&session).is_some_and(|entry| entry.connection == connection) {
            said.remove(&session);
        }
    }

    /// What a device that is in the call in this channel said about it.
    pub fn of(&self, session: Uuid, channel_id: Uuid) -> Closed {
        let said = self.lock();
        let entry = said.get(&session).filter(|entry| entry.channel_id == channel_id);
        entry.map(|entry| entry.closed).unwrap_or_default()
    }
}

/// Handles a message, if it is about this. Says whether it was.
///
/// There is no limit, because the last word has to count. It only replaces the one before,
/// and others hear of it at most once a second, with who is present.
pub fn receive(app: &App, (user, session): (Uuid, Uuid), connection: Uuid, text: &str) -> bool {
    let Ok(FromApp::VoiceState { channel_id, closed }) = serde_json::from_str(text) else {
        return false;
    };
    if !closed.muted {
        // Whoever can be heard is back.
        app.signs.end_break(channel_id, user);
    }
    app.voice_states.say(session, connection, channel_id, closed);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_old_connection_ends_nothing_that_a_new_one_said() {
        let said = Said::default();
        let [session, channel, other, old, new] = [(); 5].map(|()| Uuid::new_v4());
        let muted = Closed { muted: true, ..Closed::default() };
        said.say(session, old, channel, Closed { deafened: true, ..muted });
        said.say(session, new, channel, muted);
        said.forget(session, old);
        assert_eq!(said.of(session, channel), muted);
        assert_eq!(said.of(session, other), Closed::default());
        said.forget(session, new);
        assert_eq!(said.of(session, channel), Closed::default());
    }
}
