//! Lets someone knock on a voice channel that is full, or that their roles don't open, and
//! lets the people inside let them in for one visit. Knocks, their words and visits are only
//! in memory, and a restart ends them all. The log only says who let whom into a channel that
//! their roles don't open.
//!
//! A visit is no permission. `Access::may_be_in_call` has the only use of it, for joining the
//! call, staying in and holding its keys. When it ends, `keys` takes the person out like
//! anyone who may not be there, which gives the others new keys.

use std::{
    collections::{HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    temporary, text,
};

type State = axum::extract::State<App>;

const MESSAGE_CHARS: usize = 100;
/// How long a knock waits, and how long someone who was let in has to join.
const WAIT: Duration = Duration::from_secs(2 * 60);
/// How long visitors may stay without anyone whose roles let them in. Shorter than that, and
/// someone may only have lost their connection.
const ALONE: Duration = Duration::from_secs(30);

const OVER: Error = Error::Conflict("That knock is over, or someone else let them in.");

/// Who knocks, as the people inside see it.
#[derive(Clone, Debug, Serialize)]
pub struct Knock {
    user_id: Uuid,
    user_name: String,
    /// Nobody else can take this one, unlike the name.
    username: String,
    /// May be empty.
    message: String,
}

#[derive(Serialize)]
pub struct Waiting {
    #[serde(flatten)]
    knock: Knock,
    seconds_left: u64,
}

/// Where the person's own knock stands.
#[derive(Debug, PartialEq, Serialize)]
pub struct Mine {
    /// `None` while they wait.
    let_in_by: Option<Uuid>,
    seconds_left: u64,
}

/// Someone who was let in.
struct Visit {
    by: Uuid,
    since: Instant,
    has_joined: bool,
}

impl Visit {
    fn counts(&self, now: Instant) -> bool {
        self.has_joined || now.duration_since(self.since) < WAIT
    }
}

/// On its way to the devices of these people, for those `only_inside` only if the device is in
/// the call.
#[derive(Clone, Debug)]
pub struct Told {
    pub to: Arc<HashSet<Uuid>>,
    pub channel_id: Uuid,
    pub only_inside: bool,
    pub news: Arc<News>,
}

/// None of these starts with `call_`, which apps from before take for news about its keys.
#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum News {
    Knock {
        channel_id: Uuid,
        #[serde(flatten)]
        knock: Knock,
        seconds_left: u64,
    },
    /// Before its time was up. `by` let the person in. It is empty if they took it back or
    /// got in without help.
    KnockEnded { channel_id: Uuid, user_id: Uuid, by: Option<Uuid> },
    /// To the one who knocked.
    KnockLetIn { channel_id: Uuid, by: Uuid, seconds_left: u64 },
}

/// By channel, and then by the person who knocks or visits.
#[derive(Default)]
pub struct Knocks(Mutex<HashMap<Uuid, AtDoor>>);

#[derive(Default)]
struct AtDoor {
    waiting: HashMap<Uuid, (Knock, Instant)>,
    visits: HashMap<Uuid, Visit>,
    /// Since when nobody has been in the call whose own roles let them in.
    alone_since: Option<Instant>,
}

impl AtDoor {
    fn tidy(&mut self, now: Instant) {
        self.waiting.retain(|_, (_, since)| now.duration_since(*since) < WAIT);
        self.visits.retain(|_, visit| visit.counts(now));
    }

    /// Notes who is in the call. Returns those whose knock this ends.
    fn update(&mut self, people: &HashSet<Uuid>) -> Vec<Uuid> {
        if people.is_empty() {
            // The call is over, also for those on their way in.
            self.visits.clear();
        }
        self.visits.retain(|user, visit| {
            let is_inside = people.contains(user);
            let has_left = visit.has_joined && !is_inside;
            visit.has_joined |= is_inside;
            !has_left
        });
        self.waiting.extract_if(|user, _| people.contains(user)).map(|(user, _)| user).collect()
    }
}

