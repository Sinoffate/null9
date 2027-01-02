//! Lets two to four people in a call step aside and talk among themselves. This decides who is
//! in a corner together and shows it to everyone. What they say travels as whispers, whose
//! rules are in `keys`. Corners are only in memory, and a restart ends them all.
//!
//! An app closes its microphone for the call while its person is aside. Nothing from here
//! makes it open again: see "Stepping aside" in `docs/whisper-keys.md`.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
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
    protection,
};

type State = axum::extract::State<App>;

/// A user and session.
type Device = (Uuid, Uuid);

const MOST_ASKED: usize = 3;
/// How long a question waits.
const WAIT: Duration = Duration::from_secs(60);

const OVER: Error = Error::Conflict("That question is over.");

#[derive(Clone, PartialEq)]
struct Corner {
    id: Uuid,
    by: Uuid,
    /// Everyone it was made for, the one who asked too. Nobody else ever gets in.
    people: BTreeSet<Uuid>,
    asked_at: Instant,
    /// Those who have not answered yet.
    waiting: BTreeSet<Uuid>,
    /// By user, with the session of the device that is aside. At first only the one who asked.
    inside: BTreeMap<Uuid, Uuid>,
    /// Whether anyone has come.
    has_begun: bool,
}

/// Why someone is not aside any more, though they did not go back themselves.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Reason {
    /// Everyone else went.
    Alone,
    NobodyCame,
    /// They may not whisper here any more, don't accept whispers, or blocked someone in there.
    Removed,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Ended {
    #[serde(skip)]
    device: Device,
    channel_id: Uuid,
    id: Uuid,
    reason: Reason,
}

/// What one device gets to know.
#[derive(Debug, PartialEq, Serialize)]
pub struct View {
    mine: Option<Mine>,
    /// The questions that wait for this person, the oldest first.
    asks: Vec<Ask>,
}

#[derive(Debug, PartialEq, Serialize)]
struct Mine {
    id: Uuid,
    inside: BTreeSet<Uuid>,
    waiting: BTreeSet<Uuid>,
}

#[derive(Debug, PartialEq, Serialize)]
struct Ask {
    id: Uuid,
    by: Uuid,
    people: BTreeSet<Uuid>,
    seconds_left: u64,
}

#[derive(Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum News {
    /// How things stand now, in place of what came before.
    Aside {
        channel_id: Uuid,
        #[serde(flatten)]
        view: View,
    },
    AsideEnded(Ended),
}

/// Something changed for these people.
#[derive(Clone)]
pub struct Told {
    channel_id: Uuid,
    to: Arc<HashSet<Uuid>>,
    ended: Arc<Vec<Ended>>,
}

impl Told {
    /// What to send to a device, if it is in the call.
    pub fn for_device(&self, app: &App, device: Device) -> Vec<News> {
        let channel_id = self.channel_id;
        if !self.to.contains(&device.0) || !app.keys.is_in_call(device, channel_id) {
            return Vec::new();
        }
        let ended = self.ended.iter().filter(|ended| ended.device == device);
        let mut news: Vec<_> = ended.cloned().map(News::AsideEnded).collect();
        let view = app.asides.view(channel_id, device, Instant::now());
        news.push(News::Aside { channel_id, view });
        news
    }
}

/// The corners of one call.
#[derive(Clone, Default)]
struct Corners {
    all: Vec<Corner>,
    ended: Vec<Ended>,
}

impl Corners {
    fn of(&self, user: Uuid) -> Option<&Corner> {
        self.all.iter().find(|corner| corner.inside.contains_key(&user))
    }

    fn is_aside(&self, user: Uuid) -> bool {
        self.of(user).is_some_and(|corner| corner.has_begun)
    }

    /// `None` if they are in a corner already, or wait for an answer.
    fn ask(&mut self, (user, session): Device, asked: &[Uuid], now: Instant) -> Option<Uuid> {
        if self.of(user).is_some() {
            return None;
        }
        let waiting: BTreeSet<Uuid> = asked.iter().copied().collect();
        let id = Uuid::new_v4();
        self.all.push(Corner {
            id,
            by: user,
            people: waiting.iter().copied().chain([user]).collect(),
            asked_at: now,
            waiting,
            inside: [(user, session)].into(),
            has_begun: false,
        });
        Some(id)
    }

