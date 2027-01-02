//! Which game each person says they are playing. Each app says it about its own device, if
//! the person turned that on. It is kept in memory for as long as that device is connected,
//! and never logged. Only the name is ever stored, for people who joined in the stats of a
//! group, as `stats.rs` says.

use std::{
    collections::{BTreeMap, HashMap},
    sync::{Arc, Mutex, MutexGuard},
    time::{SystemTime, UNIX_EPOCH},
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{App, auth::Caller, error::Result, text};

/// Longer than any of these messages. Those about calls can be large, and are not worth
/// reading twice.
const MOST_BYTES: usize = 8 * 1024;
const MOST_CHARS: usize = 128;
const LARGEST_PARTY: u32 = 100_000;

/// By user.
pub type Activities = BTreeMap<Uuid, Arc<Activity>>;

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    /// Nothing when they stopped, or no longer want to tell.
    Activity { activity: Option<Activity> },
}

/// What someone is playing. Only the name is certain, because the rest comes from the game.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Activity {
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    details: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    state: Option<String>,
    /// How many are in the person's group, and how many fit.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    party: Option<(u32, u32)>,
    /// When they started, in seconds since 1970.
    since: u64,
}

impl Activity {
    /// The same with tidy text, unless something in it is not allowed.
    fn checked(self, now: u64) -> Result<Self> {
        let line = |field, value: Option<String>| -> Result<Option<String>> {
            let value = value.map(|value| text::line(field, &value, MOST_CHARS)).transpose()?;
            Ok(value.filter(|value| !value.is_empty()))
        };
        let fits = |(size, max): &(u32, u32)| (1..=*max).contains(size) && *max <= LARGEST_PARTY;
        Ok(Self {
            name: text::name("The game", &self.name, MOST_CHARS)?,
            details: line("The details", self.details)?,
            state: line("The state", self.state)?,
            party: self.party.filter(fits),
            // That device's clock may be ahead.
            since: self.since.min(now),
        })
    }
}

/// What each device said last.
#[derive(Default)]
pub struct Said(Mutex<Inner>);

#[derive(Default)]
struct Inner {
    by_session: HashMap<Uuid, Entry>,
    /// Goes up with everything that is said.
    count: u64,
}

struct Entry {
    connection: Uuid,
    user: Uuid,
    order: u64,
    activity: Arc<Activity>,
}

impl Said {
    fn lock(&self) -> MutexGuard<'_, Inner> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn say(&self, caller: &Caller, connection: Uuid, activity: Option<Activity>) {
        let Inner { by_session, count } = &mut *self.lock();
        let Some(activity) = activity.map(Arc::new) else {
            by_session.remove(&caller.session_id);
            return;
        };
        *count += 1;
        let entry = Entry { connection, user: caller.user_id, order: *count, activity };
        by_session.insert(caller.session_id, entry);
    }

    /// To call when a live connection ends. A device that lost its connection may have said
    /// something over a new one by then, and that stays.
    pub fn forget(&self, session: Uuid, connection: Uuid) {
        let by_session = &mut self.lock().by_session;
        if by_session.get(&session).is_some_and(|entry| entry.connection == connection) {
            by_session.remove(&session);
        }
    }

    /// The newest from each person, whichever device said it.
    pub fn now(&self) -> Activities {
        let inner = self.lock();
        let mut entries: Vec<&Entry> = inner.by_session.values().collect();
        entries.sort_unstable_by_key(|entry| entry.order);
        entries.iter().map(|entry| (entry.user, Arc::clone(&entry.activity))).collect()
    }
}

/// Handles a message, if it is about what someone is playing. Says whether it was.
pub fn receive(app: &App, caller: &Caller, connection: Uuid, text: &str) -> bool {
    if text.len() > MOST_BYTES {
        return false;
    }
    let Ok(FromApp::Activity { activity }) = serde_json::from_str(text) else { return false };
    // The end always counts, because the person may have turned this off.
    if activity.is_none() || app.limits.activity(caller.session_id).is_ok() {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |now| now.as_secs());
        // What is not allowed shows nothing, and not what they played before.
        let activity = activity.and_then(|activity| activity.checked(now).ok());
        app.activities.say(caller, connection, activity);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn playing(name: &str) -> Activity {
        Activity { name: name.into(), details: None, state: None, party: None, since: 100 }
    }

    #[test]
    fn keeps_only_what_can_be_shown() {
        let game = Activity {
            details: Some(" Ranked ".into()),
            state: Some("  ".into()),
            party: Some((5, 4)),
            since: 900,
            ..playing(" Hollow Hills ")
        };
        let tidy = Activity { details: Some("Ranked".into()), ..playing("Hollow Hills") };
        assert_eq!(game.checked(100).unwrap(), tidy);

        let party = |party| Activity { party: Some(party), ..playing("a") }.checked(100).unwrap();
        assert_eq!(party((2, 4)).party, Some((2, 4)));
        assert_eq!(party((0, 4)).party, None);
        assert_eq!(party((1, u32::MAX)).party, None);

        for bad in ["", " ", "a\nb", "a\u{202E}b", &"é".repeat(129)] {
            assert!(playing(bad).checked(100).is_err(), "{bad:?}");
        }
        let hidden = Activity { state: Some("a\u{200B}b".into()), ..playing("a") };
        assert!(hidden.checked(100).is_err());
    }

    #[test]
    fn an_old_connection_ends_nothing_that_a_new_one_said() {
        let said = Said::default();
        let [user, session, other, old, new] = [(); 5].map(|()| Uuid::new_v4());
        let device = |session_id| Caller { user_id: user, session_id, token_hash: [0; 32] };
        let shown = |said: &Said| said.now().get(&user).map(|game| game.name.clone());

        said.say(&device(session), old, Some(playing("a")));
        said.say(&device(session), new, Some(playing("b")));
        said.forget(session, old);
        assert_eq!(shown(&said).as_deref(), Some("b"));

        // The newest device counts, and then the one that is left.
        said.say(&device(other), old, Some(playing("c")));
        assert_eq!(shown(&said).as_deref(), Some("c"));
        said.forget(other, old);
        assert_eq!(shown(&said).as_deref(), Some("b"));

        said.say(&device(session), new, None);
        assert_eq!(shown(&said), None);
    }
}