impl Knocks {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, AtDoor>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn change<T>(
        &self,
        channel_id: Uuid,
        now: Instant,
        change: impl FnOnce(&mut AtDoor) -> T,
    ) -> T {
        let mut channels = self.lock();
        for door in channels.values_mut() {
            door.tidy(now);
        }
        let done = change(channels.entry(channel_id).or_default());
        channels.retain(|_, door| !door.waiting.is_empty() || !door.visits.is_empty());
        done
    }

    /// False if they wait there already.
    fn add(&self, channel_id: Uuid, knock: Knock, now: Instant) -> bool {
        self.change(channel_id, now, |door| {
            let is_new = !door.waiting.contains_key(&knock.user_id);
            if is_new {
                door.waiting.insert(knock.user_id, (knock, now));
            }
            is_new
        })
    }

    /// Whether they were waiting there.
    fn take_back(&self, channel_id: Uuid, user: Uuid, now: Instant) -> bool {
        self.change(channel_id, now, |door| door.waiting.remove(&user).is_some())
    }

    /// Only the first one who does it lets them in.
    fn let_in(&self, channel_id: Uuid, user: Uuid, by: Uuid, now: Instant) -> bool {
        self.change(channel_id, now, |door| {
            let waited = door.waiting.remove(&user).is_some();
            if waited {
                door.visits.insert(user, Visit { by, since: now, has_joined: false });
            }
            waited
        })
    }

    /// Ends every visit here once nobody has been in the call for a while who may be there
    /// without help. Says whether it did. Call this at least every few seconds.
    pub fn end_without_host(&self, channel_id: Uuid, has_host: bool, now: Instant) -> bool {
        let mut channels = self.lock();
        let Some(door) = channels.get_mut(&channel_id) else { return false };
        if has_host || door.visits.is_empty() {
            door.alone_since = None;
            return false;
        }
        let since = *door.alone_since.get_or_insert(now);
        let ends = now.duration_since(since) >= ALONE;
        if ends {
            door.visits.clear();
        }
        ends
    }

    fn end_visit(&self, channel_id: Uuid, user: Uuid) {
        self.change(channel_id, Instant::now(), |door| door.visits.remove(&user));
    }

    pub fn end_visits(&self, channel_id: Uuid) {
        self.change(channel_id, Instant::now(), |door| door.visits.clear());
    }

    fn waiting(&self, channel_id: Uuid, now: Instant) -> Vec<Waiting> {
        let channels = self.lock();
        let Some(door) = channels.get(&channel_id) else { return Vec::new() };
        let mut waiting: Vec<_> = door.waiting.values().collect();
        waiting.sort_by_key(|(_, since)| *since);
        let left = waiting.into_iter().map(|(knock, since)| {
            let seconds_left = WAIT.saturating_sub(now.duration_since(*since)).as_secs();
            Waiting { knock: knock.clone(), seconds_left }
        });
        left.filter(|waiting| waiting.seconds_left > 0).collect()
    }

    /// What someone who knocked waits for, unless it is over or they have joined.
    fn mine(&self, channel_id: Uuid, user: Uuid, now: Instant) -> Option<Mine> {
        let channels = self.lock();
        let door = channels.get(&channel_id)?;
        let (by, since) = match (door.visits.get(&user), door.waiting.get(&user)) {
            (Some(visit), _) if !visit.has_joined => (Some(visit.by), visit.since),
            (None, Some((_, since))) => (None, *since),
            _ => return None,
        };
        let seconds_left = WAIT.saturating_sub(now.duration_since(since)).as_secs();
        (seconds_left > 0).then_some(Mine { let_in_by: by, seconds_left })
    }

    /// Whether they were let in for a visit that goes on. In a channel that their roles don't
    /// open, it counts only while that channel allows visitors.
    pub fn is_visitor(&self, channel_id: Uuid, user: Uuid) -> bool {
        self.let_in_by(channel_id, user).is_some()
    }

