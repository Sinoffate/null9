//! The rules of a quiz with a buzzer: one person asks questions aloud, and whoever presses first
//! may answer. Knows nothing of calls or connections.

use std::{
    cmp::Reverse,
    collections::{HashMap, HashSet},
    time::Instant,
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    error::{Error, Result, invalid},
    quiz::{KEPT, MOST_QUESTIONS, QUESTION_CHARS},
    text,
};

const MOST_TEAMS: usize = 10;
/// For one right answer.
const MOST_WORTH: i32 = 100;
/// Also below zero, for hosts who take points away.
const MOST_POINTS: i32 = 9_999;

#[derive(Deserialize)]
pub struct New {
    /// How many there will be. The questions themselves stay with whoever asks.
    questions: Option<usize>,
    /// Without any, everyone plays alone.
    #[serde(default)]
    teams: Vec<Vec<Uuid>>,
}

/// What whoever asks says about an answer.
#[derive(Deserialize)]
pub struct Verdict {
    question: usize,
    /// Who answered. They may have left just now, and someone else was first.
    user_id: Uuid,
    right: bool,
    #[serde(default = "one")]
    points: i32,
}

/// Not `Debug`, so that no question can end up in a log.
#[derive(Clone)]
pub struct BuzzerQuiz {
    asks: Uuid,
    /// Since when whoever asks is not in the call.
    gone: Option<Instant>,
    questions: Option<usize>,
    /// The question it is at, counted from 1.
    number: usize,
    /// Only if whoever asks showed it to everyone.
    question: Option<String>,
    state: State,
    /// Who was wrong last, at this question.
    wrong: Option<Uuid>,
    /// Who can't press before the next question.
    waits: HashSet<Uuid>,
    /// Empty if everyone plays alone.
    teams: Vec<Team>,
    /// Of those who play alone.
    points: HashMap<Uuid, i32>,
    is_finished: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(tag = "buzzers", rename_all = "snake_case")]
enum State {
    /// Nobody can press yet.
    Closed,
    Open,
    /// Someone pressed first, and answers.
    Pressed {
        first: Uuid,
    },
    /// They were right. It goes on with the next question.
    Right {
        first: Uuid,
        worth: i32,
    },
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Team {
    people: Vec<Uuid>,
    points: i32,
}

#[derive(Debug, PartialEq, Serialize)]
struct Points {
    user_id: Uuid,
    points: i32,
}

/// Everyone in the call may see all of it.
#[derive(Serialize)]
pub struct Shown {
    #[serde(skip_serializing_if = "Option::is_none")]
    kept_seconds: Option<u64>,
    number: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    questions: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    question: Option<String>,
    #[serde(flatten)]
    state: State,
    #[serde(skip_serializing_if = "Option::is_none")]
    wrong: Option<Uuid>,
    waits: Vec<Uuid>,
    teams: Vec<Team>,
    /// Of those who play alone and have got any. The most come first.
    points: Vec<Points>,
}

fn one() -> i32 {
    1
}

const OVER: Error = Error::Conflict("This quiz is over.");
const ANOTHER: Error = Error::Conflict("It is at another question by now.");
const NO_TEAM: Error = Error::Forbidden("You are not in one of the teams.");

impl BuzzerQuiz {
    /// `here` is everyone in the call.
    pub fn start(asks: Uuid, new: New, here: &HashSet<Uuid>) -> Result<Self> {
        let New { questions, teams } = new;
        if questions.is_some_and(|questions| !(1..=MOST_QUESTIONS).contains(&questions)) {
            return invalid(format!("A quiz has 1 to {MOST_QUESTIONS} questions."));
        }
        if !teams.is_empty() && !(2..=MOST_TEAMS).contains(&teams.len()) {
            return invalid(format!("It takes 2 to {MOST_TEAMS} teams."));
        }
        if teams.iter().any(Vec::is_empty) {
            return invalid("Each team needs someone.");
        }
        let mut seen = HashSet::from([asks]);
        if !teams.iter().flatten().all(|person| seen.insert(*person)) {
            return invalid("Each person can be in one team, and whoever asks in none.");
        }
        if !teams.iter().flatten().all(|person| here.contains(person)) {
            return Err(Error::Conflict("Someone in the teams has left the call."));
        }
        Ok(Self {
            asks,
            gone: None,
            questions,
            number: 1,
            question: None,
            state: State::Closed,
            wrong: None,
            waits: HashSet::new(),
            teams: teams.into_iter().map(|people| Team { people, points: 0 }).collect(),
            points: HashMap::new(),
            is_finished: false,
        })
    }

