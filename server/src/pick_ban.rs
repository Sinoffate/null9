//! Pick and ban: two teams take turns to ban and pick names, such as those of maps. It is a kind
//! of round. Knows nothing of calls or connections.

use std::{
    collections::{HashMap, HashSet},
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    error::{Error, Result, invalid},
    text,
};

/// How long apps show the coin. Nobody can choose before.
const COIN: Duration = Duration::from_secs(5);
/// How long the time stops for someone who is gone. After that, a teammate can take over.
const WAIT: Duration = Duration::from_secs(60);
const NAMES: std::ops::RangeInclusive<usize> = 2..=200;
const LONGEST_NAME: usize = 60;
const STEP_SECONDS: std::ops::RangeInclusive<u64> = 10..=300;
const NOT_YOURS: Error = Error::Forbidden("You don't decide for a team.");
const DONE: Error = Error::Conflict("Everything is chosen already.");

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Move {
    Ban,
    Pick,
}

/// The coin settles which team is which.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum Side {
    Begins,
    Follows,
}

#[derive(Clone, Debug, Deserialize)]
pub struct NewStep {
    what: Move,
    team: Side,
}

#[derive(Debug, Deserialize)]
pub struct NewTeam {
    people: Vec<Uuid>,
    decides: Uuid,
}

#[derive(Debug, Deserialize)]
pub struct New {
    names: Vec<String>,
    teams: [NewTeam; 2],
    order: Vec<NewStep>,
    /// Whether the one name that is left after the last step is played too.
    has_last: bool,
    step_seconds: u64,
}

#[derive(Clone, Debug)]
struct Team {
    people: Vec<Uuid>,
    decides: Uuid,
    /// Since when whoever decides is not in the call.
    gone: Option<Instant>,
}

/// Names and teams are meant by their place in the lists.
#[derive(Clone, Debug, Serialize)]
struct Step {
    what: Move,
    team: usize,
    name: Option<usize>,
    /// `None` with a name if the time was up, and chance decided.
    by: Option<Uuid>,
}

#[derive(Clone, Debug)]
pub struct PickBan {
    names: Vec<String>,
    teams: [Team; 2],
    steps: Vec<Step>,
    has_last: bool,
    step_time: Duration,
    /// The step that is next. Once all are done, their number.
    current: usize,
    starts_at: Instant,
    ends_at: Instant,
    /// Since when the time stands still.
    stopped: Option<Instant>,
    /// For how long it already stood still in this step.
    waited: Duration,
    looks_at: Option<usize>,
}

/// As one person may see it.
#[derive(Debug, Serialize)]
pub struct Shown {
    names: Vec<String>,
    teams: [ShownTeam; 2],
    steps: Vec<Step>,
    has_last: bool,
    /// The name that was left, once every step is done.
    last: Option<usize>,
    /// `None` once every step is done.
    current: Option<usize>,
    step_seconds: u64,
    /// Until the coin has landed.
    starts_in: u64,
    /// For how many seconds the time still stands still at most, if it does.
    waits: Option<u64>,
    /// The name that is chosen, but not settled. Only for the team whose turn it is.
    looks_at: Option<usize>,
}

#[derive(Debug, Serialize)]
struct ShownTeam {
    people: Vec<Uuid>,
    decides: Uuid,
    /// While whoever decides is gone, the seconds until a teammate can take over.
    free_in: Option<u64>,
}

/// Which team begins.
pub fn toss_coin() -> usize {
    rand::random_range(0..2)
}

impl New {
    fn check(&self, here: &HashMap<Uuid, bool>) -> Result<()> {
        if !NAMES.contains(&self.names.len()) {
            return invalid("It takes 2 to 200 names.");
        }
        if !STEP_SECONDS.contains(&self.step_seconds) {
            return invalid("A step takes 10 to 300 seconds.");
        }
        if self.order.first().is_none_or(|step| step.team != Side::Begins) {
            return invalid("The order must start with the team that begins.");
        }
        let left = self.names.len().checked_sub(self.order.len());
        let Some(left) = left else { return invalid("There are fewer names than steps.") };
        if self.has_last && left != 1 {
            return invalid("The order must leave exactly one name for the end.");
        }
        if !self.has_last && self.order.iter().all(|step| step.what == Move::Ban) {
            return invalid("Nothing is picked in this order.");
        }
        let mut seen = HashSet::new();
        for team in &self.teams {
            if !team.people.contains(&team.decides) {
                return invalid("Whoever decides must be in the team.");
            }
            if !team.people.iter().all(|person| seen.insert(*person)) {
                return invalid("Someone is in the teams twice.");
            }
        }
        if !seen.iter().all(|person| here.contains_key(person)) {
            return Err(Error::Conflict("Someone in the teams has left the call."));
        }
        if !self.teams.iter().all(|team| here[&team.decides]) {
            return Err(Error::Conflict("Whoever decides must be allowed to write here."));
        }
        Ok(())
    }
}

