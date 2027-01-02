//! The waiting list for a full team: who in a call plays this round, and who comes in next. It
//! only says so. Nobody is moved, muted or unmuted by it, and everyone joins by themselves. All
//! of it is in memory only. Whoever is away from the call for some time is taken off, and the
//! list goes with the last person on it, and with a restart.

use std::{
    collections::{HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// For everything but looking and what only concerns oneself.
const NEEDED: Permissions = Permissions::SEND_MESSAGES;
const SEATS: usize = 99;
const PEOPLE: usize = 100;
/// How long someone can be away from the call, so that a lost connection costs nobody their
/// place. After the last person left the call, this also ends the list.
const AWAY: Duration = Duration::from_secs(10 * 60);
const LOOK_EVERY: Duration = Duration::from_secs(10);
const NO_LIST: Error = Error::Conflict("There is no waiting list in this call.");
const NOT_ON_IT: Error = Error::Conflict("You are not on the waiting list.");

/// The lists of all calls, by channel.
pub struct WaitingLists {
    all: Mutex<HashMap<Uuid, List>>,
    news: broadcast::Sender<News>,
}

struct List {
    server_id: Uuid,
    /// Goes up with each change that people see.
    revision: u64,
    /// A new one after each step, so that two people who press at once do it once.
    step: Uuid,
    order: Order,
    /// How it was before the last step, without whoever left since and with whoever joined.
    before: Option<Order>,
    last_step: Option<Step>,
    /// Who is not in the call, and since when.
    away: Away,
}

type Away = HashMap<Uuid, Instant>;

#[derive(Clone)]
struct Order {
    /// The one that is played now.
    round: u32,
    seats: usize,
    /// How many change after each round.
    change: usize,
    /// Whoever came in first is first, and so has played longest in a row.
    playing: Vec<Player>,
    waiting: Vec<Waiter>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Player {
    user_id: Uuid,
    /// How many they have finished in a row.
    rounds: u32,
    /// They said that they are in. Until then, others can take the next one instead.
    answered: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Waiter {
    user_id: Uuid,
    /// Until they say that they are back. They keep their place.
    sits_out: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum What {
    RoundOver,
    /// The next one came in for someone who does not answer.
    Replaced,
    /// The size of the team, or how many change.
    Changed,
    TakenBack,
}

/// What someone pressed for everyone.
#[derive(Clone, Debug, PartialEq, Serialize)]
struct Step {
    kind: What,
    user_id: Uuid,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Shown {
    revision: u64,
    step: Uuid,
    round: u32,
    seats: usize,
    change: usize,
    playing: Vec<Player>,
    waiting: Vec<Waiter>,
    /// Who comes in when this round is over, as it stands now.
    next: Vec<Uuid>,
    last_step: Option<Step>,
    can_take_back: bool,
}

/// On its way to everyone who can see the channel.
#[derive(Clone)]
pub struct News {
    pub server_id: Uuid,
    pub channel_id: Uuid,
    /// `None` once it is over.
    pub list: Option<Arc<Shown>>,
    /// Who just came in, and has not said anything to it yet.
    turns: Arc<HashSet<Uuid>>,
}

impl News {
    pub fn is_turn_of(&self, user_id: Uuid) -> bool {
        self.turns.contains(&user_id)
    }
}

impl Order {
    fn new(seats: usize, change: usize) -> Self {
        Self { round: 1, seats, change, playing: Vec::new(), waiting: Vec::new() }
    }

    fn plays(&self, user_id: Uuid) -> bool {
        self.playing.iter().any(|player| player.user_id == user_id)
    }

    fn people(&self) -> impl Iterator<Item = Uuid> {
        let playing = self.playing.iter().map(|player| player.user_id);
        playing.chain(self.waiting.iter().map(|waiter| waiter.user_id))
    }

    fn has(&self, user_id: Uuid) -> bool {
        self.people().any(|id| id == user_id)
    }

    /// Who can come in now, the next one first.
    fn ready(&self, away: &Away) -> Vec<Uuid> {
        let is_ready = |waiter: &&Waiter| !waiter.sits_out && !away.contains_key(&waiter.user_id);
        self.waiting.iter().filter(is_ready).map(|waiter| waiter.user_id).collect()
    }

    /// Gives free seats to whoever is next.
    fn fill(&mut self, away: &Away) {
        let free = self.seats.saturating_sub(self.playing.len());
        for user_id in self.ready(away).into_iter().take(free) {
            self.waiting.retain(|waiter| waiter.user_id != user_id);
            self.playing.push(Player { user_id, rounds: 0, answered: false });
        }
    }

    fn join(&mut self, user_id: Uuid) {
        if !self.has(user_id) {
            self.waiting.push(Waiter { user_id, sits_out: false });
        }
    }

    fn leave(&mut self, user_id: Uuid) {
        self.playing.retain(|player| player.user_id != user_id);
        self.waiting.retain(|waiter| waiter.user_id != user_id);
    }

    /// Until they come back. Someone who plays now gets the first place in the line.
    fn sit_out(&mut self, user_id: Uuid) {
        if self.plays(user_id) {
            self.leave(user_id);
            self.waiting.insert(0, Waiter { user_id, sits_out: true });
        }
        self.set_sits_out(user_id, true);
    }

    fn come_back(&mut self, user_id: Uuid) {
        self.set_sits_out(user_id, false);
    }

    fn set_sits_out(&mut self, user_id: Uuid, sits_out: bool) {
        if let Some(waiter) = self.waiting.iter_mut().find(|waiter| waiter.user_id == user_id) {
            waiter.sits_out = sits_out;
        }
    }

    fn answer(&mut self, user_id: Uuid) {
        if let Some(player) = self.playing.iter_mut().find(|player| player.user_id == user_id) {
            player.answered = true;
        }
    }

    /// Sends out only as many as others can come in for.
    fn end_round(&mut self, away: &Away) {
        self.round = self.round.saturating_add(1);
        for player in &mut self.playing {
            player.rounds = player.rounds.saturating_add(1);
        }
        let free = self.seats.saturating_sub(self.playing.len());
        let leaving =
            self.ready(away).len().saturating_sub(free).min(self.change).min(self.playing.len());
        let out: Vec<Player> = self.playing.drain(..leaving).collect();
        // Before they join the line, or they could come right back in.
        self.fill(away);
        self.waiting.extend(out.iter().map(Waiter::from));
    }

    /// Who comes in when this round is over.
    fn next(&self, away: &Away) -> Vec<Uuid> {
        let mut then = self.clone();
        then.end_round(away);
        then.playing.iter().map(|player| player.user_id).filter(|id| !self.plays(*id)).collect()
    }

    /// Those who came in last wait again, before everyone else.
    fn resize(&mut self, seats: usize, change: usize) {
        (self.seats, self.change) = (seats, change);
        let extra = self.playing.split_off(seats.min(self.playing.len()));
        self.waiting.splice(..0, extra.iter().map(Waiter::from));
    }
}

impl From<&Player> for Waiter {
    fn from(player: &Player) -> Self {
        Self { user_id: player.user_id, sits_out: false }
    }
}

impl List {
    fn new(server_id: Uuid, order: Order) -> Self {
        Self {
            server_id,
            revision: 0,
            step: Uuid::new_v4(),
            order,
            before: None,
            last_step: None,
            away: HashMap::new(),
        }
    }

    fn shown(&self) -> Shown {
        Shown {
            revision: self.revision,
            step: self.step,
            round: self.order.round,
            seats: self.order.seats,
            change: self.order.change,
            playing: self.order.playing.clone(),
            waiting: self.order.waiting.clone(),
            next: self.order.next(&self.away),
            last_step: self.last_step.clone(),
            can_take_back: self.before.is_some(),
        }
    }

    /// For what people do for themselves. It also counts if the last step is taken back.
    fn each(&mut self, change: impl Fn(&mut Order)) {
        for order in [Some(&mut self.order), self.before.as_mut()].into_iter().flatten() {
            change(order);
            order.fill(&self.away);
        }
    }

    /// For someone who wants to play. If they come in at once, they know it.
    fn each_in(&mut self, user_id: Uuid, change: impl Fn(&mut Order)) {
        self.each(change);
        self.each(|order| order.answer(user_id));
    }

    fn require(&self, user_id: Uuid, step: Uuid) -> Result<()> {
        if !self.order.has(user_id) {
            return Err(Error::Forbidden("Only people on the waiting list can do that."));
        }
        if self.step != step {
            return Err(Error::Conflict("Someone else just pressed. Look at the list again."));
        }
        Ok(())
    }

    /// For what people do for everyone. Call `require` first.
    fn take_step(
        &mut self,
        kind: What,
        user_id: Uuid,
        change: impl FnOnce(&mut Order, &Away) -> Result<()>,
    ) -> Result<()> {
        let mut order = self.order.clone();
        change(&mut order, &self.away)?;
        order.fill(&self.away);
        self.before = Some(std::mem::replace(&mut self.order, order));
        self.last_step = Some(Step { kind, user_id });
        self.step = Uuid::new_v4();
        Ok(())
    }

    fn take_back(&mut self, user_id: Uuid) -> Result<()> {
        let before = self.before.take();
        self.order = before.ok_or(Error::Conflict("There is nothing to take back."))?;
        self.last_step = Some(Step { kind: What::TakenBack, user_id });
        self.step = Uuid::new_v4();
        Ok(())
    }

    fn leave(&mut self, user_id: Uuid) {
        self.away.remove(&user_id);
        self.each(|order| order.leave(user_id));
    }

    /// Notices who is in the call now.
    fn follow(&mut self, people: &HashSet<Uuid>, now: Instant) {
        for user_id in self.order.people() {
            if people.contains(&user_id) {
                self.away.remove(&user_id);
            } else {
                self.away.entry(user_id).or_insert(now);
            }
        }
        // For a free seat of someone who is back.
        self.each(|_| ());
    }

    fn take_off_old(&mut self, now: Instant) {
        let is_over = |since: &Instant| now.saturating_duration_since(*since) >= AWAY;
        let gone: Vec<Uuid> =
            self.away.iter().filter(|(_, since)| is_over(since)).map(|(id, _)| *id).collect();
        for user_id in gone {
            self.leave(user_id);
        }
    }
}

impl Default for WaitingLists {
    fn default() -> Self {
        Self { all: Mutex::default(), news: broadcast::Sender::new(256) }
    }
}

impl WaitingLists {
    pub fn subscribe(&self) -> broadcast::Receiver<News> {
        self.news.subscribe()
    }

    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, List>> {
        self.all.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Call this while the lists are locked, so that apps hear of changes in their order.
    fn tell(
        &self,
        channel_id: Uuid,
        server_id: Uuid,
        list: Option<Shown>,
        turns: HashSet<Uuid>,
    ) -> Option<Arc<Shown>> {
        let list = list.map(Arc::new);
        let news = News { server_id, channel_id, list: list.clone(), turns: Arc::new(turns) };
        // Fails only when nobody is connected.
        let _ = self.news.send(news);
        list
    }

    /// Changes a list, and tells everyone if they see a difference. Nothing may change if it
    /// fails.
    fn change(&self, channel_id: Uuid, change: impl FnOnce(&mut List) -> Result<()>) -> Result<()> {
        let mut all = self.lock();
        let list = all.get_mut(&channel_id).ok_or(NO_LIST)?;
        let was = list.shown();
        change(list)?;
        let now = list.shown();
        if was == now {
            return Ok(());
        }
        if list.order.people().next().is_none() {
            let server_id = list.server_id;
            all.remove(&channel_id);
            self.tell(channel_id, server_id, None, HashSet::new());
            return Ok(());
        }
        list.revision += 1;
        let played = |id: Uuid| was.playing.iter().any(|old| old.user_id == id);
        let turns = now.playing.iter().filter(|new| !new.answered && !played(new.user_id));
        let turns = turns.map(|new| new.user_id).collect();
        self.tell(channel_id, list.server_id, Some(list.shown()), turns);
        Ok(())
    }

    fn start(&self, channel_id: Uuid, list: List) -> Result<Option<Arc<Shown>>> {
        let mut all = self.lock();
        if all.contains_key(&channel_id) {
            return Err(Error::Conflict("This call has a waiting list already."));
        }
        let shown = self.tell(channel_id, list.server_id, Some(list.shown()), HashSet::new());
        all.insert(channel_id, list);
        Ok(shown)
    }

    /// Notices who is in this call now. Call this at each change of the call.
    pub fn follow(&self, channel_id: Uuid, people: &HashSet<Uuid>, now: Instant) {
        // Fails only when there is no list.
        let _ = self.change(channel_id, |list| {
            list.follow(people, now);
            Ok(())
        });
    }

    /// Takes off whoever has been away for too long. Asks again who is in each call, because
    /// `follow` can be told a moment too late.
    fn look(&self, people_in: impl Fn(Uuid) -> HashSet<Uuid>, now: Instant) {
        let channels: Vec<Uuid> = self.lock().keys().copied().collect();
        for channel_id in channels {
            let people = people_in(channel_id);
            // Fails only when the list has ended meanwhile.
            let _ = self.change(channel_id, |list| {
                list.follow(&people, now);
                list.take_off_old(now);
                Ok(())
            });
        }
    }

    /// Takes out everything about someone whose account was deleted.
    pub fn forget(&self, user_id: Uuid) {
        let channels: Vec<Uuid> = self.lock().keys().copied().collect();
        for channel_id in channels {
            // Fails only when the list has ended meanwhile.
            let _ = self.change(channel_id, |list| {
                list.leave(user_id);
                list.last_step.take_if(|step| step.user_id == user_id);
                Ok(())
            });
        }
    }
}

/// Takes off whoever is gone, for ever.
pub async fn watch(app: App) {
    let mut often = tokio::time::interval(LOOK_EVERY);
    loop {
        often.tick().await;
        app.waiting_lists.look(|channel_id| app.keys.people_in(channel_id), Instant::now());
    }
}

/// Fails unless the caller sees the channel and this device is in its call.
async fn enter(app: &App, caller: &Caller, channel_id: Uuid) -> Result<Access> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if !app.keys.is_in_call((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    Ok(access)
}

/// The same, for what everyone in the call notices.
async fn take_part(app: &App, caller: &Caller, channel_id: Uuid) -> Result<Access> {
    let access = enter(app, caller, channel_id).await?;
    access.require_in(channel_id, NEEDED)?;
    Ok(access)
}

/// Call this after putting someone on a list. They may have left, or deleted their account,
/// after we looked and before that, and then nothing else would take them off.
async fn settle(app: &App, channel_id: Uuid, user_id: Uuid) -> Result<()> {
    app.waiting_lists.follow(channel_id, &app.keys.people_in(channel_id), Instant::now());
    let is_there: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT FROM users WHERE id = $1 AND NOT being_deleted)")
            .bind(user_id)
            .fetch_one(&app.db)
            .await?;
    if !is_there {
        app.waiting_lists.forget(user_id);
    }
    Ok(())
}

/// `null` if there is none. For everyone who can see the channel, also from outside the call.
pub async fn get(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Option<Shown>>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    Ok(Json(app.waiting_lists.lock().get(&channel_id).map(List::shown)))
}

#[derive(Deserialize)]
pub struct Size {
    /// How many can play.
    seats: usize,
    /// How many change after each round.
    change: usize,
}

impl Size {
    fn check(&self) -> Result<()> {
        text::at_most("The number of players", self.seats, SEATS)?;
        if self.change == 0 || self.change > self.seats {
            return invalid("Between one person and the whole team can change after a round.");
        }
        Ok(())
    }
}

/// The caller is the first on it.
pub async fn start(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(size): Json<Size>,
) -> Result<(StatusCode, Json<Option<Arc<Shown>>>)> {
    let access = take_part(&app, &caller, channel_id).await?;
    size.check()?;
    app.limits.round(caller.user_id)?;
    let mut order = Order::new(size.seats, size.change);
    order.join(caller.user_id);
    order.fill(&Away::new());
    order.answer(caller.user_id);
    let shown = app.waiting_lists.start(channel_id, List::new(access.server_id, order))?;
    settle(&app, channel_id, caller.user_id).await?;
    Ok((StatusCode::CREATED, Json(shown)))
}

/// For everyone on it, and for whoever may move people, also from outside the call.
pub async fn end(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    let mut all = app.waiting_lists.lock();
    if let Some(list) = all.get(&channel_id) {
        if !list.order.has(caller.user_id) {
            access.require_in(channel_id, Permissions::MOVE_MEMBERS)?;
        }
        let server_id = list.server_id;
        all.remove(&channel_id);
        app.waiting_lists.tell(channel_id, server_id, None, HashSet::new());
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Changes nothing for someone who is on it.
pub async fn join(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    take_part(&app, &caller, channel_id).await?;
    app.limits.round_answer(caller.user_id)?;
    let user_id = caller.user_id;
    app.waiting_lists.change(channel_id, |list| {
        if !list.order.has(user_id) && list.order.people().count() >= PEOPLE {
            return Err(Error::Conflict("This list has 100 people, which is the most."));
        }
        list.each_in(user_id, |order| order.join(user_id));
        Ok(())
    })?;
    settle(&app, channel_id, user_id).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Nothing may stand in the way of that, so it asks for no permission.
pub async fn leave(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    // Fails only when there is no list.
    let _ = app.waiting_lists.change(channel_id, |list| {
        list.leave(caller.user_id);
        Ok(())
    });
    StatusCode::NO_CONTENT
}

pub async fn sit_out(app: State, caller: Caller, path: Path<Uuid>) -> Result<StatusCode> {
    let user_id = caller.user_id;
    for_oneself(&app, &caller, path.0, |list| list.each(|order| order.sit_out(user_id))).await
}

pub async fn come_back(app: State, caller: Caller, path: Path<Uuid>) -> Result<StatusCode> {
    let user_id = caller.user_id;
    for_oneself(&app, &caller, path.0, |list| {
        list.each_in(user_id, |order| order.come_back(user_id));
    })
    .await
}

/// Says that the caller plays this round.
pub async fn answer(app: State, caller: Caller, path: Path<Uuid>) -> Result<StatusCode> {
    let user_id = caller.user_id;
    for_oneself(&app, &caller, path.0, |list| list.each(|order| order.answer(user_id))).await
}

async fn for_oneself(
    app: &App,
    caller: &Caller,
    channel_id: Uuid,
    change: impl FnOnce(&mut List),
) -> Result<StatusCode> {
    enter(app, caller, channel_id).await?;
    app.limits.round_answer(caller.user_id)?;
    app.waiting_lists.change(channel_id, |list| {
        if !list.order.has(caller.user_id) {
            return Err(NOT_ON_IT);
        }
        change(list);
        Ok(())
    })?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Press {
    /// Of the list that the caller sees.
    step: Uuid,
}

/// For what one person does for everyone on the list.
async fn press(
    app: &App,
    caller: &Caller,
    channel_id: Uuid,
    step: Uuid,
    change: impl FnOnce(&mut List) -> Result<()>,
) -> Result<StatusCode> {
    take_part(app, caller, channel_id).await?;
    app.limits.round_answer(caller.user_id)?;
    app.waiting_lists.change(channel_id, |list| {
        list.require(caller.user_id, step)?;
        change(list)
    })?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn end_round(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(Press { step }): Json<Press>,
) -> Result<StatusCode> {
    press(&app, &caller, channel_id, step, |list| {
        list.take_step(What::RoundOver, caller.user_id, |order, away| {
            order.end_round(away);
            Ok(())
        })
    })
    .await
}

/// Brings in the next one for someone who does not answer, or who is not in the call any more.
/// That person gets the first place in the line, as if they sat out.
pub async fn replace(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
    Json(Press { step }): Json<Press>,
) -> Result<StatusCode> {
    press(&app, &caller, channel_id, step, |list| {
        if !list.order.plays(caller.user_id) {
            return Err(Error::Forbidden("Only people who play this round can do that."));
        }
        list.take_step(What::Replaced, caller.user_id, |order, away| {
            let Some(player) = order.playing.iter().find(|player| player.user_id == user_id) else {
                return Err(Error::Conflict("They don't play this round."));
            };
            if player.answered && !away.contains_key(&user_id) {
                return Err(Error::Conflict("They said that they are in."));
            }
            if order.ready(away).is_empty() {
                return Err(Error::Conflict("Nobody else can come in now."));
            }
            order.sit_out(user_id);
            Ok(())
        })
    })
    .await
}

#[derive(Deserialize)]
pub struct Resize {
    step: Uuid,
    #[serde(flatten)]
    size: Size,
}

pub async fn resize(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(Resize { step, size }): Json<Resize>,
) -> Result<StatusCode> {
    size.check()?;
    press(&app, &caller, channel_id, step, |list| {
        list.take_step(What::Changed, caller.user_id, |order, _| {
            order.resize(size.seats, size.change);
            Ok(())
        })
    })
    .await
}

pub async fn take_back(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(Press { step }): Json<Press>,
) -> Result<StatusCode> {
    press(&app, &caller, channel_id, step, |list| list.take_back(caller.user_id)).await
}

#[cfg(test)]
mod tests {
    use super::*;

    const HERE: Uuid = Uuid::from_u128(1_000);

    fn id(name: char) -> Uuid {
        Uuid::from_u128(name as u128)
    }

    /// People with one letter each, who joined in that order.
    fn order(seats: usize, change: usize, people: &str) -> Order {
        let mut order = Order::new(seats, change);
        for name in people.chars() {
            order.join(id(name));
            order.fill(&Away::new());
        }
        order
    }

    /// Who plays and who waits, such as "AB CD".
    fn names(order: &Order) -> String {
        let name = |id: Uuid| char::from_u32(id.as_u128() as u32).unwrap();
        let playing: String = order.playing.iter().map(|p| name(p.user_id)).collect();
        let waiting: String = order.waiting.iter().map(|w| name(w.user_id)).collect();
        format!("{playing} {waiting}")
    }

    fn rounds(order: &mut Order, count: usize) -> Vec<String> {
        let mut all = Vec::new();
        for _ in 0..count {
            order.end_round(&Away::new());
            all.push(names(order));
        }
        all
    }

    fn lists(order: Order) -> WaitingLists {
        let lists = WaitingLists::default();
        lists.lock().insert(HERE, List::new(Uuid::new_v4(), order));
        lists
    }

    #[test]
    fn whoever_played_longest_goes_to_the_end_of_the_line() {
        let mut seven = order(5, 1, "ABCDEFG");
        assert_eq!(names(&seven), "ABCDE FG");
        assert_eq!(rounds(&mut seven, 3), ["BCDEF GA", "CDEFG AB", "DEFGA BC"]);
        let played: Vec<u32> = seven.playing.iter().map(|p| p.rounds).collect();
        assert_eq!(played, [3, 3, 2, 1, 0]);
    }

    #[test]
    fn several_can_change_but_never_more_than_wait() {
        assert_eq!(rounds(&mut order(2, 2, "ABCDE"), 2), ["CD EAB", "EA BCD"]);
        // Nobody goes out for an empty seat.
        assert_eq!(rounds(&mut order(3, 3, "ABCD"), 2), ["BCD A", "CDA B"]);
        assert_eq!(rounds(&mut order(3, 1, "AB"), 1), ["AB "]);
    }

    #[test]
    fn a_free_seat_goes_to_the_next_one() {
        let mut four = order(2, 1, "ABCD");
        four.leave(id('A'));
        four.fill(&Away::new());
        assert_eq!(names(&four), "BC D");
        four.resize(3, 1);
        four.fill(&Away::new());
        assert_eq!(names(&four), "BCD ");
        // Those who came in last wait again, before the others.
        four.join(id('E'));
        four.resize(1, 1);
        assert_eq!(names(&four), "B CDE");
    }

    #[test]
    fn whoever_sits_out_keeps_their_place() {
        let none = Away::new();
        let mut four = order(1, 1, "ABCD");
        four.sit_out(id('B'));
        assert_eq!(four.next(&none), [id('C')]);
        assert_eq!(rounds(&mut four, 2), ["C BDA", "D BAC"]);
        four.come_back(id('B'));
        assert_eq!(rounds(&mut four, 1), ["B ACD"]);

        // Someone who plays makes way at once, and is next again.
        let mut four = order(1, 1, "ABCD");
        four.sit_out(id('A'));
        four.fill(&none);
        assert_eq!(names(&four), "B ACD");
        four.come_back(id('A'));
        assert_eq!(rounds(&mut four, 1), ["A CDB"]);

        // Also when nobody else is there to play.
        let mut one = order(1, 1, "A");
        one.sit_out(id('A'));
        one.fill(&none);
        assert_eq!(names(&one), " A");
        assert_eq!(rounds(&mut one, 1), [" A"]);
    }

    #[test]
    fn taking_back_keeps_what_people_did_for_themselves() {
        let mut list = List::new(HERE, order(2, 1, "ABCD"));
        let step = list.step;
        list.take_step(What::RoundOver, id('A'), |order, away| {
            order.end_round(away);
            Ok(())
        })
        .unwrap();
        assert_eq!(names(&list.order), "BC DA");
        assert!(list.require(id('B'), step).is_err());
        list.each(|order| order.join(id('E')));
        list.leave(id('B'));
        assert_eq!(names(&list.order), "CD AE");
        list.take_back(id('C')).unwrap();
        assert_eq!((names(&list.order).as_str(), list.order.round), ("AC DE", 1));
        assert!(list.take_back(id('C')).is_err());
    }

    #[test]
    fn whoever_is_away_keeps_their_place_for_ten_minutes() {
        let lists = lists(order(1, 1, "ABC"));
        let mut news = lists.subscribe();
        let start = Instant::now();
        let at = |minutes: u64| start + Duration::from_secs(minutes * 60);
        let people = |names: &str| names.chars().map(id).collect::<HashSet<_>>();
        let look = |names: &str, minutes| lists.look(|_| people(names), at(minutes));
        let now = || lists.lock().get(&HERE).map(|list| names(&list.order));
        let next = || lists.lock()[&HERE].shown().next;

        look("ABC", 0);
        assert!(news.try_recv().is_err());
        look("AC", 1);
        assert_eq!((now().unwrap().as_str(), next()), ("A BC", vec![id('C')]));
        // The time starts anew once they were back.
        look("ABC", 10);
        look("AC", 12);
        look("AC", 21);
        assert_eq!(now().unwrap(), "A BC");
        look("AC", 22);
        assert_eq!(now().unwrap(), "A C");

        // The list goes ten minutes after the last one left the call.
        look("C", 30);
        look("", 35);
        look("", 40);
        // Nobody comes in who is away.
        assert_eq!(now().unwrap(), " C");
        look("", 44);
        assert!(now().is_some());
        look("", 45);
        assert!(now().is_none());
        let mut last = None;
        while let Ok(news) = news.try_recv() {
            last = Some(news);
        }
        let last = last.unwrap();
        assert!(last.list.is_none() && last.turns.is_empty());
    }

    #[test]
    fn a_free_seat_waits_for_someone_who_is_back() {
        let lists = lists(order(1, 1, "AB"));
        let now = Instant::now();
        lists.follow(HERE, &[id('A')].into(), now);
        lists
            .change(HERE, |list| {
                list.leave(id('A'));
                Ok(())
            })
            .unwrap();
        assert_eq!(names(&lists.lock()[&HERE].order), " B");
        let mut news = lists.subscribe();
        lists.follow(HERE, &[id('B')].into(), now);
        assert_eq!(names(&lists.lock()[&HERE].order), "B ");
        assert!(news.try_recv().unwrap().is_turn_of(id('B')));
    }
}