    /// Answers whether anything is different. Of two presses, the first one to get here counts,
    /// whatever the apps say about their time.
    pub fn press(&mut self, user_id: Uuid, question: usize, now: Instant) -> Result<bool> {
        if user_id == self.asks {
            return Err(Error::Forbidden("You ask the questions."));
        }
        if !self.teams.is_empty() && self.team_of(user_id).is_none() {
            return Err(NO_TEAM);
        }
        self.require_at(question, now)?;
        if self.waits.contains(&user_id) {
            return Err(Error::Conflict("You can press again at the next question."));
        }
        match self.state {
            State::Open => {
                self.state = State::Pressed { first: user_id };
                Ok(true)
            }
            State::Closed => Err(Error::Conflict("The buzzers are not open yet.")),
            // Sent again, because the answer to it got lost.
            State::Pressed { first } if first == user_id => Ok(false),
            State::Pressed { .. } => Err(Error::Conflict("Someone else was first.")),
            State::Right { .. } => Err(Error::Conflict("This question is answered.")),
        }
    }

    pub fn open(&mut self, user_id: Uuid, question: usize, now: Instant) -> Result<bool> {
        self.require_asks(user_id)?;
        self.require_at(question, now)?;
        match self.state {
            State::Closed => {
                self.state = State::Open;
                Ok(true)
            }
            State::Open => Ok(false),
            State::Pressed { .. } => Err(Error::Conflict("Someone pressed already.")),
            State::Right { .. } => Err(Error::Conflict("This question is answered.")),
        }
    }

    pub fn judge(&mut self, user_id: Uuid, verdict: &Verdict, now: Instant) -> Result<bool> {
        self.require_asks(user_id)?;
        self.require_at(verdict.question, now)?;
        let first = verdict.user_id;
        if self.state != (State::Pressed { first }) {
            return Err(Error::Conflict("It is not their turn to answer."));
        }
        if !verdict.right {
            self.wrong = Some(first);
            match self.team_of(first) {
                Some(team) => self.waits.extend(&self.teams[team].people),
                None => _ = self.waits.insert(first),
            }
            self.state = State::Open;
            return Ok(true);
        }
        let worth = verdict.points;
        if !(1..=MOST_WORTH).contains(&worth) {
            return invalid(format!("An answer is worth 1 to {MOST_WORTH} points."));
        }
        self.give(first, worth);
        self.state = State::Right { first, worth };
        Ok(true)
    }

    /// Goes on, whether anyone knew it or not. After the last question, the quiz is over.
    pub fn next(&mut self, user_id: Uuid, question: usize, now: Instant) -> Result<bool> {
        self.require_asks(user_id)?;
        self.require_at(question, now)?;
        self.question = None;
        self.state = State::Closed;
        self.wrong = None;
        self.waits.clear();
        if self.questions == Some(self.number) {
            self.is_finished = true;
        } else {
            self.number += 1;
        }
        Ok(true)
    }

    /// Shows the question to everyone.
    pub fn show(
        &mut self,
        user_id: Uuid,
        question: usize,
        text: &str,
        now: Instant,
    ) -> Result<bool> {
        self.require_asks(user_id)?;
        self.require_at(question, now)?;
        let text = Some(text::name("The question", text, QUESTION_CHARS)?);
        let changed = self.question != text;
        self.question = text;
        Ok(changed)
    }