impl PickBan {
    /// `here` is everyone in the call, and whether they may play. `begins` is the team that the
    /// coin chose.
    pub fn start(
        new: New,
        here: &HashMap<Uuid, bool>,
        begins: usize,
        now: Instant,
    ) -> Result<Self> {
        new.check(here)?;
        let names = new
            .names
            .iter()
            .map(|name| text::name("A name", name, LONGEST_NAME))
            .collect::<Result<Vec<_>>>()?;
        let mut seen = HashSet::new();
        if !names.iter().all(|name| seen.insert(name.to_lowercase())) {
            return Err(Error::Conflict("A name is there twice."));
        }
        let steps = new.order.iter().map(|step| {
            let team = if step.team == Side::Begins { begins } else { 1 - begins };
            Step { what: step.what, team, name: None, by: None }
        });
        let step_time = Duration::from_secs(new.step_seconds);
        Ok(Self {
            names,
            steps: steps.collect(),
            teams: new.teams.map(|t| Team { people: t.people, decides: t.decides, gone: None }),
            has_last: new.has_last,
            step_time,
            current: 0,
            starts_at: now + COIN,
            ends_at: now + COIN + step_time,
            stopped: None,
            waited: Duration::ZERO,
            looks_at: None,
        })
    }

    pub fn is_done(&self) -> bool {
        self.current == self.steps.len()
    }

    /// Settles a name for good. `step` is the one that the person had in front of them.
    pub fn choose(&mut self, who: Uuid, step: usize, name: usize, now: Instant) -> Result<()> {
        self.require_turn(who, step, now)?;
        self.require_left(name)?;
        self.settle(name, Some(who), now);
        Ok(())
    }

    /// Shows the own team what someone is about to choose. Answers whether that changed anything.
    pub fn look(
        &mut self,
        who: Uuid,
        step: usize,
        name: Option<usize>,
        now: Instant,
    ) -> Result<bool> {
        self.require_turn(who, step, now)?;
        if let Some(name) = name {
            self.require_left(name)?;
        }
        Ok(std::mem::replace(&mut self.looks_at, name) != name)
    }

    /// Takes over from whoever decided for this person's team, and was gone for too long.
    pub fn decide(&mut self, who: Uuid, now: Instant) -> Result<()> {
        if self.is_done() {
            return Err(DONE);
        }
        let Some(team) = self.teams.iter().position(|team| team.people.contains(&who)) else {
            return Err(Error::Forbidden("You are not in one of the teams."));
        };
        if !self.teams[team].gone.is_some_and(|gone| now >= gone + WAIT) {
            return Err(Error::Conflict("Someone else still decides for your team."));
        }
        // Before they take over, so that they get the full time.
        self.mind_whoever_is_gone(now);
        self.teams[team].decides = who;
        self.teams[team].gone = None;
        Ok(())
    }

    /// Notices who is in the call now, and whether the time is up. Answers whether that changed
    /// anything.
    pub fn follow(&mut self, here: &HashSet<Uuid>, now: Instant) -> bool {
        if self.is_done() {
            return false;
        }
        let mut changed = false;
        for team in &mut self.teams {
            let is_gone = !here.contains(&team.decides);
            if is_gone != team.gone.is_some() {
                team.gone = is_gone.then_some(now);
                changed = true;
            }
        }
        if self.is_time_up(now) {
            let left: Vec<usize> = self.left().collect();
            self.settle(left[rand::random_range(0..left.len())], None, now);
            return true;
        }
        self.mind_whoever_is_gone(now) || changed
    }

