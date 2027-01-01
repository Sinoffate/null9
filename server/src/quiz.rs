//! The rules of the quiz: one person asks questions of their own, and the others answer. Knows
//! nothing of calls or connections.

use std::{
    collections::{HashMap, HashSet},
    fmt,
    sync::Arc,
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    error::{Error, Result, invalid},
    text,
};

pub const MOST_QUESTIONS: usize = 30;
pub const QUESTION_CHARS: usize = 200;
const ANSWER_CHARS: usize = 80;
/// How long a question can be open, in seconds.
const TIMES: [u64; 4] = [10, 20, 30, 60];
/// Even if everyone has answered, so that people can change their mind.
const AT_LEAST: Duration = Duration::from_secs(5);
/// How long the quiz waits for whoever asks, once they are gone.
pub const KEPT: Duration = Duration::from_secs(60);

/// As it comes from whoever asks. It is not `Debug`, so that no question can end up in a log.
#[derive(Deserialize)]
pub struct Written {
    /// For each question.
    seconds: u64,
    questions: Vec<WrittenQuestion>,
}

#[derive(Deserialize)]
struct WrittenQuestion {
    text: String,
    answers: Vec<String>,
    /// Counts from 0.
    right: usize,
}

#[derive(Clone)]
struct Question {
    text: String,
    answers: Vec<String>,
    right: usize,
}

#[derive(Clone)]
pub struct Quiz {
    asks: Uuid,
    /// Since when whoever asks is not in the call.
    gone: Option<Instant>,
    here: HashSet<Uuid>,
    time: Duration,
    /// Shared, because each change is passed on as a copy of the whole quiz.
    questions: Arc<[Question]>,
    /// The question it is at, and how it stands.
    at: usize,
    opened: Instant,
    state: State,
    /// Who was there when the question was opened, and whether they may answer.
    people: HashMap<Uuid, bool>,
    /// To this question.
    answers: HashMap<Uuid, usize>,
    /// Of everyone who has answered a question that counts, also with none right.
    points: HashMap<Uuid, u32>,
    /// How many questions count so far.
    counted: usize,
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    Open,
    /// The time is up, and the right answer can be seen.
    Closed,
    Over,
}

/// A quiz as one person may see it.
#[derive(Serialize)]
pub struct Shown {
    /// How long the quiz still waits for whoever asks, if they are gone.
    #[serde(skip_serializing_if = "Option::is_none")]
    kept_seconds: Option<u64>,
    /// The question it is at, counted from 1.
    number: usize,
    /// How many there are.
    questions: usize,
    /// How many count so far.
    counted: usize,
    /// While the question is open.
    #[serde(skip_serializing_if = "Option::is_none")]
    time_left: Option<u64>,
    /// Not for people who came after it was opened.
    #[serde(skip_serializing_if = "Option::is_none")]
    question: Option<ShownQuestion>,
    may_answer: bool,
    /// How many have answered, and never who.
    answered: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    your_answer: Option<usize>,
    /// Which answer is right. Only whoever asks is sent it while the question is open.
    #[serde(skip_serializing_if = "Option::is_none")]
    right: Option<usize>,
    /// How many took each answer, once the time is up.
    #[serde(skip_serializing_if = "Option::is_none")]
    took: Option<Vec<usize>>,
    your_points: u32,
    /// At the end, of everyone who answered. The most come first.
    #[serde(skip_serializing_if = "Option::is_none")]
    points: Option<Vec<Points>>,
}

#[derive(Serialize)]
struct ShownQuestion {
    text: String,
    answers: Vec<String>,
}

#[derive(Debug, PartialEq, Serialize)]
struct Points {
    user_id: Uuid,
    points: u32,
}

/// Without the questions, so that none can end up in a log.
impl fmt::Debug for Quiz {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Quiz")
    }
}

impl fmt::Debug for Shown {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Shown")
    }
}

impl Question {
    fn read(number: usize, written: &WrittenQuestion) -> Result<Self> {
        let WrittenQuestion { text, answers, right } = written;
        if !(2..=4).contains(&answers.len()) {
            return invalid(format!("Question {number} needs 2 to 4 answers."));
        }
        if *right >= answers.len() {
            return invalid(format!("Question {number} has no right answer."));
        }
        let answer = |(at, answer): (usize, &String)| {
            text::name(&format!("Answer {} of question {number}", at + 1), answer, ANSWER_CHARS)
        };
        Ok(Self {
            text: text::name(&format!("Question {number}"), text, QUESTION_CHARS)?,
            answers: answers.iter().enumerate().map(answer).collect::<Result<_>>()?,
            right: *right,
        })
    }
}

