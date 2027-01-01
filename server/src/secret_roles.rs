//! Secret roles, for games such as Werewolf. It is a kind of round. The server deals the roles,
//! collects what people pick at night and mutes everyone who plays meanwhile. It doesn't know
//! the rules of any game.
//!
//! Nothing here is `Debug`, so that no role can end up in a log.

use std::{
    collections::{BTreeMap, HashSet},
    time::{Duration, Instant},
};

use rand::seq::SliceRandom;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    error::{Error, Result, invalid},
    text,
};

const MOST_ROLES: usize = 10;
/// More people than a call can hold.
const MOST_PLAYERS: usize = 100;
const NAME_CHARS: usize = 30;

const NIGHT: Duration = Duration::from_secs(5 * 60);
/// How long the app of whoever leads can be gone before a night ends, and before the game does.
const NIGHT_WITHOUT_LEADER: Duration = Duration::from_secs(30);
const GAME_WITHOUT_LEADER: Duration = Duration::from_secs(60);
const WITHOUT_A_MOVE: Duration = Duration::from_secs(10 * 60);

const NOT_A_PLAYER: Error = Error::Conflict("They are not in the game.");
const NOT_DEALT: Error = Error::Conflict("The roles are not dealt yet.");
const DEALT: Error = Error::Conflict("The roles are dealt already.");

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct NewGame {
    roles: Vec<NewRole>,
    /// What everyone else is, so that the numbers always fit.
    others: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NewRole {
    name: String,
    count: usize,
    #[serde(default)]
    know_each_other: bool,
    #[serde(default)]
    picks: bool,
}

#[derive(Clone)]
struct Role {
    name: String,
    /// `None` for the last one, which everyone else gets.
    count: Option<usize>,
    know_each_other: bool,
    picks: bool,
}

/// Checked, and with the role of everyone else at the end.
#[derive(Clone)]
pub struct Roles(Vec<Role>);

impl NewGame {
    pub fn check(self) -> Result<Roles> {
        if !(1..=MOST_ROLES).contains(&self.roles.len()) {
            return invalid(format!("A game needs 1 to {MOST_ROLES} roles besides the last."));
        }
        let mut names = HashSet::new();
        let mut read = |name: &str| {
            let name = text::name("The name of a role", name, NAME_CHARS)?;
            if !names.insert(name.to_lowercase()) {
                return invalid("Two roles have the same name.");
            }
            Ok(name)
        };
        let mut roles = Vec::new();
        let mut people = 0_usize;
        for new in self.roles {
            people = people.saturating_add(new.count);
            if new.count == 0 || people >= MOST_PLAYERS {
                return invalid("Each role needs someone, and a game has fewer than 100 people.");
            }
            roles.push(Role {
                name: read(&new.name)?,
                count: Some(new.count),
                know_each_other: new.know_each_other,
                picks: new.picks,
            });
        }
        let name = read(&self.others)?;
        roles.push(Role { name, count: None, know_each_other: false, picks: false });
        Ok(Roles(roles))
    }
}

impl Roles {
    /// How many have to join: one for each role, and at least one for the last.
    fn needed(&self) -> usize {
        self.0.iter().map(|role| role.count.unwrap_or(1)).sum()
    }
}

#[derive(Clone)]
pub struct SecretRoles {
    leader: Uuid,
    /// Since when no app of whoever leads is connected in the call.
    leader_gone: Option<Instant>,
    roles: Roles,
    phase: Phase,
    /// Everyone in the game, and whether they are out of it. They get muted all the same.
    players: BTreeMap<Uuid, bool>,
    /// The role of everyone who got one, by its place. Also of those who left the game.
    dealt: BTreeMap<Uuid, usize>,
    /// What was picked in this night, or in the last.
    picked: BTreeMap<Uuid, Uuid>,
    /// How many nights have begun.
    nights: u32,
    night_ended: Option<NightEnded>,
}

#[derive(Clone, Copy)]
enum Phase {
    /// Whoever wants to can join.
    Asking {
        last_move: Instant,
    },
    Day,
    Night {
        began: Instant,
    },
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "snake_case")]
enum NightEnded {
    ByLeader,
    TimeUp,
    LeaderGone,
}