    /// What is left of the time for this step.
    pub fn seconds_left(&self, now: Instant) -> u64 {
        if self.is_done() {
            return 0;
        }
        let left = self.ends_at.saturating_duration_since(self.stopped.unwrap_or(now));
        left.min(self.step_time).as_secs()
    }

    pub fn seen_by(&self, user_id: Uuid, now: Instant) -> Shown {
        let current = (!self.is_done()).then_some(self.current);
        let until = |then: Instant| then.saturating_duration_since(now).as_secs();
        let is_their_turn =
            current.is_some_and(|step| self.team_of(step).people.contains(&user_id));
        Shown {
            names: self.names.clone(),
            teams: self.teams.each_ref().map(|team| ShownTeam {
                people: team.people.clone(),
                decides: team.decides,
                free_in: team.gone.map(|gone| until(gone + WAIT)),
            }),
            steps: self.steps.clone(),
            has_last: self.has_last,
            last: self.left().next().filter(|_| self.has_last && self.is_done()),
            current,
            step_seconds: self.step_time.as_secs(),
            starts_in: until(self.starts_at),
            waits: self.goes_on_at().map(until),
            looks_at: self.looks_at.filter(|_| is_their_turn),
        }
    }

    fn team_of(&self, step: usize) -> &Team {
        &self.teams[self.steps[step].team]
    }

    /// The names that nobody banned or picked.
    fn left(&self) -> impl Iterator<Item = usize> {
        let gone: HashSet<usize> = self.steps.iter().filter_map(|step| step.name).collect();
        (0..self.names.len()).filter(move |name| !gone.contains(name))
    }

    fn is_time_up(&self, now: Instant) -> bool {
        self.stopped.is_none() && now >= self.ends_at
    }

    fn require_turn(&self, who: Uuid, step: usize, now: Instant) -> Result<()> {
        if !self.teams.iter().any(|team| team.decides == who) {
            return Err(NOT_YOURS);
        }
        if self.is_done() {
            return Err(DONE);
        }
        if now < self.starts_at {
            return Err(Error::Conflict("The first turn has not started yet."));
        }
        if step != self.current || self.team_of(step).decides != who {
            return Err(Error::Conflict("It is not your turn."));
        }
        // The server is about to choose, and tells everyone then.
        if self.is_time_up(now) {
            return Err(Error::Conflict("The time was up."));
        }
        Ok(())
    }

    fn require_left(&self, name: usize) -> Result<()> {
        if name >= self.names.len() {
            return invalid("There is no such name.");
        }
        if self.steps.iter().any(|step| step.name == Some(name)) {
            return Err(Error::Conflict("That is gone already. Choose another one."));
        }
        Ok(())
    }

    fn settle(&mut self, name: usize, by: Option<Uuid>, now: Instant) {
        let step = &mut self.steps[self.current];
        (step.name, step.by) = (Some(name), by);
        self.current += 1;
        self.ends_at = now + self.step_time;
        (self.stopped, self.waited, self.looks_at) = (None, Duration::ZERO, None);
        self.mind_whoever_is_gone(now);
    }

    /// When the time goes on at the latest, if it stands still.
    fn goes_on_at(&self) -> Option<Instant> {
        let most = self.stopped? + (WAIT - self.waited);
        let gone = self.team_of(self.current).gone;
        Some(gone.map_or(most, |gone| most.min(gone + WAIT)))
    }