impl Quiz {
    /// Opens the first question. `people` are all in the call, and whether they may answer.
    pub fn start(
        asks: Uuid,
        written: Written,
        people: HashMap<Uuid, bool>,
        now: Instant,
    ) -> Result<Self> {
        let Written { seconds, questions } = written;
        if !(1..=MOST_QUESTIONS).contains(&questions.len()) {
            return invalid(format!("A quiz has 1 to {MOST_QUESTIONS} questions."));
        }
        if !TIMES.contains(&seconds) {
            return invalid("Each question takes 10, 20, 30 or 60 seconds.");
        }
        let read = |(at, question)| Question::read(at + 1, question);
        Ok(Self {
            asks,
            gone: None,
            here: people.keys().copied().collect(),
            time: Duration::from_secs(seconds),
            questions: questions.iter().enumerate().map(read).collect::<Result<_>>()?,
            at: 0,
            opened: now,
            state: State::Open,
            people,
            answers: HashMap::new(),
            points: HashMap::new(),
            counted: 0,
        })
    }

    /// Takes an answer, counted from 0, to a question, counted from 1, or changes it. Answers
    /// whether anything is different.
    pub fn answer(
        &mut self,
        user_id: Uuid,
        question: usize,
        answer: usize,
        now: Instant,
    ) -> Result<bool> {
        if user_id == self.asks {
            return Err(Error::Forbidden("You ask the questions."));
        }
        if self.state_at(now) != State::Open || question != self.at + 1 {
            return Err(Error::Conflict("The time is up."));
        }
        match self.people.get(&user_id) {
            Some(true) => {}
            Some(false) => return Err(Error::Forbidden("You can watch, but not answer here.")),
            None => return Err(Error::Conflict("You can answer from the next question on.")),
        }
        if answer >= self.questions[self.at].answers.len() {
            return invalid("There is no such answer.");
        }
        let changed = self.answers.insert(user_id, answer) != Some(answer);
        Ok(self.look(now) || changed)
    }

    /// Opens the next question, or ends the quiz after the last one. For whoever asks.
    /// `people` are all in the call, and whether they may answer.
    pub fn next(&mut self, user_id: Uuid, people: HashMap<Uuid, bool>, now: Instant) -> Result<()> {
        if user_id != self.asks {
            return Err(Error::Forbidden("Only whoever asks the questions can go on."));
        }
        match self.state_at(now) {
            State::Open => return Err(Error::Conflict("This question is still open.")),
            State::Over => return Err(Error::Conflict("This quiz is over.")),
            State::Closed => {}
        }
        self.look(now);
        if self.at + 1 == self.questions.len() {
            self.state = State::Over;
            return Ok(());
        }
        // They are there, or they could not have asked for it.
        self.gone = None;
        self.at += 1;
        self.opened = now;
        self.state = State::Open;
        self.here = people.keys().copied().collect();
        self.people = people;
        self.answers.clear();
        Ok(())
    }

    /// Ends the quiz. A question that is still open does not count.
    pub fn end(&mut self, now: Instant) {
        self.look(now);
        self.state = State::Over;
    }

    pub fn is_over(&self) -> bool {
        self.state == State::Over
    }

    /// It is over, and every question was asked.
    pub fn is_finished(&self) -> bool {
        self.is_over() && self.counted == self.questions.len()
    }

    /// Notices who is in the call now, and what time it is. Answers whether that changed
    /// anything.
    pub fn follow(&mut self, here: &HashSet<Uuid>, now: Instant) -> bool {
        if self.state == State::Over {
            return false;
        }
        self.here.clone_from(here);
        let is_gone = !here.contains(&self.asks);
        let changed = is_gone != self.gone.is_some();
        if changed {
            self.gone = is_gone.then_some(now);
        }
        self.look(now) || changed
    }