    /// Who let them in for this visit.
    pub fn let_in_by(&self, channel_id: Uuid, user: Uuid) -> Option<Uuid> {
        let channels = self.lock();
        let visit = channels.get(&channel_id)?.visits.get(&user)?;
        visit.counts(Instant::now()).then_some(visit.by)
    }
}

/// Call this at each change of who is in a call. A visit ends when the person's last device
/// has left.
pub fn update(app: &App, channel_id: Uuid, people: &HashSet<Uuid>) {
    if !app.knocks.lock().contains_key(&channel_id) {
        return;
    }
    let inside = app.knocks.change(channel_id, Instant::now(), |door| door.update(people));
    for user_id in inside {
        tell_ended(app, channel_id, user_id, None);
    }
}

/// Ends the visits of those who may not visit any more, also while they are on their way in or
/// lost their connection. Getting the right back does not bring a visit back. Call this every
/// second or so while there is a call.
pub async fn end_refused(app: &App, channel_id: Uuid) -> Result<()> {
    let visitors: Vec<Uuid> = {
        let channels = app.knocks.lock();
        channels.get(&channel_id).map(|door| door.visits.keys().copied().collect())
    }
    .unwrap_or_default();
    if visitors.is_empty() {
        return Ok(());
    }
    let mut db = app.db.acquire().await?;
    let found: Option<(Uuid, bool)> =
        sqlx::query_as("SELECT server_id, allows_visitors FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_optional(&mut *db)
            .await?;
    for user in visitors {
        let may = match found {
            Some((server_id, allows)) => Access::find(&mut db, server_id, user)
                .await?
                .is_some_and(|access| access.may_be_in_call(channel_id, allows)),
            None => false,
        };
        if !may {
            app.knocks.end_visit(channel_id, user);
        }
    }
    Ok(())
}

#[derive(Deserialize)]
pub struct Send {
    #[serde(default)]
    message: String,
}

pub async fn knock(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Send>,
) -> Result<StatusCode> {
    let message = text::line("The message", &body.message, MESSAGE_CHARS)?;
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if access.channel(channel_id).contains(Permissions::CONNECT) {
        match temporary::require_seat(&app, &mut db, &access, channel_id).await {
            Ok(()) => return Err(Error::Conflict("That channel is not full. Just join it.")),
            Err(Error::Conflict(_)) => {}
            Err(error) => return Err(error),
        }
    } else if !access.may_visit(channel_id) || !allows_visitors(&mut db, channel_id).await? {
        return Err(Error::Forbidden("You can't knock there."));
    } else if app.knocks.is_visitor(channel_id, caller.user_id) {
        return Err(Error::Conflict("Someone let you in. Just join it."));
    }
    if !message.is_empty() {
        // Everyone inside reads the words.
        access.require_not_read_only(channel_id)?;
    }
    let mut inside = app.keys.people_in(channel_id);
    if inside.is_empty() {
        return Err(Error::Conflict("Nobody is in there."));
    }
    inside.retain(|user| !app.knocks.is_visitor(channel_id, *user));
    app.limits.knock(caller.user_id)?;
    let (user_name, username): (String, String) =
        sqlx::query_as("SELECT display_name, username FROM users WHERE id = $1")
            .bind(caller.user_id)
            .fetch_one(&mut *db)
            .await?;
    let to = without_blockers(&mut db, inside, caller.user_id).await?;
    drop(db);
    let knock = Knock { user_id: caller.user_id, user_name, username, message };
    if !app.knocks.add(channel_id, knock.clone(), Instant::now()) {
        return Err(Error::Conflict("You have knocked there already."));
    }
    // The answer is the same when nobody hears it, because blocks are not told.
    let news = News::Knock { channel_id, knock, seconds_left: WAIT.as_secs() };
    tell(&app, to, channel_id, true, news);
    Ok(StatusCode::NO_CONTENT)
}

pub async fn take_back(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    if app.knocks.take_back(channel_id, caller.user_id, Instant::now()) {
        tell_ended(&app, channel_id, caller.user_id, None);
    }
    StatusCode::NO_CONTENT
}

/// For an app that lost its connection while the person waited, because nothing is sent again.
/// It says only what they would have heard.
pub async fn mine(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Mine>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let mine = app.knocks.mine(channel_id, caller.user_id, Instant::now());
    mine.map(Json).ok_or(Error::NotFound)
}

/// Who waits now, for a device that has just joined the call or connected again.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Waiting>>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    require_host(&app, &access, &caller, channel_id)?;
    let blocked: HashSet<Uuid> =
        sqlx::query_scalar("SELECT blocked_id FROM whisper_blocks WHERE user_id = $1")
            .bind(caller.user_id)
            .fetch_all(&mut *db)
            .await?
            .into_iter()
            .collect();
    let mut waiting = app.knocks.waiting(channel_id, Instant::now());
    waiting.retain(|waiting| !blocked.contains(&waiting.knock.user_id));
    Ok(Json(waiting))
}