    /// False if the question is over, or was not for them.
    fn answer(&mut self, (user, session): Device, id: Uuid, yes: bool) -> bool {
        let waits = |corner: &Corner| corner.id == id && corner.waiting.contains(&user);
        if !self.all.iter().any(waits) || yes && self.is_aside(user) {
            return false;
        }
        for corner in &mut self.all {
            if yes {
                // Each person is in one corner at most, so this is a no to everything else, and
                // takes back what they asked themselves.
                corner.waiting.remove(&user);
                corner.inside.remove(&user);
            }
            if corner.id == id {
                corner.waiting.remove(&user);
                if yes {
                    corner.inside.insert(user, session);
                    corner.has_begun = true;
                }
            }
        }
        true
    }

    fn come_back(&mut self, device: Device) {
        for corner in &mut self.all {
            if corner.inside.get(&device.0) == Some(&device.1) {
                corner.inside.remove(&device.0);
            }
        }
    }

    fn take_out(&mut self, channel_id: Uuid, user: Uuid) {
        for corner in &mut self.all {
            if let Some(session) = corner.inside.remove(&user) {
                let (id, device) = (corner.id, (user, session));
                self.ended.push(Ended { device, channel_id, id, reason: Reason::Removed });
            }
        }
    }

    fn keep_only(&mut self, devices: &HashSet<Device>) {
        for corner in &mut self.all {
            corner.inside.retain(|user, session| devices.contains(&(*user, *session)));
            corner.waiting.retain(|user| devices.iter().any(|(there, _)| there == user));
        }
    }

    /// Ends the questions whose time is up, and every corner with nobody to talk to.
    fn tidy(&mut self, channel_id: Uuid, now: Instant) {
        for corner in &mut self.all {
            if now.duration_since(corner.asked_at) >= WAIT {
                corner.waiting.clear();
            }
        }
        let ended = &mut self.ended;
        self.all.retain(|corner| {
            let goes_on = match corner.inside.len() {
                0 => false,
                1 => !corner.has_begun && !corner.waiting.is_empty(),
                _ => true,
            };
            if !goes_on {
                let reason = if corner.has_begun { Reason::Alone } else { Reason::NobodyCame };
                let left = corner.inside.iter().map(|(user, session)| (*user, *session));
                ended.extend(left.map(|device| Ended {
                    device,
                    channel_id,
                    id: corner.id,
                    reason,
                }));
            }
            goes_on
        });
    }

    fn view(&self, (user, session): Device, now: Instant) -> View {
        let mine = self.of(user).filter(|corner| corner.inside.get(&user) == Some(&session));
        let asks = self.all.iter().filter(|corner| corner.waiting.contains(&user));
        let asks = asks.map(|corner| Ask {
            id: corner.id,
            by: corner.by,
            people: corner.people.clone(),
            seconds_left: WAIT.saturating_sub(now.duration_since(corner.asked_at)).as_secs(),
        });
        View {
            mine: mine.map(|corner| Mine {
                id: corner.id,
                inside: corner.inside.keys().copied().collect(),
                waiting: corner.waiting.clone(),
            }),
            asks: asks.collect(),
        }
    }
}

/// By channel.
#[derive(Default)]
pub struct Asides(Mutex<HashMap<Uuid, Vec<Corner>>>);

impl Asides {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Vec<Corner>>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Also says whom to tell. `None` if nothing is different now.
    fn change<T>(
        &self,
        channel_id: Uuid,
        now: Instant,
        change: impl FnOnce(&mut Corners) -> T,
    ) -> (T, Option<Told>) {
        let mut channels = self.lock();
        let before = channels.remove(&channel_id).unwrap_or_default();
        let mut corners = Corners { all: before.clone(), ended: Vec::new() };
        let done = change(&mut corners);
        corners.tidy(channel_id, now);
        let Corners { all, ended } = corners;
        let gone = before.iter().filter(|corner| !all.contains(corner));
        let new = all.iter().filter(|corner| !before.contains(corner));
        let to: HashSet<Uuid> =
            gone.chain(new).flat_map(|corner| corner.people.iter().copied()).collect();
        if !all.is_empty() {
            channels.insert(channel_id, all);
        }
        let told =
            (!to.is_empty()).then(|| Told { channel_id, to: Arc::new(to), ended: Arc::new(ended) });
        (done, told)
    }

