//! Shows the owner and administrators of a server how the connections of the people in its
//! calls do. Each app measures its own. The last word of each device is kept in memory for a
//! moment, and never stored or logged.

use std::{
    collections::{BTreeMap, HashMap},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use tokio::time::{self, MissedTickBehavior};
use uuid::Uuid;

use crate::{App, access::Access, auth::Caller, permissions::Permissions};

/// The most often that anyone is told.
const EVERY: Duration = Duration::from_secs(2);
/// Apps say it again well before this, for as long as they are in a call.
const LASTS: Duration = Duration::from_secs(15);
/// Longer than any of these messages. Those about calls can be large, and are not worth
/// reading twice.
const MOST_BYTES: usize = 512;
/// A minute, in milliseconds.
const LONGEST_PING: u32 = 60_000;
/// Pings are rounded to this, because an exact one hints at how far away someone is.
const PING_STEP: u32 = 10;
/// All of it, in percent.
const MOST_LOST: u32 = 100;

/// By voice channel and user.
pub type Qualities = BTreeMap<Uuid, BTreeMap<Uuid, Quality>>;
/// Every server where someone in a call said something.
pub type Everywhere = HashMap<Uuid, Arc<Qualities>>;

/// Everything for the owner and administrators, and nothing for anyone else.
pub fn seen_by(all: &Arc<Qualities>, access: &Access) -> Arc<Qualities> {
    if access.server.contains(Permissions::ADMINISTRATOR) {
        Arc::clone(all)
    } else {
        Arc::default()
    }
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    Connection {
        channel_id: Uuid,
        #[serde(flatten)]
        quality: Quality,
    },
}

/// What an app measured lately. Something is missing while it can't tell, as nothing gets lost
/// on the way while nobody talks.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Quality {
    /// To the media server and back, in milliseconds.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    ping: Option<u32>,
    /// The part of their own voice that got lost, in percent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    lost_sent: Option<u32>,
    /// The same for the voices of the others.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    lost_received: Option<u32>,
}

impl Quality {
    /// Apps round it too, but one of them may not.
    fn rough(self) -> Self {
        let rounded = |ping: u32| {
            let steps = (ping.min(LONGEST_PING) + PING_STEP / 2) / PING_STEP;
            steps.max(1) * PING_STEP
        };
        Self {
            ping: self.ping.map(rounded),
            lost_sent: self.lost_sent.map(|lost| lost.min(MOST_LOST)),
            lost_received: self.lost_received.map(|lost| lost.min(MOST_LOST)),
        }
    }

    /// The worse number of each, for someone who is in a call with two devices.
    fn worst(self, other: Self) -> Self {
        Self {
            ping: self.ping.max(other.ping),
            lost_sent: self.lost_sent.max(other.lost_sent),
            lost_received: self.lost_received.max(other.lost_received),
        }
    }
}

/// What each device said last, by session.
#[derive(Default)]
pub struct Said(Mutex<HashMap<Uuid, Entry>>);

struct Entry {
    connection: Uuid,
    channel_id: Uuid,
    quality: Quality,
    at: Instant,
}

impl Said {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Entry>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// To call when a live connection ends. A device that lost its connection may have said
    /// something over a new one by then, and that stays.
    pub fn forget(&self, session: Uuid, connection: Uuid) {
        let said = &mut self.lock();
        if said.get(&session).is_some_and(|entry| entry.connection == connection) {
            said.remove(&session);
        }
    }

    /// What the devices in `in_calls` said about the call that they are in. Each of those is a
    /// channel, a user and a session.
    fn now(&self, in_calls: &[(Uuid, Uuid, Uuid)], now: Instant) -> Qualities {
        let said = &mut self.lock();
        said.retain(|_, entry| now.duration_since(entry.at) < LASTS);
        let mut found = Qualities::new();
        for (channel, user, session) in in_calls {
            if let Some(entry) = said.get(session).filter(|entry| entry.channel_id == *channel) {
                let person = found.entry(*channel).or_default().entry(*user).or_default();
                *person = person.worst(entry.quality);
            }
        }
        found
    }
}