    /// The only way to what is in it, so that nobody is sent more than they may see.
    pub fn seen_by(&self, user_id: Uuid, now: Instant) -> Shown {
        let left = |until: Instant| until.saturating_duration_since(now).as_secs();
        let is_open = self.state == State::Open;
        let question = (self.state != State::Over && self.people.contains_key(&user_id))
            .then(|| &self.questions[self.at]);
        Shown {
            kept_seconds: self.gone.map(|gone| left(gone + KEPT)),
            number: self.at + 1,
            questions: self.questions.len(),
            counted: self.counted,
            time_left: is_open.then(|| left(self.opened + self.time)),
            question: question
                .map(|q| ShownQuestion { text: q.text.clone(), answers: q.answers.clone() }),
            may_answer: is_open && user_id != self.asks && self.people.get(&user_id) == Some(&true),
            answered: self.answers.len(),
            your_answer: self.answers.get(&user_id).copied(),
            right: question.filter(|_| !is_open || user_id == self.asks).map(|q| q.right),
            took: question.filter(|_| !is_open).map(|q| self.took(q)),
            your_points: self.points.get(&user_id).copied().unwrap_or(0),
            points: (self.state == State::Over).then(|| self.all_points()),
        }
    }

    /// How it stands by now, even if nobody has noticed yet. Whatever refuses something must only
    /// ask this and not `look`, because nobody is told of a change that comes with a refusal.
    fn state_at(&self, now: Instant) -> State {
        if self.gone.is_some_and(|gone| now.saturating_duration_since(gone) >= KEPT) {
            return State::Over;
        }
        if self.state == State::Open && self.is_time_up(now) { State::Closed } else { self.state }
    }

    fn is_time_up(&self, now: Instant) -> bool {
        let open_for = now.saturating_duration_since(self.opened);
        open_for >= self.time || open_for >= AT_LEAST && self.has_everyone_answered()
    }

    /// Notices what time it is. Answers whether that changed how it stands.
    fn look(&mut self, now: Instant) -> bool {
        let before = self.state;
        self.state = self.state_at(now);
        if before == State::Open && self.is_time_up(now) {
            self.counted += 1;
            let right = self.questions[self.at].right;
            for (person, answer) in &self.answers {
                *self.points.entry(*person).or_default() += u32::from(*answer == right);
            }
        }
        self.state != before
    }

    /// Everyone who may answer and is still there. If nobody has, there may be nobody to wait for.
    fn has_everyone_answered(&self) -> bool {
        let done = |(person, may_answer): (&Uuid, &bool)| {
            !may_answer
                || *person == self.asks
                || !self.here.contains(person)
                || self.answers.contains_key(person)
        };
        !self.answers.is_empty() && self.people.iter().all(done)
    }

    fn took(&self, question: &Question) -> Vec<usize> {
        let mut took = vec![0; question.answers.len()];
        for answer in self.answers.values() {
            took[*answer] += 1;
        }
        took
    }

