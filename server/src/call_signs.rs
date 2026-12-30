//! What people show the others in a call without a word: a raised hand, or that they will
//! be right back. Each belongs to a person, whichever device they use, and ends when their
//! last device leaves the call. Nothing is stored or logged, so a restart ends them all.

use std::{
    collections::{HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::{Error, Result},
    events::{self, Personal},
    extract::Path,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

#[derive(Default)]
pub struct Signs(Mutex<HashMap<Uuid, InChannel>>);

#[derive(Default)]
struct InChannel {
    /// In the order they went up.
    hands: Vec<Uuid>,
    breaks: HashMap<Uuid, Break>,
}

/// It shows only while the person is muted. One that can't show ends soon, or it would come up
/// when they mute later for another reason.
struct Break {
    since: Instant,
    last_shown: Option<Instant>,
}

impl Break {
    fn lasts(&self, now: Instant) -> bool {
        match self.last_shown {
            None => now.duration_since(self.since) < TIME_TO_MUTE,
            Some(last) => now.duration_since(last) < TIME_TO_RETURN,
        }
    }
}

impl InChannel {
    fn raise(&mut self, user: Uuid) {
        if !self.hands.contains(&user) {
            self.hands.push(user);
        }
    }

    /// Whether it was up.
    fn lower(&mut self, user: Uuid) -> bool {
        let before = self.hands.len();
        self.hands.retain(|one| *one != user);
        self.hands.len() < before
    }

    /// Saying it again does not start it anew.
    fn start_break(&mut self, user: Uuid, now: Instant) {
        self.breaks.entry(user).or_insert(Break { since: now, last_shown: None });
    }

    fn keep_only(&mut self, people: &HashSet<Uuid>) {
        self.hands.retain(|user| people.contains(user));
        self.breaks.retain(|user, _| people.contains(user));
    }

    fn is_empty(&self) -> bool {
        self.hands.is_empty() && self.breaks.is_empty()
    }
}

/// What to show in one channel.
#[derive(Debug, Default, PartialEq)]
pub struct Shown {
    /// In the order they went up.
    pub hands: Vec<Uuid>,
    /// For how many full minutes these people have been on a break. Only those who are muted.
    pub breaks: HashMap<Uuid, u64>,
}

impl Signs {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, InChannel>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn change<T>(&self, channel_id: Uuid, change: impl FnOnce(&mut InChannel) -> T) -> T {
        let mut channels = self.lock();
        let mut channel = channels.remove(&channel_id).unwrap_or_default();
        let done = change(&mut channel);
        if !channel.is_empty() {
            channels.insert(channel_id, channel);
        }
        done
    }

    /// Ends everything of those who have left this call. Call this at each change, so that
    /// nothing is left for someone who comes straight back.
    pub fn keep_only(&self, channel_id: Uuid, people: &HashSet<Uuid>) {
        self.change(channel_id, |channel| channel.keep_only(people));
    }

    pub fn end_break(&self, channel_id: Uuid, user: Uuid) {
        self.change(channel_id, |channel| {
            channel.breaks.remove(&user);
        });
    }

    /// Call this every second or so, because it also ends breaks that can't show.
    pub fn show(&self, channel_id: Uuid, now: Instant, is_muted: impl Fn(Uuid) -> bool) -> Shown {
        self.change(channel_id, |channel| {
            let mut breaks = HashMap::new();
            channel.breaks.retain(|user, one| {
                if !is_muted(*user) {
                    return one.lasts(now);
                }
                one.last_shown = Some(now);
                let minutes = now.duration_since(one.since).as_secs() / MINUTE.as_secs();
                breaks.insert(*user, minutes);
                true
            });
            Shown { hands: channel.hands.clone(), breaks }
        })
    }
}

const MINUTE: Duration = Duration::from_secs(60);
/// How long the news that someone is muted may take to arrive after their break.
const TIME_TO_MUTE: Duration = Duration::from_secs(5);
/// Someone whose connection broke doesn't count as muted until it is back. This is as long as
/// they keep their place in the call.
const TIME_TO_RETURN: Duration = Duration::from_secs(30);

pub async fn raise_hand(app: State, caller: Caller, path: Path<Uuid>) -> Result<StatusCode> {
    start(&app, &caller, path.0, |channel| channel.raise(caller.user_id)).await
}

pub async fn lower_hand(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    app.signs.change(channel_id, |channel| channel.lower(caller.user_id));
    StatusCode::NO_CONTENT
}

/// For whoever keeps order in the call. It takes nothing away from the person, so it does not
/// matter who ranks higher.
pub async fn lower_hand_of(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MUTE_MEMBERS)?;
    if app.signs.change(channel_id, |channel| channel.lower(user_id)) && user_id != caller.user_id {
        let news = Personal::HandLowered { channel_id, by: caller.user_id };
        events::tell_person(&mut db, user_id, news).await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

pub async fn start_break(app: State, caller: Caller, path: Path<Uuid>) -> Result<StatusCode> {
    let now = Instant::now();
    start(&app, &caller, path.0, |channel| channel.start_break(caller.user_id, now)).await
}

pub async fn stop_break(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    app.signs.end_break(channel_id, caller.user_id);
    StatusCode::NO_CONTENT
}

/// Shows something about the caller, whose device has to be in the call.
async fn start(
    app: &App,
    caller: &Caller,
    channel_id: Uuid,
    change: impl FnOnce(&mut InChannel),
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    app.limits.call_sign(caller.user_id)?;
    let device = (caller.user_id, caller.session_id);
    if !app.keys.is_in_call(device, channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    app.signs.change(channel_id, change);
    // They may have left since the look above, and then nothing else would end this.
    app.signs.keep_only(channel_id, &app.keys.people_in(channel_id));
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hands_keep_their_order_and_breaks_their_start() {
        let signs = Signs::default();
        let [here, elsewhere, ann, bob, cat] = [(); 5].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        for user in [ann, bob, cat, ann] {
            signs.change(here, |channel| channel.raise(user));
        }
        assert_eq!(signs.show(here, start, |_| true).hands, [ann, bob, cat]);
        signs.change(here, |channel| channel.lower(ann));
        signs.change(here, |channel| channel.raise(ann));
        assert_eq!(signs.show(here, start, |_| true).hands, [bob, cat, ann]);

        signs.change(here, |channel| channel.start_break(bob, at(0)));
        signs.change(here, |channel| channel.start_break(bob, at(100)));
        assert_eq!(signs.show(here, at(59), |_| true).breaks, [(bob, 0)].into());
        assert_eq!(signs.show(here, at(60), |_| true).breaks, [(bob, 1)].into());
        assert_eq!(signs.show(here, at(239), |_| true).breaks, [(bob, 3)].into());
        assert_eq!(signs.show(elsewhere, at(60), |_| true), Shown::default());

        signs.keep_only(here, &[cat].into());
        assert_eq!(
            signs.show(here, start, |_| true),
            Shown { hands: vec![cat], breaks: HashMap::new() }
        );
        signs.keep_only(here, &HashSet::new());
        assert!(signs.lock().is_empty());
    }

    #[test]
    fn a_break_that_can_not_show_ends_soon() {
        let signs = Signs::default();
        let [here, ann] = [(); 2].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let shows = |second, is_muted| {
            let now = start + Duration::from_secs(second);
            !signs.show(here, now, |_| is_muted).breaks.is_empty()
        };
        let take_break = |second| {
            let now = start + Duration::from_secs(second);
            signs.change(here, |channel| channel.start_break(ann, now));
        };
        // She was back before the server heard of the break.
        take_break(0);
        assert!(!shows(4, false));
        assert!(!shows(5, false));
        assert!(!shows(6, true));
        // The news that she is muted took a moment, and later her connection broke.
        take_break(10);
        assert!(!shows(14, false));
        assert!(shows(15, true));
        assert!(!shows(44, false));
        assert!(shows(44, true));
        // Another device of hers can be heard for longer.
        assert!(!shows(74, false));
        assert!(!shows(75, true));
    }
}