    /// Corrects the points of a person, or of their team.
    pub fn correct(
        &mut self,
        user_id: Uuid,
        whose: Uuid,
        by: i32,
        here: &HashSet<Uuid>,
        now: Instant,
    ) -> Result<bool> {
        self.require_asks(user_id)?;
        self.require_going(now)?;
        let plays = match self.teams.is_empty() {
            true => {
                whose != self.asks && (here.contains(&whose) || self.points.contains_key(&whose))
            }
            false => self.team_of(whose).is_some(),
        };
        if !plays {
            return Err(Error::Conflict("They don't play."));
        }
        Ok(self.give(whose, by))
    }

    /// Notices who is in the call now. Answers whether that changed anything.
    pub fn follow(&mut self, here: &HashSet<Uuid>, now: Instant) -> bool {
        let is_gone = !here.contains(&self.asks);
        let mut changed = is_gone != self.gone.is_some();
        if changed {
            self.gone = is_gone.then_some(now);
        }
        if let State::Pressed { first } = self.state
            && !here.contains(&first)
        {
            // They had their turn, so coming back does not give them another one.
            self.waits.insert(first);
            self.state = State::Open;
            changed = true;
        }
        changed
    }

    /// Every question was asked.
    pub fn is_finished(&self) -> bool {
        self.is_finished
    }

    /// Whoever asks was gone for too long.
    pub fn is_left(&self, now: Instant) -> bool {
        self.gone.is_some_and(|gone| now.saturating_duration_since(gone) >= KEPT)
    }

    /// How long it still waits for whoever asks, if they are gone.
    pub fn kept_seconds(&self, now: Instant) -> Option<u64> {
        self.gone.map(|gone| (gone + KEPT).saturating_duration_since(now).as_secs())
    }

    /// As everyone in the call may see it.
    pub fn seen(&self, now: Instant) -> Shown {
        let mut points: Vec<Points> = self
            .points
            .iter()
            .map(|(user_id, points)| Points { user_id: *user_id, points: *points })
            .collect();
        points.sort_unstable_by_key(|one| (Reverse(one.points), one.user_id));
        Shown {
            kept_seconds: self.kept_seconds(now),
            number: self.number,
            questions: self.questions,
            question: self.question.clone(),
            state: self.state,
            wrong: self.wrong,
            waits: self.waits.iter().copied().collect(),
            teams: self.teams.clone(),
            points,
        }
    }

    fn require_asks(&self, user_id: Uuid) -> Result<()> {
        if user_id != self.asks {
            return Err(Error::Forbidden("Only whoever asks the questions can do that."));
        }
        Ok(())
    }

    /// Nobody is told of a change that comes with a refusal, so this only looks.
    fn require_going(&self, now: Instant) -> Result<()> {
        if self.is_finished || self.is_left(now) { Err(OVER) } else { Ok(()) }
    }

    /// `question` is the one that the person had in front of them.
    fn require_at(&self, question: usize, now: Instant) -> Result<()> {
        self.require_going(now)?;
        if question == self.number { Ok(()) } else { Err(ANOTHER) }
    }

    fn team_of(&self, user_id: Uuid) -> Option<usize> {
        self.teams.iter().position(|team| team.people.contains(&user_id))
    }

