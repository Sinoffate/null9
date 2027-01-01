//! What the rules remember for a short while, only in memory: who sent the same message how
//! often, and whom a rule stopped how often. Of a message there is only a number made from it,
//! with a key that changes at each start, and nobody can get the text back from that.

use std::{
    collections::{HashMap, VecDeque, hash_map::RandomState},
    hash::BuildHasher,
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use uuid::Uuid;

use super::{Kind, MOST_MINUTES};

/// The longest that a rule looks back for the same message.
const LOOK_BACK: Duration = Duration::from_secs(MOST_MINUTES as u64 * 60);
/// A rule times someone out once it has stopped them so often in an hour.
const STRIKES: usize = 3;
const HOUR: Duration = Duration::from_secs(60 * 60);
const SWEEP_EVERY: Duration = Duration::from_secs(10 * 60);
/// For one person in one server. More than what anyone types, and it bounds what they can fill.
const MOST_SENT: usize = 1_000;

#[derive(Default)]
pub struct Recent {
    key: RandomState,
    seen: Mutex<Seen>,
}

#[derive(Default)]
struct Seen {
    /// By the server and the person, the oldest first.
    sent: HashMap<(Uuid, Uuid), VecDeque<Sent>>,
    stopped: HashMap<(Uuid, Uuid, Kind), Vec<Instant>>,
    swept: Option<Instant>,
}

struct Sent {
    message_id: Uuid,
    print: u64,
    at: Instant,
}

impl Seen {
    /// Drops what no longer counts for anything, now and then.
    fn sweep(&mut self, now: Instant) {
        if self.swept.is_some_and(|last| now.duration_since(last) < SWEEP_EVERY) {
            return;
        }
        self.swept = Some(now);
        self.sent.retain(|_, sent| {
            sent.retain(|one| now.duration_since(one.at) < LOOK_BACK);
            !sent.is_empty()
        });
        self.stopped.retain(|_, times| {
            times.retain(|at| now.duration_since(*at) < HOUR);
            !times.is_empty()
        });
    }
}

impl Recent {
    fn seen(&self) -> MutexGuard<'_, Seen> {
        self.seen.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn print(&self, gist: &str) -> u64 {
        self.key.hash_one(gist)
    }

    /// How often this person sent the same lately, without the message itself if it is being
    /// changed.
    pub fn times(
        &self,
        server_id: Uuid,
        user_id: Uuid,
        print: u64,
        minutes: i32,
        message_id: Option<Uuid>,
    ) -> usize {
        let within = Duration::from_secs(u64::from(minutes.unsigned_abs()) * 60);
        let now = Instant::now();
        let seen = self.seen();
        let Some(sent) = seen.sent.get(&(server_id, user_id)) else { return 0 };
        let same = |one: &&Sent| {
            one.print == print
                && Some(one.message_id) != message_id
                && now.duration_since(one.at) < within
        };
        sent.iter().filter(same).count()
    }

    /// Notes a message, or what it says now.
    pub fn sent(&self, server_id: Uuid, user_id: Uuid, message_id: Uuid, print: u64) {
        let now = Instant::now();
        let mut seen = self.seen();
        seen.sweep(now);
        let sent = seen.sent.entry((server_id, user_id)).or_default();
        sent.retain(|one| one.message_id != message_id);
        if sent.len() >= MOST_SENT {
            sent.pop_front();
        }
        sent.push_back(Sent { message_id, print, at: now });
    }

    /// Notes that a rule stopped someone. True if that is enough for a timeout, and then the
    /// count starts anew.
    pub fn stopped(&self, server_id: Uuid, user_id: Uuid, kind: Kind) -> bool {
        let now = Instant::now();
        let mut seen = self.seen();
        seen.sweep(now);
        let times = seen.stopped.entry((server_id, user_id, kind)).or_default();
        times.retain(|at| now.duration_since(*at) < HOUR);
        times.push(now);
        let is_enough = times.len() >= STRIKES;
        if is_enough {
            times.clear();
        }
        is_enough
    }

    /// For someone who deletes their account.
    pub fn forget(&self, user_id: Uuid) {
        let mut seen = self.seen();
        seen.sent.retain(|(_, person), _| *person != user_id);
        seen.stopped.retain(|(_, person, _), _| *person != user_id);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_the_same_message_of_one_person_in_one_server() {
        let recent = Recent::default();
        let [server, other, ann, ben, first, second] = std::array::from_fn(|_| Uuid::now_v7());
        let (hi, bye) = (recent.print("hi"), recent.print("bye"));
        let times = |server, user, print, except| recent.times(server, user, print, 5, except);
        recent.sent(server, ann, first, hi);
        recent.sent(server, ann, second, hi);
        assert_eq!(times(server, ann, hi, None), 2);
        assert_eq!(times(server, ann, hi, Some(first)), 1);
        assert_eq!(times(server, ann, bye, None), 0);
        assert_eq!(times(server, ben, hi, None), 0);
        assert_eq!(times(other, ann, hi, None), 0);
        // Changing a message counts for what it says now.
        recent.sent(server, ann, second, bye);
        assert_eq!((times(server, ann, hi, None), times(server, ann, bye, None)), (1, 1));
        assert_eq!(recent.times(server, ann, hi, 0, None), 0);
        recent.forget(ann);
        assert_eq!(times(server, ann, hi, None), 0);
    }

    #[test]
    fn the_third_time_is_enough_and_starts_anew() {
        let recent = Recent::default();
        let (server, ann) = (Uuid::now_v7(), Uuid::now_v7());
        let stopped = |kind| recent.stopped(server, ann, kind);
        let words = [(); 6].map(|()| stopped(Kind::Words));
        assert_eq!(words, [false, false, true, false, false, true]);
        assert!(!stopped(Kind::Links));
    }

    #[test]
    fn nobody_can_fill_the_memory() {
        let recent = Recent::default();
        let (server, ann) = (Uuid::now_v7(), Uuid::now_v7());
        for _ in 0..MOST_SENT + 5 {
            recent.sent(server, ann, Uuid::now_v7(), 1);
        }
        assert_eq!(recent.seen().sent[&(server, ann)].len(), MOST_SENT);
    }
}
