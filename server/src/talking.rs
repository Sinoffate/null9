//! Passes on who is talking to everyone who can see the channel, also outside the call.
//! Each app says it about its own microphone, so the server hears nothing. Nothing is
//! stored or logged.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use serde::Deserialize;
use tokio::time::{self, MissedTickBehavior};
use uuid::Uuid;

use crate::{App, access::Access, auth::Caller, media};

/// The most often that anyone is told.
const EVERY: Duration = Duration::from_millis(250);
/// Apps say it again before this, for as long as someone goes on.
const LASTS: Duration = Duration::from_secs(10);

/// The people talking in each voice channel of one server.
pub type Talkers = BTreeMap<Uuid, BTreeSet<Uuid>>;
/// Every server where someone is talking.
pub type Everywhere = HashMap<Uuid, Arc<Talkers>>;

/// Without the channels that this person cannot see.
pub fn seen_by(talkers: &Talkers, access: &Access) -> Talkers {
    let seen = talkers.iter().filter(|(id, _)| access.can_view(**id));
    seen.map(|(id, people)| (*id, people.clone())).collect()
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    Talking { channel_id: Uuid, talking: bool },
}

/// What apps say about themselves, and which devices are in calls.
#[derive(Default)]
pub struct Talking(Mutex<Inner>);

#[derive(Default)]
struct Inner {
    /// By session: the channel that it talks in, and when it said so.
    said: HashMap<Uuid, (Uuid, Instant)>,
    /// The channel, user and session of each device in a call.
    in_calls: HashSet<(Uuid, Uuid, Uuid)>,
}

impl Talking {
    fn lock(&self) -> MutexGuard<'_, Inner> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Takes who is in calls, as the media server told.
    pub fn set_devices(&self, devices: &[media::Device]) {
        let devices = devices.iter().filter_map(|device| {
            let (user, session) = device.owner()?;
            Some((device.channel_id, user, session))
        });
        self.lock().in_calls = devices.collect();
    }

    /// The channel, user and session of each device in a call.
    pub fn devices(&self) -> Vec<(Uuid, Uuid, Uuid)> {
        self.lock().in_calls.iter().copied().collect()
    }

    /// To call when the live connection of a device ends.
    pub fn forget(&self, session: Uuid) {
        self.lock().said.remove(&session);
    }

    fn say(&self, session: Uuid, channel_id: Uuid, talking: bool, now: Instant) {
        let said = &mut self.lock().said;
        if talking {
            said.insert(session, (channel_id, now));
        } else if said.get(&session).is_some_and(|(channel, _)| *channel == channel_id) {
            said.remove(&session);
        }
    }

    /// The channel and user of everyone who talks in a call that their device is in.
    fn now(&self, now: Instant) -> HashSet<(Uuid, Uuid)> {
        let Inner { said, in_calls } = &mut *self.lock();
        said.retain(|_, (_, at)| now.duration_since(*at) < LASTS);
        if said.is_empty() {
            return HashSet::new();
        }
        let talks = |(channel, _, session): &&(Uuid, Uuid, Uuid)| {
            said.get(session).is_some_and(|(said, _)| said == channel)
        };
        in_calls.iter().filter(talks).map(|(channel, user, _)| (*channel, *user)).collect()
    }
}

/// Handles a message, if it is about talking. Says whether it was.
pub fn receive(app: &App, caller: &Caller, text: &str) -> bool {
    let Ok(FromApp::Talking { channel_id, talking }) = serde_json::from_str(text) else {
        return false;
    };
    // Whoever says it too often is not heard. What they said last soon ends by itself.
    if app.limits.talking(caller.session_id).is_ok() {
        app.talking.say(caller.session_id, channel_id, talking, Instant::now());
    }
    true
}

/// Keeps `app.talkers` up to date, for ever.
pub async fn watch(app: App) {
    let mut ticks = time::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        ticks.tick().await;
        let talking = app.talking.now(Instant::now());
        if talking.is_empty() && app.talkers.borrow().is_empty() {
            continue;
        }
        let present = Arc::clone(&app.presence.borrow());
        let now: HashMap<Uuid, Talkers> = present
            .iter()
            .map(|(server, present)| (*server, present.talkers(&talking)))
            .filter(|(_, talkers)| !talkers.is_empty())
            .collect();
        app.talkers.send_if_modified(|before| {
            let is_same = |(id, talkers): (&Uuid, &Talkers)| {
                before.get(id).is_some_and(|before| **before == *talkers)
            };
            if now.len() == before.len() && now.iter().all(is_same) {
                return false;
            }
            // The same `Arc` for a server where nothing changed, as in `presence`.
            let next = now.into_iter().map(|(id, talkers)| match before.get(&id) {
                Some(same) if **same == talkers => (id, Arc::clone(same)),
                _ => (id, Arc::new(talkers)),
            });
            *before = Arc::new(next.collect());
            true
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ends_by_itself_and_counts_only_in_the_call_of_that_device() {
        let talking = Talking::default();
        let [here, elsewhere, user, session, other] = [(); 5].map(|()| Uuid::new_v4());
        let start = Instant::now();
        talking.say(session, here, true, start);
        assert!(talking.now(start).is_empty());

        // Another device of the same person is not the one that talks.
        talking.lock().in_calls = [(here, user, other), (elsewhere, user, session)].into();
        assert!(talking.now(start).is_empty());
        talking.lock().in_calls = [(here, user, session)].into();
        assert_eq!(talking.now(start), [(here, user)].into());

        // The end of an older call says nothing about this one.
        talking.say(session, elsewhere, false, start);
        assert_eq!(talking.now(start), [(here, user)].into());
        talking.say(session, here, false, start);
        assert!(talking.now(start).is_empty());

        talking.say(session, here, true, start);
        talking.say(session, here, true, start + LASTS / 2);
        assert!(!talking.now(start + LASTS).is_empty());
        assert!(talking.now(start + LASTS * 3 / 2).is_empty());
        assert!(talking.lock().said.is_empty());
    }
}
