//! Rounds: something short that the people in one call do together, such as a ready check. All
//! of it is in memory only. A round ends with the call at the latest, and with a restart.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path},
    permissions::Permissions,
    secret_roles::{self, NewGame, SecretRoles},
    wheel::{self, NewEntry, ShownWheel, Wheel},
};

type State = axum::extract::State<App>;

/// The kinds that this server knows, for apps that know more of them.
pub const KINDS: &[&str] = &["ready_check", "wheel", "secret_roles"];

const READY_CHECK: Duration = Duration::from_secs(2 * 60);
/// Everything else goes away after this long without a move.
const WITHOUT_A_MOVE: Duration = Duration::from_secs(10 * 60);
const LOOK_EVERY: Duration = Duration::from_secs(1);
const OVER: Error = Error::Conflict("That is over already.");

/// At most one in each channel.
pub struct Rounds {
    all: Mutex<HashMap<Uuid, Round>>,
    news: broadcast::Sender<News>,
}

// Not `Debug`, because it can hold secrets.
#[derive(Clone)]
struct Round {
    id: Uuid,
    started_by: Uuid,
    /// For apps that don't know this kind of round.
    text: String,
    ends_at: Instant,
    ended: Option<Ended>,
    /// Who stopped it. Nobody did if too few people were left.
    ended_by: Option<Uuid>,
    kind: Kind,
}

#[derive(Clone)]
enum Kind {
    /// Everyone in the call, and whether they are ready.
    ReadyCheck {
        people: BTreeMap<Uuid, bool>,
    },
    Wheel(Wheel),
    SecretRoles(SecretRoles),
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Ended {
    EveryoneReady,
    TimeUp,
    /// By someone, or because too few people were left.
    Stopped,
    /// Whoever leads the game was gone for too long.
    LeaderGone,
}

/// A round as one person may see it.
#[derive(Serialize)]
pub struct Shown {
    id: Uuid,
    started_by: Uuid,
    text: String,
    /// Not a time of day, because the clock of a device can be wrong.
    seconds_left: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    ended: Option<Ended>,
    #[serde(skip_serializing_if = "Option::is_none")]
    ended_by: Option<Uuid>,
    #[serde(flatten)]
    kind: ShownKind,
}

#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
enum ShownKind {
    ReadyCheck { people: Vec<Answer> },
    Wheel(ShownWheel),
    SecretRoles(secret_roles::Shown),
}

#[derive(Debug, Serialize)]
struct Answer {
    user_id: Uuid,
    ready: bool,
}

/// On its way to the devices in one call.
#[derive(Clone)]
pub struct News {
    pub channel_id: Uuid,
    round: Arc<Round>,
    /// `None` for everyone in the call.
    only_for: Option<Arc<HashSet<Uuid>>>,
}

impl News {
    /// The only way to what is in it, so that nobody is sent more than they may see. `None` for
    /// someone who may not even learn that something changed.
    pub fn seen_by(&self, user_id: Uuid) -> Option<Shown> {
        let is_for_them = self.only_for.as_ref().is_none_or(|people| people.contains(&user_id));
        is_for_them.then(|| self.round.seen_by(user_id, Instant::now()))
    }
}

impl Round {
    fn ready_check(user_id: Uuid, name: &str, people: &HashSet<Uuid>, now: Instant) -> Self {
        Self {
            id: Uuid::new_v4(),
            started_by: user_id,
            text: format!("{name} asks if everyone is ready. Update Null9 to answer."),
            ends_at: now + READY_CHECK,
            ended: None,
            ended_by: None,
            kind: Kind::ReadyCheck {
                people: people.iter().map(|person| (*person, *person == user_id)).collect(),
            },
        }
    }

    fn wheel(user_id: Uuid, wheel: Wheel, now: Instant) -> Self {
        Self {
            id: Uuid::new_v4(),
            started_by: user_id,
            text: wheel.result(),
            ends_at: now + WITHOUT_A_MOVE,
            ended: None,
            ended_by: None,
            kind: Kind::Wheel(wheel),
        }
    }

    fn secret_roles(user_id: Uuid, name: &str, game: SecretRoles, now: Instant) -> Self {
        Self {
            id: Uuid::new_v4(),
            started_by: user_id,
            text: format!("{name} asks who plays a game with secret roles. Update Null9 to join."),
            // The game knows better. See `ends_at()`.
            ends_at: now + WITHOUT_A_MOVE,
            ended: None,
            ended_by: None,
            kind: Kind::SecretRoles(game),
        }
    }

