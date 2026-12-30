//! What a group that plays at a table needs in a call: dice that everyone sees, a game master
//! with rolls that only they see, and whose turn it is. This server rolls, so that nobody can
//! change their app to roll better. All of it is in memory only. It goes some time after
//! the last person left the call, and with a restart.

use std::{
    collections::{HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use time::OffsetDateTime;
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    dice::{Dice, Outcome},
    error::{Error, Result, invalid},
    extract::{Json, Path},
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// For taking part in anything but looking.
const NEEDED: Permissions = Permissions::SEND_MESSAGES;
/// How many open rolls are kept for people who come later, and how many hidden ones of each
/// person.
const ROLLS: usize = 50;
/// How long a game master and a whole call can be away, so that a lost connection ends nothing.
const MASTER_AWAY: Duration = Duration::from_secs(5 * 60);
const ALL_AWAY: Duration = Duration::from_secs(10 * 60);
const LOOK_EVERY: Duration = Duration::from_secs(10);
const TURNS: usize = 50;
const NAME_CHARS: usize = 64;
const MOST_INITIATIVE: i32 = 1_000;
const MOST_ROUNDS: u32 = 10_000;

/// The tables of all calls, by channel.
pub struct Tables {
    all: Mutex<HashMap<Uuid, Table>>,
    news: broadcast::Sender<News>,
}

#[derive(Debug, Default)]
struct Table {
    game_master: Option<Uuid>,
    /// Since when the game master has not been in the call.
    master_left: Option<Instant>,
    /// Since when nobody has been in the call.
    all_left: Option<Instant>,
    list: List,
    /// The oldest first. Hidden ones are only ever for the person who rolled them.
    rolls: Vec<Roll>,
}

/// Whose turn it is.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct List {
    /// Goes up with each change, so that nobody undoes a change that they have not seen.
    revision: u64,
    /// 0 until the first turn.
    round: u32,
    current: Option<Uuid>,
    turns: Vec<Turn>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Turn {
    /// Made up by the app.
    id: Uuid,
    /// Of a person, their character or a monster.
    name: String,
    /// Whoever plays it. They can end this turn.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    user_id: Option<Uuid>,
    /// Only shown. The order of the list is what counts.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    initiative: Option<i32>,
}

#[derive(Clone, Debug, Serialize)]
pub struct Roll {
    id: Uuid,
    user_id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    rolled_at: OffsetDateTime,
    #[serde(flatten)]
    outcome: Outcome,
    hidden: bool,
}

/// Everything but the rolls.
#[derive(Debug, Serialize)]
pub struct Shown {
    game_master: Option<Uuid>,
    #[serde(flatten)]
    list: List,
}

#[derive(Debug, Serialize)]
pub struct WithRolls {
    #[serde(flatten)]
    shown: Shown,
    rolls: Vec<Roll>,
}

/// On its way to the devices in one call.
#[derive(Clone, Debug)]
pub struct News {
    pub channel_id: Uuid,
    /// Set if it is only for this person.
    pub only: Option<Uuid>,
    pub change: Arc<Change>,
}

#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Change {
    DiceRolled {
        channel_id: Uuid,
        roll: Roll,
    },
    /// Replaces what was sent before.
    TableChanged {
        channel_id: Uuid,
        #[serde(flatten)]
        table: Shown,
    },
}

impl News {
    /// Whether this device is told, given that it is in the call.
    pub fn is_for(&self, user_id: Uuid) -> bool {
        self.only.is_none_or(|only| only == user_id)
    }
}

impl Table {
    fn shown(&self) -> Shown {
        Shown { game_master: self.game_master, list: self.list.clone() }
    }

    fn seen_by(&self, user_id: Uuid) -> WithRolls {
        let seen = |roll: &&Roll| !roll.hidden || roll.user_id == user_id;
        WithRolls { shown: self.shown(), rolls: self.rolls.iter().filter(seen).cloned().collect() }
    }

    /// Open and hidden ones are counted apart, or a missing old roll would tell the others
    /// that there was a hidden one.
    fn add(&mut self, roll: Roll) {
        let is_alike = |other: &Roll| {
            other.hidden == roll.hidden && (!roll.hidden || other.user_id == roll.user_id)
        };
        if self.rolls.iter().filter(|other| is_alike(other)).count() >= ROLLS
            && let Some(oldest) = self.rolls.iter().position(is_alike)
        {
            self.rolls.remove(oldest);
        }
        self.rolls.push(roll);
    }

    /// The hidden rolls go too, because nobody else may ever see them.
    fn end_master(&mut self) {
        self.game_master = None;
        self.master_left = None;
        self.rolls.retain(|roll| !roll.hidden);
    }

    /// Takes out everything about someone. Answers whether the others see a difference in more
    /// than the rolls.
    fn forget(&mut self, user_id: Uuid) -> bool {
        self.rolls.retain(|roll| roll.user_id != user_id);
        let was_master = self.game_master == Some(user_id);
        if was_master {
            self.end_master();
        }
        self.list.forget(user_id) || was_master
    }
}

impl List {
    /// Fails if someone changed the list after the caller last saw it.
    fn require(&self, revision: u64) -> Result<()> {
        if self.revision == revision {
            return Ok(());
        }
        Err(Error::Conflict("Someone else just changed the turns. Look at them again."))
    }

    fn place(&self) -> Option<usize> {
        self.turns.iter().position(|turn| Some(turn.id) == self.current)
    }

    /// Goes to the next turn that `counts`, and to the next round after the last one.
    fn go_on(&mut self, counts: impl Fn(&Turn) -> bool) {
        let from = self.place().map_or(0, |at| at + 1);
        let next = self.turns[from..].iter().find(|turn| counts(turn)).map(|turn| turn.id);
        if next.is_some() {
            self.round = self.round.max(1);
            self.current = next;
            return;
        }
        self.current = self.turns.iter().find(|turn| counts(turn)).map(|turn| turn.id);
        if self.current.is_some() {
            self.round = (self.round + 1).min(MOST_ROUNDS);
        }
    }

    fn forget(&mut self, user_id: Uuid) -> bool {
        let stays = |turn: &Turn| turn.user_id != Some(user_id);
        if self.turns.iter().all(stays) {
            return false;
        }
        if self.place().is_some_and(|at| !stays(&self.turns[at])) {
            self.go_on(stays);
        }
        self.turns.retain(stays);
        self.revision += 1;
        true
    }
}

impl Default for Tables {
    fn default() -> Self {
        Self { all: Mutex::default(), news: broadcast::Sender::new(256) }
    }
}

impl Tables {
    pub fn subscribe(&self) -> broadcast::Receiver<News> {
        self.news.subscribe()
    }

    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Table>> {
        self.all.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn seen_by(&self, user_id: Uuid, channel_id: Uuid) -> WithRolls {
        match self.lock().get(&channel_id) {
            Some(table) => table.seen_by(user_id),
            None => Table::default().seen_by(user_id),
        }
    }

    /// Call this while the tables are locked, so that apps hear of changes in their order.
    fn tell(&self, channel_id: Uuid, only: Option<Uuid>, change: Change) {
        // Fails only when nobody is connected.
        let _ = self.news.send(News { channel_id, only, change: Arc::new(change) });
    }

    fn tell_table(&self, channel_id: Uuid, table: &Table) {
        self.tell(channel_id, None, Change::TableChanged { channel_id, table: table.shown() });
    }

    /// Changes a table and tells everyone in the call. Nothing may change if it fails.
    fn change(
        &self,
        channel_id: Uuid,
        change: impl FnOnce(&mut Table) -> Result<()>,
    ) -> Result<List> {
        let mut all = self.lock();
        let existed = all.contains_key(&channel_id);
        let mut table = all.remove(&channel_id).unwrap_or_default();
        let done = change(&mut table);
        if done.is_ok() {
            self.tell_table(channel_id, &table);
        }
        let list = table.list.clone();
        if existed || done.is_ok() {
            all.insert(channel_id, table);
        }
        done.map(|()| list)
    }

    /// Notices who is in this call now. Call this at each change of the call.
    pub fn follow(&self, channel_id: Uuid, people: &HashSet<Uuid>, now: Instant) {
        if let Some(table) = self.lock().get_mut(&channel_id) {
            let away =
                |is_away: bool, since: Option<Instant>| is_away.then(|| since.unwrap_or(now));
            table.all_left = away(people.is_empty(), table.all_left);
            let is_away = table.game_master.is_some_and(|master| !people.contains(&master));
            table.master_left = away(is_away, table.master_left);
        }
    }

    /// Ends what has been left alone for too long. Asks again who is in each call: `follow` can
    /// be told a moment too late, and an older answer would then keep a table for good.
    fn look(&self, people_in: impl Fn(Uuid) -> HashSet<Uuid>, now: Instant) {
        let channels: Vec<Uuid> = self.lock().keys().copied().collect();
        for channel_id in channels {
            self.follow(channel_id, &people_in(channel_id), now);
        }
        self.end_old(now);
    }

    fn end_old(&self, now: Instant) {
        let is_over = |since: Option<Instant>, limit: Duration| {
            since.is_some_and(|since| now.saturating_duration_since(since) >= limit)
        };
        let mut all = self.lock();
        all.retain(|_, table| !is_over(table.all_left, ALL_AWAY));
        for (channel_id, table) in all.iter_mut() {
            if is_over(table.master_left, MASTER_AWAY) {
                table.end_master();
                self.tell_table(*channel_id, table);
            }
        }
    }

    /// Takes out everything about someone whose account was deleted.
    pub fn forget(&self, user_id: Uuid) {
        for (channel_id, table) in self.lock().iter_mut() {
            if table.forget(user_id) {
                self.tell_table(*channel_id, table);
            }
        }
    }
}

/// Ends what has been left alone, for ever.
pub async fn watch(app: App) {
    let mut often = tokio::time::interval(LOOK_EVERY);
    loop {
        often.tick().await;
        app.tables.look(|channel_id| app.keys.people_in(channel_id), Instant::now());
    }
}

/// Fails unless the caller's device is in this channel's call.
async fn enter(app: &App, caller: &Caller, channel_id: Uuid) -> Result<Access> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if !app.keys.is_in_call((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    Ok(access)
}

/// Call this after each change that names these people. They may have left, or deleted their
/// account, after we looked and before the change, and then nothing else would take them out.
async fn settle(app: &App, channel_id: Uuid, people: &[Uuid]) -> Result<()> {
    app.tables.follow(channel_id, &app.keys.people_in(channel_id), Instant::now());
    let left: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM users WHERE id = ANY($1) AND NOT being_deleted")
            .bind(people)
            .fetch_all(&app.db)
            .await?;
    for gone in people.iter().filter(|id| !left.contains(id)) {
        app.tables.forget(*gone);
    }
    Ok(())
}

pub async fn get(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<WithRolls>> {
    enter(&app, &caller, channel_id).await?;
    Ok(Json(app.tables.seen_by(caller.user_id, channel_id)))
}

#[derive(Deserialize)]
pub struct Ask {
    dice: String,
    /// Only for the game master.
    #[serde(default)]
    hidden: bool,
}

pub async fn roll(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(ask): Json<Ask>,
) -> Result<(StatusCode, Json<Roll>)> {
    enter(&app, &caller, channel_id).await?.require_in(channel_id, NEEDED)?;
    app.limits.dice(caller.user_id)?;
    let dice = Dice::read(&ask.dice)?;
    let roll = Roll {
        id: Uuid::new_v4(),
        user_id: caller.user_id,
        rolled_at: OffsetDateTime::now_utc(),
        outcome: dice.roll(),
        hidden: ask.hidden,
    };
    {
        let mut all = app.tables.lock();
        let master = all.get(&channel_id).and_then(|table| table.game_master);
        if roll.hidden && master != Some(caller.user_id) {
            return Err(Error::Forbidden("Only the game master can hide a roll."));
        }
        all.entry(channel_id).or_default().add(roll.clone());
        let only = roll.hidden.then_some(caller.user_id);
        app.tables.tell(channel_id, only, Change::DiceRolled { channel_id, roll: roll.clone() });
    }
    settle(&app, channel_id, &[caller.user_id]).await?;
    Ok((StatusCode::CREATED, Json(roll)))
}

pub async fn become_master(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    enter(&app, &caller, channel_id).await?.require_in(channel_id, NEEDED)?;
    app.limits.table_change(caller.user_id)?;
    app.tables.change(channel_id, |table| {
        if table.game_master.is_some_and(|master| master != caller.user_id) {
            return Err(Error::Conflict("Someone else is the game master."));
        }
        table.game_master = Some(caller.user_id);
        table.master_left = None;
        Ok(())
    })?;
    settle(&app, channel_id, &[caller.user_id]).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// For the game master, on any device, and for whoever may move people.
pub async fn end_master(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    let mut all = app.tables.lock();
    if let Some(table) = all.get_mut(&channel_id)
        && let Some(master) = table.game_master
    {
        if master != caller.user_id {
            access.require_in(channel_id, Permissions::MOVE_MEMBERS)?;
        }
        table.end_master();
        app.tables.tell_table(channel_id, table);
    }
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Set {
    /// Of the list that this one changes.
    revision: u64,
    turns: Vec<Turn>,
    #[serde(default)]
    current: Option<Uuid>,
    #[serde(default)]
    round: u32,
}

impl Set {
    fn check(&mut self) -> Result<()> {
        text::at_most("The number of turns", self.turns.len(), TURNS)?;
        text::at_most("The round", self.round, MOST_ROUNDS)?;
        let mut ids = HashSet::new();
        for turn in &mut self.turns {
            turn.name = text::name("The name", &turn.name, NAME_CHARS)?;
            if !ids.insert(turn.id) {
                return invalid("Two turns have the same id.");
            }
            if turn.initiative.is_some_and(|i| i.unsigned_abs() > MOST_INITIATIVE.unsigned_abs()) {
                return invalid(format!("Initiative goes up to {MOST_INITIATIVE}."));
            }
        }
        if self.current.is_some_and(|id| !ids.contains(&id)) {
            return invalid("The current turn is not in the list.");
        }
        Ok(())
    }
}

/// Replaces the list. Without a game master, everyone in the call keeps it together.
pub async fn set_turns(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(mut set): Json<Set>,
) -> Result<Json<List>> {
    enter(&app, &caller, channel_id).await?.require_in(channel_id, NEEDED)?;
    app.limits.table_change(caller.user_id)?;
    set.check()?;
    let players: Vec<Uuid> = set.turns.iter().filter_map(|turn| turn.user_id).collect();
    let here = app.keys.people_in(channel_id);
    let list = app.tables.change(channel_id, |table| {
        if table.game_master.is_some_and(|master| master != caller.user_id) {
            return Err(Error::Forbidden("The game master keeps the turns."));
        }
        table.list.require(set.revision)?;
        // Those who were on it before may have lost their connection.
        let is_known = |id: &Uuid| table.list.turns.iter().any(|turn| turn.user_id == Some(*id));
        if !players.iter().all(|id| here.contains(id) || is_known(id)) {
            return invalid("Someone on the list is not in the call.");
        }
        let revision = set.revision + 1;
        let Set { round, current, turns, .. } = set;
        table.list = List { revision, round, current, turns };
        Ok(())
    })?;
    settle(&app, channel_id, &players).await?;
    Ok(Json(list))
}

#[derive(Deserialize)]
pub struct Next {
    /// Of the list that the caller sees, so that two people who press at once move on once.
    revision: u64,
}

/// For the game master and whoever's turn it is, or for everyone without a game master.
pub async fn next_turn(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(next): Json<Next>,
) -> Result<Json<List>> {
    let access = enter(&app, &caller, channel_id).await?;
    app.limits.table_change(caller.user_id)?;
    let list = app.tables.change(channel_id, |table| {
        let list = &mut table.list;
        let is_their_turn =
            list.place().is_some_and(|at| list.turns[at].user_id == Some(caller.user_id));
        if !is_their_turn {
            access.require_in(channel_id, NEEDED)?;
            if table.game_master.is_some_and(|master| master != caller.user_id) {
                return Err(Error::Forbidden("It is not your turn."));
            }
        }
        list.require(next.revision)?;
        if list.turns.is_empty() {
            return Err(Error::Conflict("Nobody is on the list of turns."));
        }
        list.go_on(|_| true);
        list.revision += 1;
        Ok(())
    })?;
    settle(&app, channel_id, &[]).await?;
    Ok(Json(list))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn roll(user_id: Uuid, total: i32, hidden: bool) -> Roll {
        let (dice, what_for, rolled) = ("1d6".to_owned(), String::new(), Vec::new());
        let outcome = Outcome { dice, what_for, rolled, total };
        let rolled_at = OffsetDateTime::UNIX_EPOCH;
        Roll { id: Uuid::new_v4(), user_id, rolled_at, outcome, hidden }
    }

    fn totals(table: &Table, user_id: Uuid) -> Vec<i32> {
        table.seen_by(user_id).rolls.iter().map(|roll| roll.outcome.total).collect()
    }

    #[test]
    fn hidden_rolls_never_push_out_open_ones() {
        let (ann, bob) = (Uuid::new_v4(), Uuid::new_v4());
        let mut table = Table::default();
        table.add(roll(bob, 0, false));
        for n in 1..=60 {
            table.add(roll(ann, n, true));
        }
        assert_eq!(totals(&table, bob), [0]);
        assert_eq!(totals(&table, ann), [&[0][..], &(11..=60).collect::<Vec<_>>()].concat());
        for n in 1..=60 {
            table.add(roll(bob, 100 + n, false));
        }
        assert_eq!(totals(&table, bob), (111..=160).collect::<Vec<_>>());
        assert_eq!(totals(&table, ann).len(), 100);
        table.forget(ann);
        assert_eq!(table.rolls.len(), 50);
    }

    #[test]
    fn the_part_and_the_table_outlast_a_lost_connection() {
        let (here, ann, bob) = (Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4());
        let tables = Tables::default();
        let start = Instant::now();
        let at = |minutes: u64| start + Duration::from_secs(minutes * 60);
        let master = || tables.lock().get(&here).map(|table| table.game_master);
        let rolls = || tables.lock()[&here].rolls.len();
        let mut table = Table { game_master: Some(ann), ..Table::default() };
        table.add(roll(ann, 1, true));
        table.add(roll(ann, 2, false));
        tables.lock().insert(here, table);

        // Back in time.
        tables.follow(here, &[bob].into(), at(0));
        tables.follow(here, &[bob].into(), at(3));
        tables.end_old(at(4));
        assert_eq!((master(), rolls()), (Some(Some(ann)), 2));
        tables.follow(here, &[ann, bob].into(), at(4));
        tables.end_old(at(60));
        assert_eq!(master(), Some(Some(ann)));

        // Too late, counted from when they left.
        tables.follow(here, &[bob].into(), at(100));
        tables.follow(here, &[bob].into(), at(103));
        tables.end_old(at(105));
        assert_eq!((master(), rolls()), (Some(None), 1));

        tables.follow(here, &HashSet::new(), at(200));
        tables.end_old(at(209));
        assert!(master().is_some());
        tables.follow(here, &[bob].into(), at(209));
        tables.end_old(at(300));
        assert!(master().is_some());
        tables.follow(here, &HashSet::new(), at(300));
        tables.end_old(at(310));
        assert!(master().is_none());
    }

    #[test]
    fn a_table_that_missed_the_end_of_the_call_goes_too() {
        let (here, busy, ann) = (Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4());
        let tables = Tables::default();
        for channel_id in [here, busy] {
            tables.lock().insert(channel_id, Table::default());
        }
        let start = Instant::now();
        let people = |channel_id| if channel_id == busy { [ann].into() } else { HashSet::new() };
        for minutes in [0, 5, 10] {
            tables.look(people, start + Duration::from_secs(minutes * 60));
        }
        assert_eq!(tables.lock().keys().collect::<Vec<_>>(), [&busy]);
    }

    #[test]
    fn a_turn_of_someone_who_is_forgotten_goes_to_the_next() {
        let (ann, bob) = (Uuid::new_v4(), Uuid::new_v4());
        let turn = |user_id| Turn {
            id: Uuid::new_v4(),
            name: "x".into(),
            user_id: Some(user_id),
            initiative: None,
        };
        let turns = vec![turn(bob), turn(ann), turn(ann)];
        let list = |at: usize| List {
            revision: 5,
            round: 2,
            current: Some(turns[at].id),
            turns: turns.clone(),
        };
        // Everyone after Bob goes, so the next round starts.
        let mut now = list(1);
        assert!(now.forget(ann));
        assert_eq!((now.current, now.round, now.revision), (Some(turns[0].id), 3, 6));
        assert!(!now.forget(ann));
        let mut now = list(0);
        now.forget(ann);
        assert_eq!((now.current, now.round), (Some(turns[0].id), 2));
        now.forget(bob);
        assert_eq!((now.current, now.turns.len()), (None, 0));
    }
}
