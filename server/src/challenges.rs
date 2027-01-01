//! What waits for a security key or a smart card to sign it.

use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use uuid::Uuid;

use crate::error::Error;

/// How long someone has to touch their key, or to enter their PIN.
const TIME_TO_ANSWER: Duration = Duration::from_secs(5 * 60);
/// For one account. Asking for more drops the oldest.
const MOST_WAITING: usize = 20;

pub const START_AGAIN: Error =
    Error::Conflict("That took too long, or something changed. Start again.");

/// What a challenge was given out for. An answer counts for nothing else.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Purpose {
    SignIn,
    /// A change to the second step, from this session.
    Change(Uuid),
    /// Adding a key, from this session.
    Add(Uuid),
    /// An update of the server, from this session.
    Update(Uuid),
    /// Starting over with private messages, from this session.
    StartOver(Uuid),
    /// Deleting the account, from this session.
    Delete(Uuid),
    /// Tying the account to the login service, from this session.
    Tie(Uuid),
    /// Letting a spare server take over. It has no sessions of its own.
    TakeOver,
    /// Giving a server to someone else, from this session.
    GiveServer {
        session_id: Uuid,
        server_id: Uuid,
    },
    /// Deleting a server, from this session.
    DeleteServer {
        session_id: Uuid,
        server_id: Uuid,
    },
    /// Asking a member of this server to be the stand-in, from this session.
    PickStandIn {
        session_id: Uuid,
        server_id: Uuid,
    },
    /// Saying yes to that.
    AcceptStandIn {
        session_id: Uuid,
        server_id: Uuid,
    },
    /// Stepping in for the owner.
    StepIn {
        session_id: Uuid,
        server_id: Uuid,
    },
    /// Taking a server back from the stand-in who got it.
    TakeBack {
        session_id: Uuid,
        server_id: Uuid,
    },
}

impl Purpose {
    /// The server that this changes.
    pub fn server(self) -> Option<Uuid> {
        match self {
            Self::GiveServer { server_id, .. }
            | Self::DeleteServer { server_id, .. }
            | Self::PickStandIn { server_id, .. }
            | Self::AcceptStandIn { server_id, .. }
            | Self::StepIn { server_id, .. }
            | Self::TakeBack { server_id, .. } => Some(server_id),
            _ => None,
        }
    }

    /// The session that wants to do this, if it is a serious step of a signed-in person.
    pub fn step_of(self) -> Option<Uuid> {
        match self {
            Self::Change(id) | Self::Update(id) | Self::StartOver(id) | Self::Delete(id) => {
                Some(id)
            }
            Self::GiveServer { session_id, .. }
            | Self::DeleteServer { session_id, .. }
            | Self::PickStandIn { session_id, .. }
            | Self::AcceptStandIn { session_id, .. }
            | Self::StepIn { session_id, .. }
            | Self::TakeBack { session_id, .. } => Some(session_id),
            Self::Add(_) | Self::Tie(_) | Self::SignIn | Self::TakeOver => None,
        }
    }
}

struct Waiting<T> {
    user_id: Uuid,
    purpose: Purpose,
    since: Instant,
    task: T,
}

/// The challenges that wait for an answer. Only in memory, so they end with a restart.
pub struct Challenges<T>(Mutex<HashMap<Uuid, Waiting<T>>>);

impl<T> Default for Challenges<T> {
    fn default() -> Self {
        Self(Mutex::default())
    }
}

impl<T> Challenges<T> {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Waiting<T>>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn add(&self, user_id: Uuid, purpose: Purpose, now: Instant, task: T) -> Uuid {
        let mut all = self.lock();
        all.retain(|_, waiting| now.duration_since(waiting.since) < TIME_TO_ANSWER);
        let theirs = || all.iter().filter(|(_, waiting)| waiting.user_id == user_id);
        if theirs().count() >= MOST_WAITING {
            let oldest = theirs().min_by_key(|(_, waiting)| waiting.since).map(|(id, _)| *id);
            oldest.and_then(|id| all.remove(&id));
        }
        let id = Uuid::new_v4();
        all.insert(id, Waiting { user_id, purpose, since: now, task });
        id
    }

    /// Uses the challenge up, whether or not the answer turns out to be right.
    pub fn take(&self, id: Uuid, user_id: Uuid, purpose: Purpose, now: Instant) -> Option<T> {
        let mut all = self.lock();
        let waiting = all.get(&id)?;
        if waiting.user_id != user_id || waiting.purpose != purpose {
            return None;
        }
        let waiting = all.remove(&id)?;
        (now.duration_since(waiting.since) < TIME_TO_ANSWER).then_some(waiting.task)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_challenge_ends_after_five_minutes_and_only_so_many_wait() {
        let (ann, bob) = (Uuid::from_u128(1), Uuid::from_u128(2));
        let all = Challenges::default();
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let take = |id, user, now| all.take(id, user, Purpose::SignIn, now).is_some();

        let id = all.add(ann, Purpose::SignIn, start, ());
        assert!(!take(id, bob, at(1)));
        assert!(all.take(id, ann, Purpose::Change(bob), at(1)).is_none());
        assert!(take(id, ann, at(299)) && !take(id, ann, at(299)));
        let id = all.add(ann, Purpose::SignIn, start, ());
        assert!(!take(id, ann, at(300)));

        let theirs = all.add(bob, Purpose::SignIn, start, ());
        let ids: Vec<Uuid> = (0..21).map(|n| all.add(ann, Purpose::SignIn, at(n), ())).collect();
        assert!(!take(ids[0], ann, at(30)) && take(ids[1], ann, at(30)));
        assert!(take(theirs, bob, at(30)));
        // Old ones do not pile up.
        all.add(bob, Purpose::SignIn, at(1_000), ());
        assert_eq!(all.lock().len(), 1);
    }
}