    fn ends_at(&self, now: Instant) -> Instant {
        match &self.kind {
            Kind::SecretRoles(game) => game.ends_at(now),
            _ => self.ends_at,
        }
    }

    /// Everyone in a call may see all of a ready check and a wheel. Kinds with secrets leave them out here.
    fn seen_by(&self, user_id: Uuid, now: Instant) -> Shown {
        let kind = match &self.kind {
            Kind::ReadyCheck { people } => ShownKind::ReadyCheck {
                people: people
                    .iter()
                    .map(|(user_id, ready)| Answer { user_id: *user_id, ready: *ready })
                    .collect(),
            },
            Kind::Wheel(wheel) => ShownKind::Wheel(wheel.show(now)),
            Kind::SecretRoles(game) => {
                ShownKind::SecretRoles(game.show(user_id, now, self.ended.is_some()))
            }
        };
        Shown {
            id: self.id,
            started_by: self.started_by,
            text: self.text.clone(),
            seconds_left: self.ends_at(now).saturating_duration_since(now).as_secs(),
            ended: self.ended,
            ended_by: self.ended_by,
            kind,
        }
    }

    /// Adds whoever came and takes out whoever left. Answers whether that changed anything.
    fn follow(&mut self, here: &HashSet<Uuid>, now: Instant) -> bool {
        let people = match &mut self.kind {
            Kind::ReadyCheck { people } => people,
            Kind::Wheel(_) => return false,
            Kind::SecretRoles(game) => return game.follow(here, now),
        };
        let before = people.len();
        people.retain(|person, _| here.contains(person));
        let mut changed = people.len() < before;
        for person in here {
            people.entry(*person).or_insert_with(|| {
                changed = true;
                false
            });
        }
        changed
    }

    fn answer(&mut self, user_id: Uuid, is_ready: bool) -> Result<bool> {
        let Kind::ReadyCheck { people } = &mut self.kind else { return Err(OVER) };
        let Some(ready) = people.get_mut(&user_id) else {
            return Err(Error::Conflict("You are not in that channel's call."));
        };
        Ok(std::mem::replace(ready, is_ready) != is_ready)
    }

    fn mutes(&self, user_id: Uuid, now: Instant) -> bool {
        matches!(&self.kind, Kind::SecretRoles(game) if game.mutes(user_id, now))
    }

    fn spin(&mut self, take_out: bool, now: Instant) -> Result<bool> {
        let Kind::Wheel(wheel) = &mut self.kind else { return Err(OVER) };
        wheel.spin(take_out, now)?;
        self.text = wheel.result();
        self.ends_at = now + WITHOUT_A_MOVE;
        Ok(true)
    }

    fn game(&mut self) -> Result<&mut SecretRoles> {
        match &mut self.kind {
            Kind::SecretRoles(game) => Ok(game),
            _ => Err(OVER),
        }
    }

    /// Why it is over, if it is.
    fn end(&self, now: Instant) -> Option<Ended> {
        match &self.kind {
            Kind::ReadyCheck { people } if people.len() < 2 => Some(Ended::Stopped),
            Kind::ReadyCheck { people } if people.values().all(|ready| *ready) => {
                Some(Ended::EveryoneReady)
            }
            Kind::SecretRoles(game) => game.end(now).map(|end| match end {
                secret_roles::End::TimeUp => Ended::TimeUp,
                secret_roles::End::LeaderGone => Ended::LeaderGone,
                secret_roles::End::Empty => Ended::Stopped,
            }),
            _ => (now >= self.ends_at).then_some(Ended::TimeUp),
        }
    }
}

impl Default for Rounds {
    fn default() -> Self {
        Self { all: Mutex::default(), news: broadcast::Sender::new(256) }
    }
}

impl Rounds {
    pub fn subscribe(&self) -> broadcast::Receiver<News> {
        self.news.subscribe()
    }