    /// Stops the time or lets it go on. Answers whether it did.
    fn mind_whoever_is_gone(&mut self, now: Instant) -> bool {
        if self.is_done() || now < self.starts_at {
            return false;
        }
        match (self.goes_on_at(), self.team_of(self.current).gone) {
            (None, Some(gone)) if self.waited < WAIT && now < gone + WAIT => {
                self.stopped = Some(now);
            }
            // The minute is over, and whoever decides now gets the full time.
            (Some(goes_on_at), Some(_)) if now >= goes_on_at => {
                self.stopped = None;
                self.waited = WAIT;
                self.ends_at = now + self.step_time;
            }
            (Some(_), None) => {
                let stood = self.stopped.take().map_or(Duration::ZERO, |then| now - then);
                self.waited = (self.waited + stood).min(WAIT);
                self.ends_at += stood;
            }
            _ => return false,
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Scene {
        game: PickBan,
        start: Instant,
        /// Who decides first, by team, and one more person in each team.
        people: [[Uuid; 2]; 2],
    }

    fn step(what: Move, team: Side) -> NewStep {
        NewStep { what, team }
    }

    /// Ban, pick, and the last one, of three names. The first team has the first turn.
    fn new(people: [[Uuid; 2]; 2]) -> New {
        New {
            names: ["Harbor", "Mall", "Works"].map(String::from).into(),
            teams: people.map(|team| NewTeam { people: team.into(), decides: team[0] }),
            order: vec![step(Move::Ban, Side::Begins), step(Move::Pick, Side::Follows)],
            has_last: true,
            step_seconds: 30,
        }
    }

    fn people() -> [[Uuid; 2]; 2] {
        [(); 2].map(|()| [(); 2].map(|()| Uuid::new_v4()))
    }

    /// Everyone is in the call, and may play.
    fn all_of(people: [[Uuid; 2]; 2]) -> HashMap<Uuid, bool> {
        people.into_iter().flatten().map(|person| (person, true)).collect()
    }

    fn scene() -> Scene {
        let (people, start) = (people(), Instant::now());
        let here = all_of(people);
        Scene { game: PickBan::start(new(people), &here, 0, start).unwrap(), start, people }
    }

    impl Scene {
        fn at(&self, second: u64) -> Instant {
            self.start + Duration::from_secs(second)
        }

        /// Everyone but `gone` is in the call.
        fn follow(&mut self, gone: &[Uuid], second: u64) -> bool {
            let here = self.people.iter().flatten().filter(|p| !gone.contains(p)).copied();
            let (here, now) = (here.collect(), self.at(second));
            self.game.follow(&here, now)
        }

        fn choose(&mut self, who: Uuid, (step, name): (usize, usize), second: u64) -> Result<()> {
            let now = self.at(second);
            self.game.choose(who, step, name, now)
        }

        fn look(&mut self, who: Uuid, name: Option<usize>, second: u64) -> Result<bool> {
            let now = self.at(second);
            self.game.look(who, 0, name, now)
        }

        fn see(&self, second: u64) -> Shown {
            self.game.seen_by(self.people[0][0], self.at(second))
        }

        fn left(&self, second: u64) -> u64 {
            self.game.seconds_left(self.at(second))
        }

        /// The names that are banned or picked, by step.
        fn names(&self) -> Vec<Option<usize>> {
            self.see(0).steps.iter().map(|step| step.name).collect()
        }
    }

    fn is_conflict<T>(result: Result<T>) -> bool {
        matches!(result, Err(Error::Conflict(_)))
    }

    #[test]
    fn the_two_teams_take_turns_until_one_name_is_left() {
        let mut s = scene();
        let [[ann, _], [bob, _]] = s.people;
        assert_eq!((s.see(0).current, s.see(0).starts_in, s.left(0)), (Some(0), 5, 30));
        s.choose(ann, (0, 1), 6).unwrap();
        assert_eq!((s.see(6).current, s.see(6).starts_in, s.left(6)), (Some(1), 0, 30));
        assert!(!s.game.is_done());
        s.choose(bob, (1, 2), 20).unwrap();
        assert!(s.game.is_done());
        let end = s.see(20);
        assert_eq!((end.current, end.last, s.left(20)), (None, Some(0), 0));
        assert_eq!(s.names(), [Some(1), Some(2)]);
        let by: Vec<_> = end.steps.iter().map(|step| (step.what, step.team, step.by)).collect();
        assert_eq!(by, [(Move::Ban, 0, Some(ann)), (Move::Pick, 1, Some(bob))]);
        assert!(is_conflict(s.choose(ann, (1, 0), 21)));
        assert!(!s.follow(&[ann], 100));
    }

    #[test]
    fn it_refuses_what_is_out_of_turn_or_gone() {
        let mut s = scene();
        let [[ann, tess], [bob, _]] = s.people;
        assert!(is_conflict(s.choose(ann, (0, 1), 4)), "the coin still turns");
        assert!(is_conflict(s.choose(bob, (0, 1), 5)));
        assert!(matches!(s.choose(tess, (0, 1), 5), Err(Error::Forbidden(_))));
        assert!(matches!(s.choose(Uuid::new_v4(), (0, 1), 5), Err(Error::Forbidden(_))));
        assert!(matches!(s.choose(ann, (0, 3), 5), Err(Error::Invalid(_))));
        s.choose(ann, (0, 1), 5).unwrap();
        assert!(is_conflict(s.choose(ann, (0, 2), 6)), "pressed twice");
        assert!(is_conflict(s.choose(bob, (0, 2), 6)), "meant for the step before");
        assert!(is_conflict(s.choose(bob, (1, 1), 6)), "banned already");
        assert!(is_conflict(s.choose(bob, (1, 2), 35)), "too late");
        assert_eq!(s.names(), [Some(1), None]);
    }

    #[test]
    fn when_the_time_is_up_chance_decides() {
        let mut seen = HashSet::new();
        for _ in 0..200 {
            let mut s = scene();
            assert!(!s.follow(&[], 34));
            assert!(s.follow(&[], 35));
            let first = s.see(35).steps[0].clone();
            assert_eq!(first.by, None);
            assert_eq!((s.see(35).current, s.left(35)), (Some(1), 30));
            assert!(s.follow(&[], 65));
            assert!(s.game.is_done());
            assert_ne!(s.names()[0], s.names()[1]);
            seen.insert((s.names(), s.see(65).last));
        }
        assert_eq!(seen.len(), 6, "every order of three names comes up");
    }

    #[test]
    fn only_the_own_team_sees_what_is_looked_at() {
        let mut s = scene();
        let [[ann, tess], [bob, orrin]] = s.people;
        let seen = |s: &Scene, who| s.game.seen_by(who, s.start).looks_at;
        assert!(s.look(ann, Some(2), 6).unwrap());
        assert!(!s.look(ann, Some(2), 6).unwrap());
        assert_eq!([ann, tess].map(|who| seen(&s, who)), [Some(2); 2]);
        assert_eq!([bob, orrin, Uuid::new_v4()].map(|who| seen(&s, who)), [None; 3]);
        assert!(is_conflict(s.look(bob, Some(1), 6)));
        assert!(matches!(s.look(tess, Some(1), 6), Err(Error::Forbidden(_))));
        assert!(matches!(s.look(ann, Some(3), 6), Err(Error::Invalid(_))));
        assert!(s.look(ann, None, 6).unwrap());
        assert_eq!(seen(&s, tess), None);
        // The other team never learns of it, not even afterwards.
        s.look(ann, Some(2), 7).unwrap();
        s.choose(ann, (0, 1), 8).unwrap();
        assert_eq!([ann, bob].map(|who| seen(&s, who)), [None; 2]);
    }

    #[test]
    fn the_time_stops_while_whoever_decides_is_gone() {
        let mut s = scene();
        let [[ann, tess], [bob, _]] = s.people;
        assert!(s.follow(&[ann], 15));
        assert!(!s.follow(&[ann], 45));
        assert_eq!((s.left(45), s.see(45).waits), (20, Some(30)));
        assert_eq!(s.see(45).teams[0].free_in, Some(30));
        assert!(is_conflict(s.game.decide(tess, s.at(45))), "too early");
        assert!(s.follow(&[], 50));
        assert_eq!((s.left(50), s.see(50).waits, s.see(50).teams[0].free_in), (20, None, None));
        // Going again only gets what is left of the minute, so nobody can hold it up for ever.
        s.follow(&[ann], 55);
        assert_eq!(s.see(55).waits, Some(25));
        assert!(s.follow(&[ann], 80));
        assert_eq!((s.left(80), s.see(80).waits), (30, None), "the step starts over");
        s.follow(&[], 85);
        s.follow(&[ann], 90);
        assert_eq!((s.left(90), s.see(90).waits), (20, None));
        // The other team being incomplete stops nothing.
        s.follow(&[], 91);
        s.follow(&[bob], 92);
        assert_eq!((s.left(92), s.see(92).waits), (18, None));
        assert!(s.follow(&[bob], 110));
        assert_eq!(s.see(110).current, Some(1));
        assert_eq!(s.see(110).waits, Some(42), "gone since 92");
    }

    #[test]
    fn after_a_minute_a_teammate_can_decide() {
        let mut s = scene();
        let [[ann, tess], [bob, orrin]] = s.people;
        assert!(is_conflict(s.game.decide(tess, s.at(10))), "Ann is there");
        s.follow(&[ann], 10);
        // Just before the server's next look at the clock.
        for other in [bob, orrin, Uuid::new_v4()] {
            assert!(s.game.decide(other, s.at(70)).is_err());
        }
        s.game.decide(tess, s.at(70)).unwrap();
        s.follow(&[ann], 70);
        assert_eq!((s.see(70).teams[0].decides, s.see(70).waits), (tess, None));
        assert_eq!(s.left(70), 30);
        s.follow(&[], 71);
        assert!(matches!(s.choose(ann, (0, 0), 71), Err(Error::Forbidden(_))));
        s.choose(tess, (0, 0), 71).unwrap();
    }

    #[test]
    fn the_coin_changes_only_who_begins() {
        let people = people();
        let here = all_of(people);
        let game = PickBan::start(new(people), &here, 1, Instant::now()).unwrap();
        let seen = game.seen_by(people[0][0], Instant::now());
        assert_eq!(seen.steps.iter().map(|step| step.team).collect::<Vec<_>>(), [1, 0]);
        assert_eq!(seen.teams[0].people, people[0]);
        let toss = || (0..10_000).filter(|_| toss_coin() == 0).count();
        // This far off happens less than once in a billion runs.
        assert!((4_650..5_350).contains(&toss()));
    }

    #[test]
    fn without_a_last_one_names_can_be_left_over() {
        let people = people();
        let here = all_of(people);
        let start = Instant::now();
        let new =
            New { order: vec![step(Move::Pick, Side::Begins)], has_last: false, ..new(people) };
        let mut game = PickBan::start(new, &here, 0, start).unwrap();
        game.choose(people[0][0], 0, 0, start + COIN).unwrap();
        assert!(game.is_done());
        assert_eq!(game.seen_by(people[0][0], start).last, None);
    }

    #[test]
    fn it_checks_what_it_is_given() {
        type Change<'a> = &'a dyn Fn(&mut New);
        let all = people();
        let here = all_of(all);
        let start = |change: Change<'_>| {
            let mut new = new(all);
            change(&mut new);
            PickBan::start(new, &here, 0, Instant::now())
        };
        assert!(start(&|_| ()).is_ok());
        let bad: [(&str, Change<'_>); 14] = [
            ("one name", &|n| n.names.truncate(1)),
            ("the same name twice", &|n| n.names[1] = "harbor ".into()),
            ("an empty name", &|n| n.names[1] = " ".into()),
            ("a long name", &|n| n.names[1] = "x".repeat(61)),
            ("two names left at the end", &|n| n.names.push("More".into())),
            ("too few names", &|n| {
                n.names.truncate(2);
            }),
            ("no steps", &|n| n.order.clear()),
            ("more steps than names", &|n| {
                n.has_last = false;
                n.order = vec![step(Move::Pick, Side::Begins); 4];
            }),
            ("nothing to play", &|n| {
                n.has_last = false;
                n.order = vec![step(Move::Ban, Side::Begins)];
            }),
            ("the wrong team first", &|n| n.order[0].team = Side::Follows),
            ("no time", &|n| n.step_seconds = 9),
            ("too much time", &|n| n.step_seconds = 301),
            ("someone in both teams", &|n| n.teams[0].people.push(all[1][0])),
            ("someone else decides", &|n| n.teams[0].decides = all[1][0]),
        ];
        for (about, change) in bad {
            assert!(start(change).is_err(), "{about}");
        }
        assert!(is_conflict(start(&|n| n.teams[1].people.push(Uuid::new_v4()))));
        // Only whoever decides has to be allowed to play.
        let with_quiet = |person| {
            let mut here = here.clone();
            here.insert(person, false);
            PickBan::start(new(all), &here, 0, Instant::now())
        };
        assert!(is_conflict(with_quiet(all[1][0])));
        assert!(with_quiet(all[1][1]).is_ok());
        let many = |n: &mut New, count: usize| {
            n.names = (0..count).map(|name| name.to_string()).collect();
            n.has_last = false;
        };
        assert!(start(&|n| many(n, 200)).is_ok());
        assert!(start(&|n| many(n, 201)).is_err());
    }
}