    /// Answers whether that changed anything.
    fn give(&mut self, whose: Uuid, by: i32) -> bool {
        let points = match self.team_of(whose) {
            Some(team) => &mut self.teams[team].points,
            None => self.points.entry(whose).or_default(),
        };
        let before = *points;
        *points = before.saturating_add(by).clamp(-MOST_POINTS, MOST_POINTS);
        *points != before
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    struct Scene {
        quiz: BuzzerQuiz,
        start: Instant,
        here: HashSet<Uuid>,
        /// Mako asks.
        mako: Uuid,
        ann: Uuid,
        bob: Uuid,
        cat: Uuid,
    }

    fn new(questions: Option<usize>, teams: Vec<Vec<Uuid>>) -> New {
        New { questions, teams }
    }

    /// Four people. Two questions, unless `teams` says otherwise.
    fn scene(teams: impl FnOnce([Uuid; 3]) -> Vec<Vec<Uuid>>) -> Scene {
        let [mako, ann, bob, cat] = [(); 4].map(|()| Uuid::new_v4());
        let here = HashSet::from([mako, ann, bob, cat]);
        let quiz = BuzzerQuiz::start(mako, new(Some(2), teams([ann, bob, cat])), &here).unwrap();
        Scene { quiz, start: Instant::now(), here, mako, ann, bob, cat }
    }

    fn alone() -> Scene {
        scene(|_| vec![])
    }

    impl Scene {
        fn open(&mut self) {
            let number = self.quiz.number;
            assert!(self.quiz.open(self.mako, number, self.start).unwrap());
        }

        fn press(&mut self, who: Uuid) -> Result<bool> {
            self.quiz.press(who, self.quiz.number, self.start)
        }

        fn judge(&mut self, whose: Uuid, right: bool, points: i32) -> Result<bool> {
            let question = self.quiz.number;
            let verdict = Verdict { question, user_id: whose, right, points };
            self.quiz.judge(self.mako, &verdict, self.start)
        }

        fn correct(&mut self, whose: Uuid, by: i32) -> Result<bool> {
            self.quiz.correct(self.mako, whose, by, &self.here, self.start)
        }

        fn points(&self) -> Vec<(Uuid, i32)> {
            let shown = self.quiz.seen(self.start);
            shown.points.iter().map(|one| (one.user_id, one.points)).collect()
        }

        fn leave(&mut self, who: Uuid, second: u64) -> bool {
            self.here.remove(&who);
            self.follow(second)
        }

        fn follow(&mut self, second: u64) -> bool {
            self.quiz.follow(&self.here, self.start + Duration::from_secs(second))
        }
    }

    fn message<T>(result: Result<T>) -> String {
        match result {
            Err(Error::Conflict(text) | Error::Forbidden(text)) => text.to_owned(),
            Err(other) => panic!("{other:?}"),
            Ok(_) => panic!("It worked."),
        }
    }

    #[test]
    fn the_first_press_to_arrive_counts() {
        let mut s = alone();
        s.open();
        // Bob's is handled first, though Ann's has the earlier time.
        let later = s.start + Duration::from_secs(5);
        assert!(s.quiz.press(s.bob, 1, later).unwrap());
        assert_eq!(message(s.quiz.press(s.ann, 1, s.start)), "Someone else was first.");
        assert_eq!(s.quiz.state, State::Pressed { first: s.bob });
        // Sent twice, because the first answer got lost.
        assert!(!s.press(s.bob).unwrap());
    }

    #[test]
    fn an_early_press_does_nothing_and_costs_nothing() {
        let mut s = alone();
        assert_eq!(message(s.press(s.ann)), "The buzzers are not open yet.");
        s.open();
        assert!(s.press(s.ann).unwrap());
    }

    #[test]
    fn a_press_for_another_question_does_not_count() {
        let mut s = alone();
        s.open();
        s.quiz.next(s.mako, 1, s.start).unwrap();
        s.open();
        message(s.quiz.press(s.ann, 1, s.start));
        assert_eq!(s.quiz.state, State::Open);
    }

    #[test]
    fn after_a_wrong_answer_the_others_can_press() {
        let mut s = alone();
        s.open();
        s.press(s.ann).unwrap();
        assert!(s.judge(s.ann, false, 1).unwrap());
        let shown = s.quiz.seen(s.start);
        assert_eq!((shown.state, shown.wrong), (State::Open, Some(s.ann)));
        assert_eq!(shown.waits, [s.ann]);
        assert_eq!(message(s.press(s.ann)), "You can press again at the next question.");
        assert!(s.press(s.bob).unwrap());
        s.judge(s.bob, true, 1).unwrap();
        assert_eq!(s.points(), [(s.bob, 1)]);

        s.quiz.next(s.mako, 1, s.start).unwrap();
        let shown = s.quiz.seen(s.start);
        assert_eq!((shown.number, shown.state, shown.wrong), (2, State::Closed, None));
        assert!(shown.waits.is_empty());
        s.open();
        assert!(s.press(s.ann).unwrap());
    }

    #[test]
    fn a_right_answer_gives_its_points_once() {
        let mut s = alone();
        s.open();
        message(s.judge(s.ann, true, 1));
        s.press(s.ann).unwrap();
        // They meant someone who is not first any more.
        message(s.judge(s.bob, true, 1));
        for points in [0, -1, 101] {
            assert!(matches!(s.judge(s.ann, true, points), Err(Error::Invalid(_))));
        }
        assert!(s.judge(s.ann, true, 3).unwrap());
        assert_eq!(s.quiz.state, State::Right { first: s.ann, worth: 3 });
        message(s.judge(s.ann, true, 3));
        assert_eq!(s.points(), [(s.ann, 3)]);
        message(s.press(s.bob));
        message(s.quiz.open(s.mako, 1, s.start));
    }

    #[test]
    fn a_team_waits_and_wins_together() {
        let mut s = scene(|[ann, bob, cat]| vec![vec![ann, bob], vec![cat]]);
        s.open();
        s.press(s.ann).unwrap();
        s.judge(s.ann, false, 1).unwrap();
        message(s.press(s.bob));
        s.press(s.cat).unwrap();
        s.judge(s.cat, true, 2).unwrap();
        s.correct(s.bob, 5).unwrap();
        let points: Vec<i32> = s.quiz.teams.iter().map(|team| team.points).collect();
        assert_eq!(points, [5, 2]);
        assert!(s.points().is_empty());
    }

    #[test]
    fn only_people_in_a_team_play_if_there_are_teams() {
        let mut s = scene(|[ann, bob, _]| vec![vec![ann], vec![bob]]);
        s.open();
        assert_eq!(message(s.press(s.cat)), "You are not in one of the teams.");
        message(s.correct(s.cat, 1));
    }

    #[test]
    fn only_whoever_asks_leads_and_they_do_not_play() {
        let mut s = alone();
        let (ann, now) = (s.ann, s.start);
        message(s.quiz.open(ann, 1, now));
        message(s.quiz.next(ann, 1, now));
        message(s.quiz.show(ann, 1, "Why?", now));
        message(s.quiz.correct(ann, ann, 1, &s.here, now));
        s.open();
        message(s.press(s.mako));
        s.press(ann).unwrap();
        let verdict = Verdict { question: 1, user_id: ann, right: true, points: 1 };
        message(s.quiz.judge(ann, &verdict, now));
        message(s.correct(s.mako, 1));
        assert!(s.points().is_empty());
    }

    #[test]
    fn points_can_be_corrected_at_any_time() {
        let mut s = alone();
        assert!(s.correct(s.ann, 2).unwrap());
        assert!(s.correct(s.bob, -1).unwrap());
        s.open();
        s.press(s.bob).unwrap();
        assert!(s.correct(s.bob, 4).unwrap());
        assert!(!s.correct(s.bob, 0).unwrap());
        assert_eq!(s.points(), [(s.bob, 3), (s.ann, 2)]);
        // Someone who was never there.
        message(s.correct(Uuid::new_v4(), 1));
        // Someone who left keeps theirs.
        s.leave(s.bob, 1);
        assert!(s.correct(s.bob, 1).unwrap());
        for _ in 0..3 {
            s.correct(s.bob, i32::MAX).unwrap();
        }
        assert_eq!(s.points()[0], (s.bob, MOST_POINTS));
        s.correct(s.bob, i32::MIN).unwrap();
        assert_eq!(s.points()[1], (s.bob, -MOST_POINTS));
    }

    #[test]
    fn a_question_is_shown_only_if_whoever_asks_sends_it() {
        let mut s = alone();
        assert_eq!(s.quiz.seen(s.start).question, None);
        assert!(s.quiz.show(s.mako, 1, " Who? ", s.start).unwrap());
        assert!(!s.quiz.show(s.mako, 1, "Who?", s.start).unwrap());
        assert_eq!(s.quiz.seen(s.start).question.as_deref(), Some("Who?"));
        message(s.quiz.show(s.mako, 2, "What?", s.start));
        for bad in ["", &"x".repeat(201)] {
            assert!(matches!(s.quiz.show(s.mako, 1, bad, s.start), Err(Error::Invalid(_))));
        }
        s.quiz.next(s.mako, 1, s.start).unwrap();
        assert_eq!(s.quiz.seen(s.start).question, None);
    }

    #[test]
    fn it_is_finished_after_the_last_question() {
        let mut s = alone();
        s.quiz.next(s.mako, 1, s.start).unwrap();
        // A second press on the button does not skip a question.
        message(s.quiz.next(s.mako, 1, s.start));
        assert!(!s.quiz.is_finished());
        s.correct(s.ann, 1).unwrap();
        assert!(s.quiz.next(s.mako, 2, s.start).unwrap());
        assert!(s.quiz.is_finished());
        let shown = s.quiz.seen(s.start);
        assert_eq!((shown.number, shown.questions), (2, Some(2)));
        assert_eq!(s.points(), [(s.ann, 1)]);
        message(s.correct(s.ann, 1));
    }

    #[test]
    fn with_no_number_of_questions_it_goes_on() {
        let mut s = alone();
        s.quiz = BuzzerQuiz::start(s.mako, new(None, vec![]), &s.here).unwrap();
        for number in 1..=40 {
            s.quiz.next(s.mako, number, s.start).unwrap();
        }
        assert!(!s.quiz.is_finished());
    }

    #[test]
    fn if_the_first_leaves_the_others_can_press() {
        let mut s = alone();
        s.open();
        s.press(s.ann).unwrap();
        assert!(!s.leave(s.cat, 1));
        assert!(s.leave(s.ann, 2));
        let shown = s.quiz.seen(s.start);
        // They were not wrong, but they had their turn.
        assert_eq!((shown.state, shown.wrong), (State::Open, None));
        s.here.insert(s.ann);
        assert!(!s.follow(3));
        message(s.press(s.ann));
        assert!(s.press(s.bob).unwrap());
        // Once they were right, leaving changes nothing.
        s.judge(s.bob, true, 1).unwrap();
        assert!(!s.leave(s.bob, 4));
        assert_eq!(s.points(), [(s.bob, 1)]);
    }

    #[test]
    fn it_waits_a_minute_for_whoever_asks() {
        let mut s = alone();
        let at = |s: &Scene, second| s.start + Duration::from_secs(second);
        // Hours without a move are fine.
        assert!(!s.follow(10_000));
        assert!(!s.quiz.is_left(at(&s, 10_000)));
        assert!(s.leave(s.mako, 10_000));
        assert_eq!(s.quiz.seen(at(&s, 10_018)).kept_seconds, Some(42));
        s.here.insert(s.mako);
        assert!(s.follow(10_059));
        assert_eq!(s.quiz.seen(at(&s, 10_059)).kept_seconds, None);
        assert!(!s.quiz.is_left(at(&s, 10_070)));

        s.open();
        assert!(s.leave(s.mako, 20_000));
        assert!(!s.follow(20_059));
        assert!(!s.quiz.is_left(at(&s, 20_059)));
        assert!(s.quiz.is_left(at(&s, 20_060)));
        // A refusal tells nobody, so nothing may have changed.
        message(s.quiz.press(s.ann, 1, at(&s, 20_060)));
        assert_eq!(s.quiz.state, State::Open);
    }

    #[test]
    fn the_teams_and_the_number_of_questions_are_checked() {
        let s = alone();
        let start = |questions, teams| BuzzerQuiz::start(s.mako, new(questions, teams), &s.here);
        for questions in [0, 31] {
            assert!(matches!(start(Some(questions), vec![]), Err(Error::Invalid(_))));
        }
        let bad = [
            vec![vec![s.ann, s.bob]],
            vec![vec![s.ann], vec![]],
            vec![vec![s.ann], vec![s.bob, s.ann]],
            vec![vec![s.ann], vec![s.mako]],
            vec![vec![s.ann]; 11],
        ];
        for teams in bad {
            assert!(matches!(start(None, teams), Err(Error::Invalid(_))));
        }
        message(start(None, vec![vec![s.ann], vec![Uuid::new_v4()]]));
        assert!(start(Some(30), vec![vec![s.ann], vec![s.bob]]).is_ok());
    }
}