    /// All that go on now, for a connection that was too slow to hear of each change.
    pub fn running(&self) -> Vec<News> {
        self.lock()
            .iter()
            .map(|(channel_id, round)| News {
                channel_id: *channel_id,
                round: Arc::new(round.clone()),
                only_for: None,
            })
            .collect()
    }

    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Round>> {
        self.all.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Call this while the rounds are locked, so that apps hear of changes in their order.
    fn tell(&self, channel_id: Uuid, round: &Round) {
        self.tell_only(channel_id, round, None);
    }

    fn tell_only(&self, channel_id: Uuid, round: &Round, people: Option<HashSet<Uuid>>) {
        let (round, only_for) = (Arc::new(round.clone()), people.map(Arc::new));
        // Fails only when nobody is connected.
        let _ = self.news.send(News { channel_id, round, only_for });
    }

    fn start(&self, channel_id: Uuid, round: Round) -> Result<()> {
        let mut all = self.lock();
        if all.contains_key(&channel_id) {
            return Err(Error::Conflict("Something else is still going on in this call."));
        }
        self.tell(channel_id, &round);
        all.insert(channel_id, round);
        Ok(())
    }

    /// Changes the round of a channel. If `change` answers that something is different, or if
    /// the round is over by now, everyone in the call is told.
    fn change(
        &self,
        channel_id: Uuid,
        now: Instant,
        change: impl FnOnce(&mut Round) -> Result<bool>,
    ) -> Result<()> {
        let mut all = self.lock();
        let round = all.get_mut(&channel_id).ok_or(OVER)?;
        let changed = change(round)?;
        round.ended = round.ended.or_else(|| round.end(now));
        if changed || round.ended.is_some() {
            self.tell(channel_id, round);
        }
        if round.ended.is_some() {
            all.remove(&channel_id);
        }
        Ok(())
    }

    /// Notices who is in this call now. Call this at each change of the call.
    pub fn follow(&self, channel_id: Uuid, here: &HashSet<Uuid>, now: Instant) {
        // Fails only when there is no round.
        let _ = self.change(channel_id, now, |round| {
            if here.is_empty() {
                round.ended = Some(Ended::Stopped);
            }
            Ok(round.follow(here, now))
        });
    }

    /// Notices whose apps are connected in this call now. Call this where `follow` is called.
    pub fn notice(&self, channel_id: Uuid, connected: &HashSet<Uuid>, now: Instant) {
        // Fails only when there is no round, or one that does not depend on this.
        let _ = self.change(channel_id, now, |round| Ok(round.game()?.notice(connected, now)));
    }

    /// Whether a game mutes this person in that call at this moment. Nothing is kept about it
    /// anywhere else, so the mute is gone as soon as the game or the person's part in it is.
    pub fn mutes(&self, channel_id: Uuid, user_id: Uuid, now: Instant) -> bool {
        self.lock().get(&channel_id).is_some_and(|round| round.mutes(user_id, now))
    }

    /// The same for any call.
    pub fn mutes_anywhere(&self, user_id: Uuid, now: Instant) -> bool {
        self.lock().values().any(|round| round.mutes(user_id, now))
    }

    /// What someone may do in the call of a channel, without what a game takes away.
    pub fn limit(&self, channel_id: Uuid, user_id: Uuid, permissions: Permissions) -> Permissions {
        match self.mutes(channel_id, user_id, Instant::now()) {
            true => permissions & !Permissions::SPEAK,
            false => permissions,
        }
    }

    /// Changes a game with secret roles.
    fn play(
        &self,
        (channel_id, round_id): (Uuid, Uuid),
        change: impl FnOnce(&mut SecretRoles) -> Result<bool>,
    ) -> Result<()> {
        self.change(channel_id, Instant::now(), |round| {
            if round.id != round_id {
                return Err(OVER);
            }
            change(round.game()?)
        })
    }

    fn pick(&self, place: (Uuid, Uuid), user_id: Uuid, picked: Uuid) -> Result<()> {
        let (channel_id, round_id) = place;
        let mut all = self.lock();
        let round = all.get_mut(&channel_id).filter(|round| round.id == round_id).ok_or(OVER)?;
        if let Some(people) = round.game()?.pick(user_id, picked, Instant::now())? {
            self.tell_only(channel_id, round, Some(people));
        }
        Ok(())
    }

    fn answer(&self, place: (Uuid, Uuid), user_id: Uuid, is_ready: bool) -> Result<()> {
        let (channel_id, round_id) = place;
        self.change(channel_id, Instant::now(), |round| {
            if round.id != round_id {
                return Err(OVER);
            }
            round.answer(user_id, is_ready)
        })
    }
}

/// Ends rounds whose time is up, for ever.
pub async fn watch(app: App) {
    let mut often = tokio::time::interval(LOOK_EVERY);
    loop {
        often.tick().await;
        let channels: Vec<Uuid> = app.rounds.lock().keys().copied().collect();
        for channel_id in channels {
            app.rounds.follow(channel_id, &app.keys.accounts_in(channel_id), Instant::now());
            app.rounds.notice(channel_id, &app.keys.connected_in(channel_id), Instant::now());
        }
    }
}

fn require_in_call(app: &App, caller: &Caller, channel_id: Uuid) -> Result<()> {
    if !app.keys.is_in_call((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    Ok(())
}

/// Fails unless the caller sees the channel and this device is in its call.
async fn enter(app: &App, caller: &Caller, channel_id: Uuid) -> Result<()> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    require_in_call(app, caller, channel_id)
}

/// `null` if there is none. For apps that just joined or lost their connection.
pub async fn get(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Option<Shown>>> {
    enter(&app, &caller, channel_id).await?;
    let all = app.rounds.lock();
    Ok(Json(all.get(&channel_id).map(|round| round.seen_by(caller.user_id, Instant::now()))))
}

pub async fn start_ready_check(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<(StatusCode, Json<Shown>)> {
    enter(&app, &caller, channel_id).await?;
    app.limits.round(caller.user_id)?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1")
        .bind(caller.user_id)
        .fetch_one(&app.db)
        .await?;
    // Again, because they may have left meanwhile.
    require_in_call(&app, &caller, channel_id)?;
    let people = app.keys.accounts_in(channel_id);
    if people.len() < 2 {
        return Err(Error::Conflict("You are the only one here."));
    }
    let now = Instant::now();
    let round = Round::ready_check(caller.user_id, &name, &people, now);
    let shown = round.seen_by(caller.user_id, now);
    app.rounds.start(channel_id, round)?;
    Ok((StatusCode::CREATED, Json(shown)))
}

pub async fn say_ready(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    answer(&app, &caller, path.0, true).await
}

pub async fn take_back(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    answer(&app, &caller, path.0, false).await
}

async fn answer(
    app: &App,
    caller: &Caller,
    place: (Uuid, Uuid),
    is_ready: bool,
) -> Result<StatusCode> {
    enter(app, caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    app.rounds.answer(place, caller.user_id, is_ready)?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct NewWheel {
    entries: Vec<NewEntry>,
}

/// Spins it at once. Nobody sees what is on it before.
pub async fn start_wheel(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(new): Json<NewWheel>,
) -> Result<(StatusCode, Json<Shown>)> {
    enter(&app, &caller, channel_id).await?;
    app.limits.round(caller.user_id)?;
    let here: Vec<Uuid> = app.keys.accounts_in(channel_id).into_iter().collect();
    let names: HashMap<Uuid, String> =
        sqlx::query_as("SELECT id, display_name FROM users WHERE id = ANY($1)")
            .bind(here)
            .fetch_all(&app.db)
            .await?
            .into_iter()
            .collect();
    let entries = wheel::entries(new.entries, |user_id| names.get(&user_id).cloned())?;
    // Again, because they may have left meanwhile.
    require_in_call(&app, &caller, channel_id)?;
    let now = Instant::now();
    let round = Round::wheel(caller.user_id, Wheel::new(entries, now), now);
    let shown = round.seen_by(caller.user_id, now);
    app.rounds.start(channel_id, round)?;
    Ok((StatusCode::CREATED, Json(shown)))
}

#[derive(Deserialize)]
pub struct Spin {
    /// Whether the entry that was chosen last leaves the wheel first.
    #[serde(default)]
    take_out: bool,
}

/// For whoever started it and for whoever may move people, if they are in the call.
pub async fn spin(
    app: State,
    caller: Caller,
    Path((channel_id, round_id)): Path<(Uuid, Uuid)>,
    Json(Spin { take_out }): Json<Spin>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    require_in_call(&app, &caller, channel_id)?;
    app.limits.round_answer(caller.user_id)?;
    let now = Instant::now();
    app.rounds.change(channel_id, now, |round| {
        if round.id != round_id {
            return Err(OVER);
        }
        if round.started_by != caller.user_id {
            access.require_in(channel_id, Permissions::MOVE_MEMBERS)?;
        }
        round.spin(take_out, now)
    })?;
    Ok(StatusCode::NO_CONTENT)
}

/// Asks who plays. Whoever starts it leads the game.
pub async fn start_secret_roles(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(new): Json<NewGame>,
) -> Result<(StatusCode, Json<Shown>)> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    require_in_call(&app, &caller, channel_id)?;
    app.limits.round(caller.user_id)?;
    let roles = new.check()?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *db)
        .await?;
    // Again, because they may have left meanwhile.
    require_in_call(&app, &caller, channel_id)?;
    if app.keys.accounts_in(channel_id).len() < 2 {
        return Err(Error::Conflict("You are the only one here."));
    }
    let now = Instant::now();
    let game = SecretRoles::new(caller.user_id, roles, now);
    let round = Round::secret_roles(caller.user_id, &name, game, now);
    let shown = round.seen_by(caller.user_id, now);
    app.rounds.start(channel_id, round)?;
    Ok((StatusCode::CREATED, Json(shown)))
}

/// The game mutes people at night, so nobody gets into it but by asking for it themselves.
pub async fn join_game(
    app: State,
    caller: Caller,
    Path(place): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, place.0, caller.user_id).await?;
    drop(db);
    if !access.channel(place.0).contains(Permissions::SPEAK | Permissions::SEND_MESSAGES) {
        return Err(Error::Forbidden("You can watch, but not play here."));
    }
    require_in_call(&app, &caller, place.0)?;
    app.limits.round_answer(caller.user_id)?;
    app.rounds.play(place, |game| game.join(caller.user_id, Instant::now()))?;
    Ok(StatusCode::NO_CONTENT)
}

/// Ends the game's mute for the caller. Nothing may stand in the way of that: no permission, no
/// limit of its own, and not which device they use.
pub async fn leave_game(app: State, caller: Caller, Path(place): Path<(Uuid, Uuid)>) -> StatusCode {
    // Fails only if that game is over.
    let _ = app.rounds.play(place, |game| Ok(game.leave(caller.user_id, Instant::now())));
    StatusCode::NO_CONTENT
}

/// For what whoever leads does. The game checks that it is them.
async fn lead(
    app: &App,
    caller: &Caller,
    place: (Uuid, Uuid),
    change: impl FnOnce(&mut SecretRoles, Instant) -> Result<bool>,
) -> Result<StatusCode> {
    enter(app, caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    app.rounds.play(place, |game| change(game, Instant::now()))?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn change_roles(
    app: State,
    caller: Caller,
    Path(place): Path<(Uuid, Uuid)>,
    Json(new): Json<NewGame>,
) -> Result<StatusCode> {
    let roles = new.check()?;
    lead(&app, &caller, place, |game, now| game.change_roles(caller.user_id, roles, now)).await
}

pub async fn deal(
    app: State,
    caller: Caller,
    Path(place): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    lead(&app, &caller, place, |game, _| game.deal(caller.user_id)).await
}

pub async fn start_night(
    app: State,
    caller: Caller,
    Path(place): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    lead(&app, &caller, place, |game, now| game.start_night(caller.user_id, now)).await
}

pub async fn end_night(
    app: State,
    caller: Caller,
    Path(place): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    lead(&app, &caller, place, |game, _| game.end_night(caller.user_id)).await
}

type Member = Path<(Uuid, Uuid, Uuid)>;

pub async fn take_out(app: State, caller: Caller, path: Member) -> Result<StatusCode> {
    let (channel_id, round_id, user_id) = path.0;
    lead(&app, &caller, (channel_id, round_id), |game, now| {
        game.take_out(caller.user_id, user_id, now)
    })
    .await
}

pub async fn set_out(app: State, caller: Caller, path: Member) -> Result<StatusCode> {
    let (channel_id, round_id, user_id) = path.0;
    let place = (channel_id, round_id);
    lead(&app, &caller, place, |game, _| game.set_out(caller.user_id, user_id, true)).await
}

pub async fn set_in(app: State, caller: Caller, path: Member) -> Result<StatusCode> {
    let (channel_id, round_id, user_id) = path.0;
    let place = (channel_id, round_id);
    lead(&app, &caller, place, |game, _| game.set_out(caller.user_id, user_id, false)).await
}

#[derive(Deserialize)]
pub struct Picked {
    user_id: Uuid,
}

pub async fn pick(
    app: State,
    caller: Caller,
    Path(place): Path<(Uuid, Uuid)>,
    Json(picked): Json<Picked>,
) -> Result<StatusCode> {
    enter(&app, &caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    app.rounds.pick(place, caller.user_id, picked.user_id)?;
    Ok(StatusCode::NO_CONTENT)
}

/// For whoever started it, on any device, and for whoever may move people.
pub async fn stop(
    app: State,
    caller: Caller,
    Path((channel_id, round_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    let done = app.rounds.change(channel_id, Instant::now(), |round| {
        if round.id != round_id {
            return Err(OVER);
        }
        if round.started_by != caller.user_id {
            access.require_in(channel_id, Permissions::MOVE_MEMBERS)?;
        }
        round.ended = Some(Ended::Stopped);
        round.ended_by = Some(caller.user_id);
        Ok(true)
    });
    match done {
        // Ending what has ended is fine.
        Ok(()) | Err(Error::Conflict(_)) => Ok(StatusCode::NO_CONTENT),
        Err(error) => Err(error),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Scene {
        rounds: Rounds,
        news: broadcast::Receiver<News>,
        channel: Uuid,
        id: Uuid,
        start: Instant,
        people: [Uuid; 3],
    }

    /// Ann asks Bob. Cat is not there yet.
    fn scene() -> Scene {
        let rounds = Rounds::default();
        let news = rounds.subscribe();
        let (channel, start) = (Uuid::new_v4(), Instant::now());
        let people = [(); 3].map(|()| Uuid::new_v4());
        let round =
            Round::ready_check(people[0], "Ann", &people[..2].iter().copied().collect(), start);
        let id = round.id;
        rounds.start(channel, round).unwrap();
        Scene { rounds, news, channel, id, start, people }
    }

    impl Scene {
        fn follow(&self, here: &[Uuid], second: u64) {
            let now = self.start + Duration::from_secs(second);
            self.rounds.follow(self.channel, &here.iter().copied().collect(), now);
        }

        fn say(&self, person: Uuid, is_ready: bool) -> Result<()> {
            self.rounds.answer((self.channel, self.id), person, is_ready)
        }

        /// How it ended and who is not ready, from the next news. `None` if there is none.
        fn hear(&mut self) -> Option<(Option<Ended>, Vec<Uuid>)> {
            let round = self.news.try_recv().ok()?.round;
            let Kind::ReadyCheck { people } = &round.kind else { panic!() };
            let missing = people.iter().filter(|(_, ready)| !**ready).map(|(id, _)| *id);
            Some((round.ended, missing.collect()))
        }
    }

    #[test]
    fn it_ends_when_the_last_one_is_ready() {
        let mut s = scene();
        let [ann, bob, cat] = s.people;
        assert_eq!(s.hear(), Some((None, vec![bob])));
        s.follow(&[ann, bob, cat], 5);
        assert_eq!(s.hear().unwrap().1.len(), 2);
        s.say(bob, true).unwrap();
        assert_eq!(s.hear(), Some((None, vec![cat])));
        s.say(ann, false).unwrap();
        s.say(ann, false).unwrap();
        assert_eq!(s.hear().unwrap().1.len(), 2);
        s.say(cat, true).unwrap();
        assert_eq!(s.hear(), Some((None, vec![ann])));
        s.say(ann, true).unwrap();
        assert_eq!(s.hear(), Some((Some(Ended::EveryoneReady), vec![])));
        assert_eq!(s.hear(), None);
        assert!(s.say(ann, false).is_err());
        assert!(s.rounds.lock().is_empty());
    }

    #[test]
    fn a_slow_connection_can_catch_up() {
        let mut s = scene();
        let [ann, bob, cat] = s.people;
        s.follow(&[ann, bob, cat], 1);
        for n in 0..300 {
            s.say(bob, n % 2 == 1).unwrap();
        }
        assert!(matches!(s.news.try_recv(), Err(broadcast::error::TryRecvError::Lagged(_))));
        let running = s.rounds.running();
        assert_eq!((running.len(), running[0].channel_id), (1, s.channel));
        let ShownKind::ReadyCheck { people } = running[0].seen_by(cat).unwrap().kind else {
            panic!()
        };
        let ready: HashSet<Uuid> =
            people.iter().filter(|one| one.ready).map(|one| one.user_id).collect();
        assert_eq!(ready, HashSet::from([ann, bob]));
    }

    #[test]
    fn whoever_leaves_does_not_hold_it_up() {
        let mut s = scene();
        let [ann, bob, cat] = s.people;
        s.follow(&[ann, bob, cat], 1);
        s.say(bob, true).unwrap();
        s.follow(&[ann, bob], 2);
        let told: Vec<_> = std::iter::from_fn(|| s.hear()).collect();
        assert_eq!(told.last(), Some(&(Some(Ended::EveryoneReady), vec![])));

        // Nobody is ready together with nobody.
        let mut s = scene();
        s.follow(&[s.people[0]], 1);
        s.hear();
        assert_eq!(s.hear(), Some((Some(Ended::Stopped), vec![])));
    }

    #[test]
    fn it_goes_on_without_the_person_who_asked() {
        let mut s = scene();
        let [_, bob, cat] = s.people;
        s.follow(&[bob, cat], 1);
        s.say(bob, true).unwrap();
        s.say(cat, true).unwrap();
        let told: Vec<_> = std::iter::from_fn(|| s.hear()).collect();
        assert_eq!(told.last(), Some(&(Some(Ended::EveryoneReady), vec![])));
    }

    #[test]
    fn after_two_minutes_it_says_who_was_missing() {
        let mut s = scene();
        let [ann, bob, _] = s.people;
        s.hear();
        s.follow(&[ann, bob], 119);
        assert_eq!(s.hear(), None);
        s.follow(&[ann, bob], 120);
        assert_eq!(s.hear(), Some((Some(Ended::TimeUp), vec![bob])));
        assert!(s.rounds.lock().is_empty());
    }

    #[test]
    fn a_wheel_goes_ten_minutes_after_the_last_spin() {
        let rounds = Rounds::default();
        let (channel, ann, start) = (Uuid::new_v4(), Uuid::new_v4(), Instant::now());
        let begin = || {
            let entries = ["one", "two"].map(|text| NewEntry::Text { text: text.into() }).into();
            let wheel = Wheel::new(wheel::entries(entries, |_| None).unwrap(), start);
            rounds.start(channel, Round::wheel(ann, wheel, start)).unwrap();
        };
        let at = |second| start + Duration::from_secs(second);
        let mut news = rounds.subscribe();
        begin();
        // One person is enough, and who comes and goes changes nothing.
        rounds.follow(channel, &[ann].into(), at(599));
        rounds.change(channel, at(599), |round| round.spin(false, at(599))).unwrap();
        rounds.follow(channel, &[ann, Uuid::new_v4()].into(), at(1198));
        assert_eq!(rounds.lock().len(), 1);
        rounds.follow(channel, &[ann].into(), at(1199));
        assert!(rounds.lock().is_empty());
        let told: Vec<_> = std::iter::from_fn(|| news.try_recv().ok()).collect();
        let ends: Vec<_> = told.iter().map(|news| news.round.ended).collect();
        assert_eq!(ends, [None, None, Some(Ended::TimeUp)]);

        // It ends with the call.
        begin();
        rounds.follow(channel, &HashSet::new(), at(1));
        assert!(rounds.lock().is_empty());
        // Nobody is ready on a wheel, and nobody spins a ready check.
        begin();
        let id = rounds.lock()[&channel].id;
        assert!(rounds.answer((channel, id), ann, true).is_err());
        assert!(
            scene().rounds.all.lock().unwrap().values_mut().all(|r| r.spin(false, start).is_err())
        );
    }

    #[test]
    fn there_is_one_in_a_channel_at_a_time() {
        let s = scene();
        let new = || Round::ready_check(s.people[1], "Bob", &s.people.into(), s.start);
        assert!(s.rounds.start(s.channel, new()).is_err());
        assert!(s.rounds.start(Uuid::new_v4(), new()).is_ok());
        // An answer to an earlier one does not count for this one.
        assert!(s.rounds.answer((s.channel, Uuid::new_v4()), s.people[1], true).is_err());
    }
}