pub async fn let_in(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    // So that it can't cross with a change to the channel or to someone's roles.
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    require_host(&app, &access, &caller, channel_id)?;
    // They never heard of this knock.
    let hears = without_blockers(&mut tx, [caller.user_id].into(), user_id).await?;
    if hears.is_empty() {
        return Err(OVER);
    }
    // It may have changed since they knocked.
    let person = Access::find(&mut tx, access.server_id, user_id).await?.ok_or(OVER)?;
    if !person.channel(channel_id).contains(Permissions::CONNECT) {
        if !person.may_visit(channel_id) || !allows_visitors(&mut tx, channel_id).await? {
            return Err(OVER);
        }
        let entry = Entry::new("visitor_let_in").place(Place::Channel(channel_id));
        entry.person(user_id).add(&mut tx, &access).await?;
    }
    // Last, so that nobody gets in when something above fails.
    if !app.knocks.let_in(channel_id, user_id, caller.user_id, Instant::now()) {
        return Err(OVER);
    }
    if let Err(error) = tx.commit().await {
        app.knocks.end_visit(channel_id, user_id);
        return Err(error.into());
    }
    let by = caller.user_id;
    let news = News::KnockLetIn { channel_id, by, seconds_left: WAIT.as_secs() };
    tell(&app, [user_id].into(), channel_id, false, news);
    tell_ended(&app, channel_id, user_id, Some(by));
    Ok(StatusCode::NO_CONTENT)
}