/// Why a game is over, besides someone ending it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum End {
    /// Nobody who asked for people went on.
    TimeUp,
    LeaderGone,
    /// Everyone who played has left.
    Empty,
}

/// A game as one person may see it.
#[derive(Serialize)]
pub struct Shown {
    phase: &'static str,
    roles: Vec<ShownRole>,
    /// How many have to join before the roles can be dealt.
    needed: usize,
    people: Vec<Player>,
    night: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    night_seconds_left: Option<u64>,
    /// How the last night ended.
    #[serde(skip_serializing_if = "Option::is_none")]
    night_ended: Option<NightEnded>,
    /// How long the game still waits for whoever leads, if they are gone.
    #[serde(skip_serializing_if = "Option::is_none")]
    kept_seconds: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    you: Option<You>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    picked: Vec<Pick>,
    #[serde(skip_serializing_if = "Option::is_none")]
    all_roles: Option<Vec<HasRole>>,
}

#[derive(Serialize)]
struct ShownRole {
    name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    count: Option<usize>,
    /// These two are only for whoever leads. They would tell the others who may be busy at night.
    #[serde(skip_serializing_if = "Option::is_none")]
    know_each_other: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    picks: Option<bool>,
}

#[derive(Serialize)]
struct Player {
    user_id: Uuid,
    is_out: bool,
}

#[derive(Serialize)]
struct You {
    /// Its place in `roles`.
    role: usize,
    /// The others with this role, if they know each other.
    know: Vec<Uuid>,
    picks: bool,
}

#[derive(Serialize)]
struct Pick {
    by: Uuid,
    user_id: Uuid,
}

#[derive(Serialize)]
struct HasRole {
    user_id: Uuid,
    role: usize,
}

impl SecretRoles {
    pub fn new(leader: Uuid, roles: Roles, now: Instant) -> Self {
        Self {
            leader,
            leader_gone: None,
            roles,
            phase: Phase::Asking { last_move: now },
            players: BTreeMap::new(),
            dealt: BTreeMap::new(),
            picked: BTreeMap::new(),
            nights: 0,
            night_ended: None,
        }
    }

    pub fn change_roles(&mut self, by: Uuid, roles: Roles, now: Instant) -> Result<bool> {
        self.require_leader(by)?;
        let Phase::Asking { last_move } = &mut self.phase else { return Err(DEALT) };
        *last_move = now;
        self.roles = roles;
        Ok(true)
    }

    pub fn join(&mut self, user_id: Uuid, now: Instant) -> Result<bool> {
        if user_id == self.leader {
            return Err(Error::Conflict("Whoever leads the game doesn't play."));
        }
        if self.players.contains_key(&user_id) {
            return Ok(false);
        }
        let Phase::Asking { last_move } = &mut self.phase else {
            return Err(Error::Conflict("The game has begun. You can join the next one."));
        };
        *last_move = now;
        self.players.insert(user_id, false);
        Ok(true)
    }

    /// Always works, because this is how someone ends the game's mute. Answers whether they were
    /// in the game.
    pub fn leave(&mut self, user_id: Uuid, now: Instant) -> bool {
        if self.players.remove(&user_id).is_none() {
            return false;
        }
        self.forget_picks(user_id);
        if let Phase::Asking { last_move } = &mut self.phase {
            *last_move = now;
        }
        true
    }

    pub fn take_out(&mut self, by: Uuid, user_id: Uuid, now: Instant) -> Result<bool> {
        self.require_leader(by)?;
        Ok(self.leave(user_id, now))
    }

    pub fn deal(&mut self, by: Uuid) -> Result<bool> {
        self.require_leader(by)?;
        if !matches!(self.phase, Phase::Asking { .. }) {
            return Err(DEALT);
        }
        if self.players.len() < self.roles.needed() {
            return Err(Error::Conflict("More people have to join first."));
        }
        let last = self.roles.0.len() - 1;
        let counted = self.roles.0.iter().enumerate();
        let mut deck: Vec<usize> =
            counted.flat_map(|(at, role)| vec![at; role.count.unwrap_or(0)]).collect();
        deck.resize(self.players.len(), last);
        deck.shuffle(&mut rand::rng());
        self.dealt = self.players.keys().copied().zip(deck).collect();
        self.phase = Phase::Day;
        Ok(true)
    }