/// Handles a message, if it is about this. Says whether it was.
pub fn receive(app: &App, caller: &Caller, connection: Uuid, text: &str) -> bool {
    if text.len() > MOST_BYTES {
        return false;
    }
    let Ok(FromApp::Connection { channel_id, quality }) = serde_json::from_str(text) else {
        return false;
    };
    // Whoever says it too often is not heard. What they said last soon ends by itself.
    if app.limits.quality(caller.session_id).is_ok() {
        let entry = Entry { connection, channel_id, quality: quality.rough(), at: Instant::now() };
        app.said_qualities.lock().insert(caller.session_id, entry);
    }
    true
}

/// Keeps `app.qualities` up to date, for ever.
pub async fn watch(app: App) {
    let mut ticks = time::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        ticks.tick().await;
        let mut all = app.said_qualities.now(&app.talking.devices(), Instant::now());
        if all.is_empty() && app.qualities.borrow().is_empty() {
            continue;
        }
        let present = Arc::clone(&app.presence.borrow());
        let now: Vec<(Uuid, Qualities)> = present
            .iter()
            .map(|(server, present)| {
                let calls = present.channels_with_calls();
                (*server, calls.filter_map(|id| all.remove_entry(id)).collect::<Qualities>())
            })
            .filter(|(_, qualities)| !qualities.is_empty())
            .collect();
        app.qualities.send_if_modified(|before| {
            let is_same = |(id, qualities): &(Uuid, Qualities)| {
                before.get(id).is_some_and(|before| **before == *qualities)
            };
            if now.len() == before.len() && now.iter().all(is_same) {
                return false;
            }
            // The same `Arc` for a server where nothing changed, as in `presence`.
            let next = now.into_iter().map(|(id, qualities)| match before.get(&id) {
                Some(same) if **same == qualities => (id, Arc::clone(same)),
                _ => (id, Arc::new(qualities)),
            });
            *before = Arc::new(next.collect());
            true
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn quality(ping: u32, lost_sent: Option<u32>) -> Quality {
        Quality { ping: Some(ping), lost_sent, lost_received: None }
    }

    #[test]
    fn counts_only_in_the_call_of_that_device_and_for_a_while() {
        let said = Said::default();
        let [here, elsewhere, user, session, other, line] = [(); 6].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let say = |session, connection, quality, at| {
            let entry = Entry { connection, channel_id: here, quality, at };
            said.lock().insert(session, entry);
        };
        say(session, line, quality(20, Some(5)), start);
        assert!(said.now(&[], start).is_empty());
        assert!(said.now(&[(elsewhere, user, session)], start).is_empty());
        assert!(said.now(&[(here, user, other)], start).is_empty());

        // The worse one of two devices, for each number.
        say(other, line, quality(90, None), start + LASTS / 2);
        let both = [(here, user, session), (here, user, other)];
        let shown = |at| said.now(&both, at).get(&here).map(|people| people[&user]);
        assert_eq!(shown(start + LASTS / 2), Some(quality(90, Some(5))));
        assert_eq!(shown(start + LASTS), Some(quality(90, None)));

        // The end of an older connection ends nothing that a newer one said.
        said.forget(other, Uuid::new_v4());
        assert_eq!(shown(start + LASTS), Some(quality(90, None)));
        said.forget(other, line);
        assert_eq!(shown(start + LASTS), None);
        assert!(said.lock().is_empty());
    }

    #[test]
    fn numbers_are_rounded_and_have_a_limit() {
        let wild = Quality { ping: Some(u32::MAX), lost_sent: Some(5000), lost_received: None };
        assert_eq!(wild.rough(), quality(LONGEST_PING, Some(MOST_LOST)));
        let shown = [0, 4, 14, 15, 42].map(|ping| quality(ping, None).rough().ping.unwrap());
        assert_eq!(shown, [10, 10, 10, 20, 40]);
    }
}