/// Only someone in the call whose own roles let them in can let others in.
fn require_host(app: &App, access: &Access, caller: &Caller, channel_id: Uuid) -> Result<()> {
    if !app.keys.is_member((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    access.require_in(channel_id, Permissions::CONNECT)?;
    if app.knocks.is_visitor(channel_id, caller.user_id) {
        return Err(Error::Forbidden("Someone who was let in can't let others in."));
    }
    Ok(())
}

async fn allows_visitors(db: &mut PgConnection, channel_id: Uuid) -> Result<bool> {
    let allows = sqlx::query_scalar("SELECT allows_visitors FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(db)
        .await?;
    Ok(allows)
}

/// Those among these people who have not blocked this one.
async fn without_blockers(
    db: &mut PgConnection,
    mut people: HashSet<Uuid>,
    blocked: Uuid,
) -> Result<HashSet<Uuid>> {
    let blockers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM whisper_blocks WHERE blocked_id = $1 AND user_id = ANY($2)",
    )
    .bind(blocked)
    .bind(people.iter().copied().collect::<Vec<_>>())
    .fetch_all(db)
    .await?;
    for blocker in blockers {
        people.remove(&blocker);
    }
    Ok(people)
}

/// Also to people who never heard of the knock, so apps ignore one that they don't know. It
/// says no more than `presence` does.
fn tell_ended(app: &App, channel_id: Uuid, user_id: Uuid, by: Option<Uuid>) {
    let to = app.keys.people_in(channel_id);
    tell(app, to, channel_id, true, News::KnockEnded { channel_id, user_id, by });
}

fn tell(app: &App, to: HashSet<Uuid>, channel_id: Uuid, only_inside: bool, news: News) {
    let told = Told { to: Arc::new(to), channel_id, only_inside, news: Arc::new(news) };
    // Fails only when nobody is connected any more.
    let _ = app.knock_news.send(told);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn knock_of(user_id: Uuid) -> Knock {
        let name = String::new;
        Knock { user_id, user_name: name(), username: name(), message: name() }
    }

    #[test]
    fn a_knock_and_an_unused_visit_end_by_themselves() {
        let knocks = Knocks::default();
        let [here, ann, bob] = [(); 3].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        assert!(knocks.add(here, knock_of(ann), at(0)));
        assert!(!knocks.add(here, knock_of(ann), at(119)));
        assert_eq!(knocks.waiting(here, at(119))[0].seconds_left, 1);
        assert!(knocks.waiting(here, at(120)).is_empty());
        assert!(!knocks.let_in(here, ann, bob, at(120)));

        assert!(knocks.add(here, knock_of(ann), at(120)));
        assert!(knocks.let_in(here, ann, bob, at(130)));
        assert!(!knocks.let_in(here, ann, bob, at(130)), "only the first one counts");
        let visits = |now| knocks.change(here, now, |door| door.visits.contains_key(&ann));
        assert!(visits(at(249)));
        assert!(!visits(at(250)));
        assert!(knocks.lock().is_empty());
    }

    #[test]
    fn nobody_visits_for_long_without_a_host() {
        let knocks = Knocks::default();
        let [here, ann, bob] = [(); 3].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        knocks.add(here, knock_of(ann), at(0));
        knocks.let_in(here, ann, bob, at(0));
        assert!(!knocks.end_without_host(here, false, at(1)));
        assert!(!knocks.end_without_host(here, false, at(30)));
        assert!(!knocks.end_without_host(here, true, at(31)));
        assert!(!knocks.end_without_host(here, false, at(32)));
        assert!(!knocks.end_without_host(here, false, at(61)));
        assert_eq!(knocks.let_in_by(here, ann), Some(bob));
        assert!(knocks.end_without_host(here, false, at(62)));
        assert_eq!(knocks.let_in_by(here, ann), None);
    }

    #[test]
    fn a_visit_lasts_until_the_person_leaves() {
        let knocks = Knocks::default();
        let [here, ann, bob] = [(); 3].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let later = start + 100 * WAIT;
        let inside = |people: &[Uuid], now| {
            let people = people.iter().copied().collect();
            knocks.change(here, now, |door| door.update(&people))
        };
        knocks.add(here, knock_of(ann), start);
        knocks.let_in(here, ann, bob, start);
        // On the way in.
        inside(&[bob], start);
        inside(&[bob, ann], start);
        inside(&[ann], later);
        assert_eq!(knocks.let_in_by(here, ann), Some(bob));
        inside(&[bob], later);
        assert_eq!(knocks.let_in_by(here, ann), None);
        // Coming back takes another knock.
        inside(&[bob, ann], later);
        assert_eq!(knocks.let_in_by(here, ann), None);

        // The call is over before she got there.
        knocks.add(here, knock_of(ann), later);
        knocks.let_in(here, ann, bob, later);
        inside(&[], later);
        assert_eq!(knocks.let_in_by(here, ann), None);

        // Someone who got in without help does not wait any more.
        knocks.add(here, knock_of(ann), later);
        assert_eq!(inside(&[bob, ann], later), [ann]);
        assert!(knocks.lock().is_empty());
    }
}