    fn view(&self, channel_id: Uuid, device: Device, now: Instant) -> View {
        let all = self.lock().get(&channel_id).cloned().unwrap_or_default();
        Corners { all, ended: Vec::new() }.view(device, now)
    }

    /// Everyone whom the rest of the call does not hear.
    pub fn people_aside(&self, channel_id: Uuid) -> Vec<Uuid> {
        let channels = self.lock();
        let corners = channels.get(&channel_id).into_iter().flatten();
        let begun = corners.filter(|corner| corner.has_begun);
        begun.flat_map(|corner| corner.inside.keys().copied()).collect()
    }
}

fn change<T>(app: &App, channel_id: Uuid, change: impl FnOnce(&mut Corners) -> T) -> T {
    let (done, told) = app.asides.change(channel_id, Instant::now(), change);
    if let Some(told) = told {
        // Fails only when nobody is connected any more.
        let _ = app.aside_news.send(told);
    }
    done
}

/// Call this at each change of who is in a call.
pub fn update(app: &App, channel_id: Uuid) {
    if !app.asides.lock().contains_key(&channel_id) {
        return;
    }
    let devices = app.keys.devices_in(channel_id).into_iter().collect();
    change(app, channel_id, |corners| corners.keep_only(&devices));
}

/// Takes out those who may not be there any more, and ends questions that nobody answered.
/// Call this every second or so.
pub async fn check(app: &App) -> Result<()> {
    let channels: Vec<(Uuid, Vec<Vec<Uuid>>)> = {
        let channels = app.asides.lock();
        let inside = |corner: &Corner| corner.inside.keys().copied().collect();
        channels.iter().map(|(id, all)| (*id, all.iter().map(inside).collect())).collect()
    };
    if channels.is_empty() {
        return Ok(());
    }
    let mut db = app.db.acquire().await?;
    for (channel_id, corners) in channels {
        let mut out = Vec::new();
        for people in corners {
            let found = Found::look_up(app, &mut db, channel_id, &people).await?;
            // Whoever blocked someone goes, or the other one would learn of the block.
            let stays = |user: &Uuid| found.may(*user) && !found.has_blocked_any(*user, &people);
            out.extend(people.iter().copied().filter(|user| !stays(user)));
        }
        change(app, channel_id, |corners| {
            for user in out {
                corners.take_out(channel_id, user);
            }
        });
    }
    Ok(())
}

/// What decides whether some people can be in a corner together.
struct Found {
    /// Those who may whisper here, and accept whispers.
    access: HashMap<Uuid, Access>,
    /// Who blocked whom.
    blocks: HashSet<(Uuid, Uuid)>,
}

impl Found {
    async fn look_up(
        app: &App,
        db: &mut PgConnection,
        channel_id: Uuid,
        people: &[Uuid],
    ) -> Result<Self> {
        let server: Option<Uuid> =
            sqlx::query_scalar("SELECT server_id FROM channels WHERE id = $1")
                .bind(channel_id)
                .fetch_optional(&mut *db)
                .await?;
        let willing: Vec<Uuid> =
            sqlx::query_scalar("SELECT id FROM users WHERE id = ANY($1) AND accepts_whispers")
                .bind(people)
                .fetch_all(&mut *db)
                .await?;
        let mut found = HashMap::new();
        for user in willing {
            let Some(server) = server else { break };
            if app.rounds.mutes_anywhere(user, Instant::now()) {
                continue;
            }
            if let Some(access) = Access::find(db, server, user).await?
                && access.may_whisper_to(channel_id)
            {
                found.insert(user, access);
            }
        }
        let blocks = sqlx::query_as(
            "SELECT user_id, blocked_id FROM whisper_blocks
             WHERE user_id = ANY($1) AND blocked_id = ANY($1)",
        )
        .bind(people)
        .fetch_all(db)
        .await?;
        Ok(Self { access: found, blocks: blocks.into_iter().collect() })
    }

    fn may(&self, user: Uuid) -> bool {
        self.access.contains_key(&user)
    }

    fn has_blocked_any(&self, user: Uuid, people: &[Uuid]) -> bool {
        people.iter().any(|other| self.blocks.contains(&(user, *other)))
    }