    fn all_points(&self) -> Vec<Points> {
        let mut all: Vec<Points> = self
            .points
            .iter()
            .map(|(user_id, points)| Points { user_id: *user_id, points: *points })
            .collect();
        all.sort_by_key(|one| (std::cmp::Reverse(one.points), one.user_id));
        all
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Scene {
        quiz: Quiz,
        start: Instant,
        /// Asks.
        ann: Uuid,
        bob: Uuid,
        cat: Uuid,
        /// Sees the channel, but may not write there.
        dan: Uuid,
    }

    fn written(questions: usize) -> Written {
        let question = |n| WrittenQuestion {
            text: format!("Question number {n}"),
            answers: ["one", "two", "three"].map(String::from).to_vec(),
            right: 1,
        };
        Written { seconds: 20, questions: (0..questions).map(question).collect() }
    }

    fn scene(questions: usize) -> Scene {
        let [ann, bob, cat, dan] = [(); 4].map(|()| Uuid::new_v4());
        let start = Instant::now();
        let people = HashMap::from([(ann, true), (bob, true), (cat, true), (dan, false)]);
        let quiz = Quiz::start(ann, written(questions), people, start).ok().unwrap();
        Scene { quiz, start, ann, bob, cat, dan }
    }

    impl Scene {
        fn at(&self, second: u64) -> Instant {
            self.start + Duration::from_secs(second)
        }

        fn answer(&mut self, who: Uuid, answer: usize, second: u64) -> Result<bool> {
            self.quiz.answer(who, self.quiz.at + 1, answer, self.at(second))
        }

        fn follow(&mut self, here: &[Uuid], second: u64) -> bool {
            self.quiz.follow(&here.iter().copied().collect(), self.at(second))
        }

        fn all(&self) -> [Uuid; 4] {
            [self.ann, self.bob, self.cat, self.dan]
        }

        fn next(&mut self, who: Uuid, second: u64) -> Result<()> {
            let people = self.all().map(|person| (person, person != self.dan)).into();
            self.quiz.next(who, people, self.at(second))
        }

        fn see(&self, who: Uuid) -> Shown {
            self.quiz.seen_by(who, self.start)
        }

        fn is_open(&self) -> bool {
            self.see(self.bob).time_left.is_some()
        }
    }

    fn is_conflict<T>(result: Result<T>) -> bool {
        matches!(result, Err(Error::Conflict(_)))
    }

    #[test]
    fn a_quiz_that_is_not_complete_is_refused() {
        type Change = fn(&mut Written);
        let wrong: [(&str, Change); 13] = [
            ("no questions", |quiz| quiz.questions.clear()),
            ("31 questions", |quiz| *quiz = written(31)),
            ("an odd time", |quiz| quiz.seconds = 15),
            ("no time", |quiz| quiz.seconds = 0),
            ("an empty question", |quiz| quiz.questions[1].text = " ".into()),
            ("a long question", |quiz| quiz.questions[1].text = "é".repeat(201)),
            ("a hidden character", |quiz| quiz.questions[1].text = "a\u{202E}b".into()),
            ("an empty answer", |quiz| quiz.questions[1].answers[2] = String::new()),
            ("a long answer", |quiz| quiz.questions[1].answers[2] = "é".repeat(81)),
            ("one answer", |quiz| {
                quiz.questions[1].answers.truncate(1);
                quiz.questions[1].right = 0;
            }),
            ("five answers", |quiz| quiz.questions[1].answers = vec!["x".into(); 5]),
            ("nothing is right", |quiz| quiz.questions[1].right = 3),
            ("far off", |quiz| quiz.questions[1].right = usize::MAX),
        ];
        let start = |quiz| Quiz::start(Uuid::new_v4(), quiz, HashMap::new(), Instant::now());
        for (what, change) in wrong {
            let mut quiz = written(3);
            change(&mut quiz);
            assert!(matches!(start(quiz), Err(Error::Invalid(_))), "took {what}");
        }
        let mut most = written(30);
        most.questions[0].text = "é".repeat(200);
        most.questions[0].answers = vec!["é".repeat(80); 4];
        most.questions[0].right = 3;
        assert!(start(most).is_ok());
    }

    #[test]
    fn a_refusal_says_which_question_it_is() {
        let mut quiz = written(3);
        quiz.questions[1].answers[2] = String::new();
        let refused = Quiz::start(Uuid::new_v4(), quiz, HashMap::new(), Instant::now());
        let Err(Error::Invalid(why)) = refused else { panic!("took an empty answer") };
        assert_eq!(why, "Answer 3 of question 2 is empty.");
    }

    /// Looks at all that is sent, so that a new field cannot give anything away.
    #[test]
    fn nobody_is_sent_the_right_answer_before_the_time_is_up() {
        let mut s = scene(2);
        Arc::make_mut(&mut s.quiz.questions)[0].answers[1] = "the right one".into();
        s.answer(s.bob, 0, 1).unwrap();
        let sent = |s: &Scene, who| serde_json::to_value(s.see(who)).unwrap();
        for who in [s.bob, s.cat, s.dan, Uuid::new_v4()] {
            let sent = sent(&s, who);
            assert!(sent.get("right").is_none() && sent.get("took").is_none(), "{sent}");
        }
        // Whoever has the wrong one is sent the same as with the right one.
        let mut wrong = sent(&s, s.bob);
        s.answer(s.bob, 1, 2).unwrap();
        wrong["your_answer"] = 1.into();
        assert_eq!(sent(&s, s.bob), wrong);
        // Whoever asks knows it, but not yet what was answered.
        let asks = sent(&s, s.ann);
        assert_eq!(asks["right"], 1);
        assert!(asks.get("took").is_none());
        // The next question is sent to nobody.
        for who in s.all() {
            assert!(!sent(&s, who).to_string().contains("Question number 1"));
        }
        assert!(s.follow(&s.all(), 20));
        for who in s.all() {
            let sent = sent(&s, who);
            assert_eq!((&sent["right"], &sent["took"]), (&1.into(), &vec![0, 1, 0].into()));
            assert!(!sent.to_string().contains("Question number 1"));
        }
    }

    #[test]
    fn an_answer_can_be_changed_until_the_time_is_up() {
        let mut s = scene(1);
        assert!(s.answer(s.bob, 0, 1).unwrap());
        assert!(!s.answer(s.bob, 0, 1).unwrap());
        assert!(s.answer(s.bob, 1, 19).unwrap());
        assert!(matches!(s.answer(s.bob, 3, 19), Err(Error::Invalid(_))));
        let shown = s.see(s.bob);
        assert_eq!((shown.answered, shown.your_answer), (1, Some(1)));
        assert_eq!(s.see(s.cat).your_answer, None);
        // Nobody may have looked at the clock yet.
        assert!(is_conflict(s.answer(s.bob, 0, 20)));
        assert!(s.follow(&s.all(), 20));
        assert!(is_conflict(s.answer(s.bob, 0, 21)));
        assert_eq!(s.see(s.bob).took, Some(vec![0, 1, 0]));
        assert_eq!(s.see(s.bob).your_points, 1);
        assert!(!s.follow(&s.all(), 22));
    }

    #[test]
    fn an_answer_that_comes_late_is_not_for_the_next_question() {
        let mut s = scene(2);
        s.next(s.ann, 20).unwrap();
        assert!(is_conflict(s.quiz.answer(s.bob, 1, 1, s.at(21))));
        assert!(is_conflict(s.quiz.answer(s.bob, 3, 1, s.at(21))));
        assert_eq!(s.see(s.bob).answered, 0);
        assert!(s.quiz.answer(s.bob, 2, 1, s.at(21)).unwrap());
    }

    #[test]
    fn whoever_asks_or_only_watches_cannot_answer() {
        let mut s = scene(1);
        for who in [s.ann, s.dan] {
            assert!(matches!(s.answer(who, 1, 1), Err(Error::Forbidden(_))));
            assert!(!s.see(who).may_answer);
            assert!(s.see(who).question.is_some());
        }
        assert!(s.see(s.bob).may_answer);
    }

    #[test]
    fn whoever_comes_later_starts_with_the_next_question() {
        let mut s = scene(2);
        let eve = Uuid::new_v4();
        let mut here = s.all().to_vec();
        here.push(eve);
        s.follow(&here, 3);
        assert!(is_conflict(s.answer(eve, 1, 4)));
        let shown = s.see(eve);
        assert!(shown.question.is_none() && !shown.may_answer);
        assert_eq!((shown.number, shown.questions), (1, 2));
        // Nobody waits for them.
        s.answer(s.bob, 1, 6).unwrap();
        s.answer(s.cat, 1, 6).unwrap();
        assert!(!s.is_open());
        s.quiz.next(s.ann, here.iter().map(|person| (*person, true)).collect(), s.at(7)).unwrap();
        assert!(s.see(eve).may_answer);
        s.answer(eve, 1, 8).unwrap();
    }

    #[test]
    fn it_does_not_wait_when_everyone_has_answered() {
        let mut s = scene(1);
        s.answer(s.bob, 1, 1).unwrap();
        s.answer(s.cat, 0, 2).unwrap();
        s.follow(&s.all(), 4);
        assert!(s.is_open());
        s.answer(s.cat, 1, 4).unwrap();
        assert!(s.follow(&s.all(), 5));
        assert!(!s.is_open());

        // Whoever left is not waited for, and their answer counts.
        let mut s = scene(1);
        s.answer(s.bob, 1, 1).unwrap();
        s.follow(&[s.ann, s.dan], 6);
        assert!(!s.is_open());
        assert_eq!(s.see(s.bob).your_points, 1);

        // With nobody there to answer, the time runs.
        let mut s = scene(1);
        s.follow(&[s.ann, s.dan], 6);
        assert!(s.is_open());
        s.follow(&[s.ann, s.dan], 20);
        assert_eq!(s.see(s.ann).took, Some(vec![0, 0, 0]));
    }

    #[test]
    fn whoever_asks_sets_the_pace() {
        let mut s = scene(2);
        assert!(is_conflict(s.next(s.ann, 1)));
        s.answer(s.bob, 1, 2).unwrap();
        assert!(matches!(s.next(s.bob, 20), Err(Error::Forbidden(_))));
        // Nobody may have looked at the clock yet, and the answer still counts.
        s.next(s.ann, 20).unwrap();
        let shown = s.quiz.seen_by(s.bob, s.at(25));
        assert_eq!((shown.number, shown.time_left), (2, Some(15)));
        assert_eq!((shown.your_points, shown.answered, shown.your_answer), (1, 0, None));
        assert_eq!(shown.question.unwrap().text, "Question number 1");
        // A second press by mistake skips nothing.
        assert!(is_conflict(s.next(s.ann, 21)));
        assert!(s.is_open());
    }

    #[test]
    fn at_the_end_everyone_who_answered_is_in_the_list() {
        let mut s = scene(2);
        s.answer(s.cat, 0, 1).unwrap();
        s.answer(s.bob, 1, 1).unwrap();
        s.next(s.ann, 20).unwrap();
        s.answer(s.bob, 1, 21).unwrap();
        s.follow(&s.all(), 40);
        assert!(s.see(s.bob).points.is_none());
        s.next(s.ann, 41).unwrap();
        let shown = s.see(s.dan);
        let points = |who, points| Points { user_id: who, points };
        assert_eq!(shown.points, Some(vec![points(s.bob, 2), points(s.cat, 0)]));
        assert_eq!(shown.counted, 2);
        assert!(shown.question.is_none() && shown.right.is_none());
        assert!(is_conflict(s.next(s.ann, 42)));
        assert!(is_conflict(s.answer(s.bob, 1, 42)));
    }

    #[test]
    fn a_question_that_was_cut_short_does_not_count() {
        let mut s = scene(3);
        s.answer(s.bob, 1, 1).unwrap();
        s.next(s.ann, 20).unwrap();
        s.answer(s.bob, 1, 21).unwrap();
        s.quiz.end(s.at(22));
        let shown = s.see(s.ann);
        assert_eq!(shown.points, Some(vec![Points { user_id: s.bob, points: 1 }]));
        assert_eq!(shown.counted, 1);
        assert!(shown.right.is_none() && shown.question.is_none());

        // One whose time was up does, even if nobody has looked at the clock.
        let mut s = scene(3);
        s.answer(s.bob, 1, 1).unwrap();
        s.quiz.end(s.at(20));
        assert_eq!((s.see(s.bob).your_points, s.see(s.bob).counted), (1, 1));
    }

    #[test]
    fn it_waits_a_minute_for_whoever_asks() {
        let mut s = scene(2);
        let others = [s.bob, s.cat, s.dan];
        s.answer(s.bob, 1, 1).unwrap();
        assert!(s.follow(&others, 2));
        assert_eq!(s.quiz.seen_by(s.bob, s.at(20)).kept_seconds, Some(42));
        assert!(s.follow(&s.all(), 61));
        assert_eq!(s.see(s.bob).kept_seconds, None);
        assert!(s.follow(&others, 100));
        assert!(!s.follow(&others, 159));
        assert!(s.see(s.bob).points.is_none());
        assert!(s.follow(&others, 160));
        assert_eq!(s.see(s.bob).points, Some(vec![Points { user_id: s.bob, points: 1 }]));
        assert!(!s.follow(&others, 161));

        // A refusal changes nothing, or `follow` would not tell the others.
        let mut s = scene(2);
        let others = [s.bob, s.cat, s.dan];
        s.follow(&others, 2);
        assert!(is_conflict(s.next(s.ann, 62)));
        assert!(s.follow(&others, 62));

        // Back just in time to go on. A question that was open for a second must not count.
        let mut s = scene(3);
        let others = [s.bob, s.cat, s.dan];
        s.follow(&others, 2);
        s.next(s.ann, 61).unwrap();
        s.answer(s.bob, 1, 61).unwrap();
        assert!(s.follow(&others, 62));
        assert!(s.is_open());
        s.quiz.end(s.at(63));
        assert_eq!(s.see(s.bob).counted, 1);
    }
}