    pub fn start_night(&mut self, by: Uuid, now: Instant) -> Result<bool> {
        self.require_leader(by)?;
        match self.phase {
            Phase::Asking { .. } => return Err(NOT_DEALT),
            Phase::Night { .. } => return Err(Error::Conflict("It is night already.")),
            Phase::Day => {}
        }
        self.phase = Phase::Night { began: now };
        self.nights += 1;
        self.night_ended = None;
        self.picked.clear();
        Ok(true)
    }

    pub fn end_night(&mut self, by: Uuid) -> Result<bool> {
        self.require_leader(by)?;
        if !matches!(self.phase, Phase::Night { .. }) {
            return Err(Error::Conflict("The night is over already."));
        }
        self.phase = Phase::Day;
        self.night_ended = Some(NightEnded::ByLeader);
        Ok(true)
    }

    /// Someone who is out stays in the game, and picks nothing.
    pub fn set_out(&mut self, by: Uuid, user_id: Uuid, out: bool) -> Result<bool> {
        self.require_leader(by)?;
        if matches!(self.phase, Phase::Asking { .. }) {
            return Err(NOT_DEALT);
        }
        let is_out = self.players.get_mut(&user_id).ok_or(NOT_A_PLAYER)?;
        if *is_out == out {
            return Ok(false);
        }
        *is_out = out;
        if out {
            self.forget_picks(user_id);
        }
        Ok(true)
    }

    /// Answers who has to be told, if anything is different. Nobody else may even learn that
    /// someone picked.
    pub fn pick(
        &mut self,
        user_id: Uuid,
        picked: Uuid,
        now: Instant,
    ) -> Result<Option<HashSet<Uuid>>> {
        let role = match self.role_in_game(user_id) {
            Some(role) if self.may_pick(user_id) => role,
            Some(_) => return Err(Error::Forbidden("You have nothing to pick.")),
            None => return Err(Error::Conflict("You are not in the game.")),
        };
        if !self.is_night(now) {
            return Err(Error::Conflict("The night is over."));
        }
        match self.players.get(&picked) {
            None => return Err(NOT_A_PLAYER),
            Some(true) => return Err(Error::Conflict("They are out of the game.")),
            Some(false) => {}
        }
        if self.picked.insert(user_id, picked) == Some(picked) {
            return Ok(None);
        }
        let group = self.known_by(user_id, role);
        Ok(Some(group.into_iter().chain([user_id, self.leader]).collect()))
    }

    /// Takes out whoever is no longer in the call. Answers whether that changed anything.
    pub fn follow(&mut self, here: &HashSet<Uuid>, now: Instant) -> bool {
        let gone: Vec<Uuid> =
            self.players.keys().filter(|user| !here.contains(user)).copied().collect();
        for user in &gone {
            self.leave(*user, now);
        }
        !gone.is_empty()
    }

    /// Looks whether the app of whoever leads is there, and ends a night whose time is up. Call
    /// this every second or so. Answers whether that changed anything.
    pub fn notice(&mut self, connected: &HashSet<Uuid>, now: Instant) -> bool {
        let was_gone = self.leader_gone.is_some();
        self.leader_gone = match connected.contains(&self.leader) {
            true => None,
            false => self.leader_gone.or(Some(now)),
        };
        let ended = self.night_over(now);
        if ended.is_some() {
            self.phase = Phase::Day;
            self.night_ended = ended;
        }
        ended.is_some() || was_gone != self.leader_gone.is_some()
    }

    /// Whether the game takes away this person's right to send sound at this moment. It asks the
    /// clock itself, so that no mute can outlast its night.
    pub fn mutes(&self, user_id: Uuid, now: Instant) -> bool {
        self.players.contains_key(&user_id) && self.is_night(now)
    }

    fn is_night(&self, now: Instant) -> bool {
        matches!(self.phase, Phase::Night { .. }) && self.night_over(now).is_none()
    }

    fn night_over(&self, now: Instant) -> Option<NightEnded> {
        let Phase::Night { began } = self.phase else { return None };
        if self.leader_gone.is_some_and(|gone| now >= gone + NIGHT_WITHOUT_LEADER) {
            Some(NightEnded::LeaderGone)
        } else {
            (now >= began + NIGHT).then_some(NightEnded::TimeUp)
        }
    }