    /// Whether these two can whisper to each other.
    async fn can_meet(
        &self,
        db: &mut PgConnection,
        channel_id: Uuid,
        (a, b): (Uuid, Uuid),
    ) -> Result<bool> {
        for (from, to) in [(a, b), (b, a)] {
            let Some(access) = self.access.get(&from) else { return Ok(false) };
            if self.blocks.contains(&(from, to))
                || !protection::out_of_reach(
                    db,
                    access,
                    &[to],
                    protection::Act::Whisper,
                    channel_id,
                )
                .await?
                .is_empty()
            {
                return Ok(false);
            }
        }
        Ok(true)
    }
}

#[derive(Deserialize)]
pub struct AskFor {
    people: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Asked {
    id: Uuid,
    /// Those who were left out, and never why.
    not_asked: BTreeSet<Uuid>,
}

pub async fn ask(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<AskFor>,
) -> Result<(StatusCode, Json<Asked>)> {
    let mut wanted = body.people;
    let mut seen = HashSet::new();
    wanted.retain(|user| seen.insert(*user));
    if wanted.is_empty() || wanted.len() > MOST_ASKED || wanted.contains(&caller.user_id) {
        return Err(Error::Invalid("Pick one to three other people.".into()));
    }
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let device = require_member(&app, &caller, channel_id)?;
    if !access.may_whisper_to(channel_id) {
        return Err(Error::Forbidden("You can't step aside here."));
    }
    app.limits.aside(caller.user_id)?;
    let everyone: Vec<Uuid> = wanted.iter().copied().chain([caller.user_id]).collect();
    let found = Found::look_up(&app, &mut db, channel_id, &everyone).await?;
    if !found.may(caller.user_id) {
        return Err(Error::Conflict("Let people whisper to you first, in the settings."));
    }
    let there = app.keys.accounts_in(channel_id);
    let mut together = vec![caller.user_id];
    let mut not_asked = BTreeSet::new();
    for user in wanted {
        let mut can = there.contains(&user) && found.may(user);
        for other in &together {
            can = can && found.can_meet(&mut db, channel_id, (user, *other)).await?;
        }
        if can {
            together.push(user);
        } else {
            not_asked.insert(user);
        }
    }
    drop(db);
    let id = change(&app, channel_id, |corners| {
        let free = |user: &Uuid| !corners.is_aside(*user);
        let (asked, busy): (Vec<Uuid>, Vec<Uuid>) = together[1..].iter().partition(|u| free(u));
        not_asked.extend(busy);
        if asked.is_empty() {
            return Err(Error::Conflict("Nobody you picked can step aside now."));
        }
        let id = corners.ask(device, &asked, Instant::now());
        id.ok_or(Error::Conflict("You have asked already, or are aside. Go back first."))
    })?;
    // They may have left the call since the look above.
    update(&app, channel_id);
    Ok((StatusCode::CREATED, Json(Asked { id, not_asked })))
}

#[derive(Deserialize)]
pub struct Answer {
    yes: bool,
}

pub async fn answer(
    app: State,
    caller: Caller,
    Path((channel_id, id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Answer>,
) -> Result<StatusCode> {
    let device = require_member(&app, &caller, channel_id)?;
    if body.yes {
        let mut db = app.db.acquire().await?;
        // It may have changed since they were asked.
        let found = Found::look_up(&app, &mut db, channel_id, &[caller.user_id]).await?;
        if !found.may(caller.user_id) {
            return Err(Error::Forbidden("You can't step aside here."));
        }
    }
    if !change(&app, channel_id, |corners| {
        // Here, because nothing else ends a question at the very second.
        corners.tidy(channel_id, Instant::now());
        corners.answer(device, id, body.yes)
    }) {
        return Err(OVER);
    }
    update(&app, channel_id);
    Ok(StatusCode::NO_CONTENT)
}

/// Also takes back a question that nobody has said yes to.
pub async fn come_back(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    let device = (caller.user_id, caller.session_id);
    change(&app, channel_id, |corners| corners.come_back(device));
    StatusCode::NO_CONTENT
}

/// For an app that has just joined the call or connected again.
pub async fn get(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<View>> {
    let device = require_member(&app, &caller, channel_id)?;
    Ok(Json(app.asides.view(channel_id, device, Instant::now())))
}

fn require_member(app: &App, caller: &Caller, channel_id: Uuid) -> Result<Device> {
    let device = (caller.user_id, caller.session_id);
    if app.keys.is_member(device, channel_id) {
        Ok(device)
    } else {
        Err(Error::Conflict("This device is not in that channel's call."))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Scene {
        asides: Asides,
        here: Uuid,
        start: Instant,
    }

    impl Scene {
        fn new() -> Self {
            Self { asides: Asides::default(), here: Uuid::new_v4(), start: Instant::now() }
        }

        /// What `change` does after so many seconds, and who is told why theirs ended.
        fn at<T>(
            &self,
            seconds: u64,
            change: impl FnOnce(&mut Corners) -> T,
        ) -> (T, Vec<(Uuid, Reason)>) {
            let now = self.start + Duration::from_secs(seconds);
            let (done, told) = self.asides.change(self.here, now, change);
            let ended =
                told.map(|told| told.ended.iter().map(|e| (e.device.0, e.reason)).collect());
            (done, ended.unwrap_or_default())
        }

        fn ask(&self, by: Device, people: &[Device]) -> Uuid {
            let people: Vec<Uuid> = people.iter().map(|device| device.0).collect();
            self.at(0, |corners| corners.ask(by, &people, self.start)).0.unwrap()
        }

        fn aside(&self) -> Vec<Uuid> {
            self.asides.people_aside(self.here)
        }
    }

    fn devices<const N: usize>() -> [Device; N] {
        let mut devices = [(); N].map(|()| (Uuid::new_v4(), Uuid::new_v4()));
        devices.sort_unstable();
        devices
    }

    #[test]
    fn a_question_ends_by_itself() {
        let s = Scene::new();
        let [ann, bob] = devices();
        let id = s.ask(ann, &[bob]);
        assert_eq!(s.at(59, |_| ()).1, []);
        assert_eq!(s.at(60, |_| ()).1, [(ann.0, Reason::NobodyCame)]);
        assert!(!s.at(60, |corners| corners.answer(bob, id, true)).0);
        assert!(s.asides.lock().is_empty());
    }

    #[test]
    fn a_corner_goes_on_after_the_questions_ended() {
        let s = Scene::new();
        let [ann, bob, cat] = devices();
        let id = s.ask(ann, &[bob, cat]);
        assert!(s.aside().is_empty());
        assert!(s.at(10, |corners| corners.answer(bob, id, true)).0);
        assert_eq!(s.at(600, |_| ()).1, []);
        assert_eq!(s.aside(), [ann.0, bob.0]);
        assert!(!s.at(600, |corners| corners.answer(cat, id, true)).0);
        // Whoever went back can't get in again without being asked.
        assert_eq!(s.at(700, |corners| corners.come_back(ann)).1, [(bob.0, Reason::Alone)]);
        assert!(!s.at(700, |corners| corners.answer(ann, id, true)).0);
        assert!(s.aside().is_empty());
    }

    #[test]
    fn a_yes_takes_back_what_the_person_asked_themselves() {
        let s = Scene::new();
        let [ann, bob, cat] = devices();
        let anns = s.ask(ann, &[bob]);
        let bobs = s.ask(bob, &[cat]);
        assert!(s.at(1, |corners| corners.answer(bob, anns, true)).0);
        assert!(!s.at(1, |corners| corners.answer(cat, bobs, true)).0);
        assert_eq!(s.aside(), [ann.0, bob.0]);
    }

    #[test]
    fn only_the_device_that_is_aside_can_go_back() {
        let s = Scene::new();
        let [ann, bob] = devices();
        let id = s.ask(ann, &[bob]);
        s.at(1, |corners| corners.answer(bob, id, true));
        let other = (bob.0, Uuid::new_v4());
        s.at(2, |corners| corners.come_back(other));
        assert_eq!(s.aside(), [ann.0, bob.0]);
        assert_eq!(s.asides.view(s.here, other, s.start).mine, None);
        // The device that is aside left the call, and the other one is still in it.
        let ended = s.at(3, |corners| corners.keep_only(&[ann, other].into())).1;
        assert_eq!(ended, [(ann.0, Reason::Alone)]);
    }

    #[test]
    fn someone_who_is_taken_out_is_told() {
        let s = Scene::new();
        let [ann, bob] = devices();
        let id = s.ask(ann, &[bob]);
        s.at(1, |corners| corners.answer(bob, id, true));
        let ended = s.at(2, |corners| corners.take_out(s.here, ann.0)).1;
        assert_eq!(ended, [(ann.0, Reason::Removed), (bob.0, Reason::Alone)]);
    }
}