    /// When it ends if nothing happens. By day, that never comes closer while whoever leads is there.
    pub fn ends_at(&self, now: Instant) -> Instant {
        let without_a_move = match self.phase {
            Phase::Asking { last_move } => last_move + WITHOUT_A_MOVE,
            Phase::Day | Phase::Night { .. } => now + WITHOUT_A_MOVE,
        };
        match self.leader_gone {
            Some(gone) => without_a_move.min(gone + GAME_WITHOUT_LEADER),
            None => without_a_move,
        }
    }

    pub fn end(&self, now: Instant) -> Option<End> {
        if self.players.is_empty() && !matches!(self.phase, Phase::Asking { .. }) {
            Some(End::Empty)
        } else if self.leader_gone.is_some_and(|gone| now >= gone + GAME_WITHOUT_LEADER) {
            Some(End::LeaderGone)
        } else {
            (now >= self.ends_at(now)).then_some(End::TimeUp)
        }
    }

    /// The only way out, so that nobody is sent more than they may see. Once the game is over,
    /// everyone who played sees all roles.
    pub fn show(&self, user_id: Uuid, now: Instant, is_over: bool) -> Shown {
        let is_leader = user_id == self.leader;
        let left = |at: Instant| at.saturating_duration_since(now).as_secs();
        let (phase, night_seconds_left) = match self.phase {
            Phase::Asking { .. } => ("asking", None),
            Phase::Day => ("day", None),
            Phase::Night { began } => ("night", Some(left(began + NIGHT))),
        };
        let own = self.role_in_game(user_id);
        let know = own.map(|role| self.known_by(user_id, role)).unwrap_or_default();
        let sees_pick = |by: &Uuid| is_leader || *by == user_id || know.contains(by);
        let picked = self.picked.iter().filter(|(by, _)| sees_pick(by));
        let sees_all = is_leader || is_over && self.dealt.contains_key(&user_id);
        let role = |role: &Role| ShownRole {
            name: role.name.clone(),
            count: role.count,
            know_each_other: is_leader.then_some(role.know_each_other),
            picks: is_leader.then_some(role.picks),
        };
        let player =
            |(user_id, is_out): (&Uuid, &bool)| Player { user_id: *user_id, is_out: *is_out };
        let has_role =
            |(user_id, role): (&Uuid, &usize)| HasRole { user_id: *user_id, role: *role };
        Shown {
            phase,
            roles: self.roles.0.iter().map(role).collect(),
            needed: self.roles.needed(),
            people: self.players.iter().map(player).collect(),
            night: self.nights,
            night_seconds_left,
            night_ended: self.night_ended,
            kept_seconds: self.leader_gone.map(|gone| left(gone + GAME_WITHOUT_LEADER)),
            picked: picked.map(|(by, user_id)| Pick { by: *by, user_id: *user_id }).collect(),
            you: own.map(|role| You { role, picks: self.may_pick(user_id), know: know.clone() }),
            all_roles: (sees_all && !self.dealt.is_empty())
                .then(|| self.dealt.iter().map(has_role).collect()),
        }
    }

    /// `None` for whoever leads, those who don't play and those who left the game.
    fn role_in_game(&self, user_id: Uuid) -> Option<usize> {
        self.players.get(&user_id).and_then(|_| self.dealt.get(&user_id)).copied()
    }

    fn may_pick(&self, user_id: Uuid) -> bool {
        self.players.get(&user_id) == Some(&false)
            && self.role_in_game(user_id).is_some_and(|role| self.roles.0[role].picks)
    }

    /// The others in the game with the same role, if they know each other.
    fn known_by(&self, user_id: Uuid, role: usize) -> Vec<Uuid> {
        if !self.roles.0[role].know_each_other {
            return Vec::new();
        }
        let others = self.players.keys().filter(|other| **other != user_id);
        others.filter(|other| self.dealt.get(other) == Some(&role)).copied().collect()
    }

    /// For someone who can't pick or be picked any more.
    fn forget_picks(&mut self, user_id: Uuid) {
        self.picked.retain(|by, picked| *by != user_id && *picked != user_id);
    }

    fn require_leader(&self, user_id: Uuid) -> Result<()> {
        if user_id != self.leader {
            return Err(Error::Forbidden("Only whoever leads the game can do that."));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
