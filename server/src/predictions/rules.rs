//! What a prediction is, who gets which points, and what each person is told of it. Nothing
//! here knows about calls, streams or the database.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::Arc,
    time::{Duration, Instant},
};

use serde::Serialize;
use uuid::Uuid;

use crate::{
    error::{Error, Result, invalid},
    places::Place,
    text,
};

/// What everyone has when an evening begins.
pub const START: u64 = 100;
/// How long whoever asked can stay away before everyone gets their points back.
pub const AWAY: Duration = Duration::from_secs(10 * 60);
const ANSWERS: std::ops::RangeInclusive<usize> = 2..=6;
const QUESTION_CHARS: usize = 120;
const ANSWER_CHARS: usize = 60;
const SECONDS: std::ops::RangeInclusive<u64> = 10..=600;

/// Not `Debug`, so that no log ever holds what people asked and guessed.
#[derive(Clone)]
pub struct Prediction {
    pub id: Uuid,
    pub place: Place,
    pub started_by: Uuid,
    question: String,
    answers: Vec<String>,
    /// `None` if it closes only when whoever asked says so.
    closes_at: Option<Instant>,
    is_closed: bool,
    guesses: BTreeMap<Uuid, Guess>,
    /// Since when whoever asked is gone, if that matters already.
    away_since: Option<Instant>,
    ended: Option<Ended>,
}

#[derive(Clone, Copy, PartialEq)]
struct Guess {
    answer: usize,
    points: u64,
}

#[derive(Clone)]
struct Ended {
    why: Why,
    by: Option<Uuid>,
    /// The points that each person gets, with what they put in.
    gets: BTreeMap<Uuid, u64>,
    right: Option<usize>,
    /// Everyone got back what they put in.
    returned: bool,
    best: Arc<[Best]>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Why {
    /// Whoever asked said what happened.
    Settled,
    CalledOff,
    StreamEnded,
    CallEnded,
    /// Whoever asked did not come back.
    AskerGone,
    /// Everyone starts again with the same points.
    NewDay,
}

/// How someone did this evening, in one channel.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub struct Best {
    user_id: Uuid,
    /// Below zero if they lost more than they won.
    gained: i64,
}

/// A prediction as one person may see it.
#[derive(Serialize)]
pub struct Shown {
    id: Uuid,
    started_by: Uuid,
    in_call: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    stream_id: Option<Uuid>,
    question: String,
    answers: Vec<ShownAnswer>,
    closed: bool,
    /// Not a time of day, because the clock of a device can be wrong. Left out if it closes
    /// only when whoever asked says so.
    #[serde(skip_serializing_if = "Option::is_none")]
    seconds_left: Option<u64>,
    /// How many people guessed.
    guessed: usize,
    /// What the person has left this evening.
    points: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    own: Option<Own>,
    /// How long whoever asked can still stay away.
    #[serde(skip_serializing_if = "Option::is_none")]
    away_seconds_left: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    ended: Option<ShownEnd>,
}

#[derive(Serialize)]
struct ShownAnswer {
    text: String,
    /// Only once it is closed.
    #[serde(flatten)]
    sums: Option<Sums>,
}

#[derive(Clone, Copy, Default, Serialize)]
struct Sums {
    points: u64,
    people: usize,
}

#[derive(Serialize)]
struct Own {
    answer: usize,
    points: u64,
    /// Only at the end.
    #[serde(skip_serializing_if = "Option::is_none")]
    gets: Option<u64>,
}

#[derive(Serialize)]
struct ShownEnd {
    why: Why,
    #[serde(skip_serializing_if = "Option::is_none")]
    by: Option<Uuid>,
    /// The answer that turned out right.
    #[serde(skip_serializing_if = "Option::is_none")]
    right: Option<usize>,
    returned: bool,
    /// The best first. Only for people who took part, and only after it was settled.
    #[serde(skip_serializing_if = "Option::is_none")]
    best: Option<Arc<[Best]>>,
}

#[cfg(test)]
impl Shown {
    pub fn guessed(&self) -> usize {
        self.guessed
    }
}

/// Checks what was typed.
pub fn check(question: &str, answers: &[String], seconds: Option<u64>) -> Result<Checked> {
    let question = text::name("The question", question, QUESTION_CHARS)?;
    if !ANSWERS.contains(&answers.len()) {
        return invalid("A prediction has 2 to 6 answers.");
    }
    let answers = answers.iter().map(|answer| text::name("An answer", answer, ANSWER_CHARS));
    let answers = answers.collect::<Result<Vec<_>>>()?;
    let different: HashSet<String> = answers.iter().map(|answer| answer.to_lowercase()).collect();
    if different.len() < answers.len() {
        return invalid("Two answers are the same.");
    }
    if seconds.is_some_and(|seconds| !SECONDS.contains(&seconds)) {
        return invalid("A prediction closes after 10 seconds to 10 minutes.");
    }
    Ok(Checked { question, answers, seconds })
}

/// A question that keeps to the rules.
pub struct Checked {
    question: String,
    answers: Vec<String>,
    seconds: Option<u64>,
}

impl Prediction {
    pub fn new(asked: Checked, place: Place, user_id: Uuid, now: Instant) -> Self {
        Self {
            id: Uuid::new_v4(),
            place,
            started_by: user_id,
            question: asked.question,
            answers: asked.answers,
            closes_at: asked.seconds.map(|seconds| now + Duration::from_secs(seconds)),
            is_closed: false,
            guesses: BTreeMap::new(),
            away_since: None,
            ended: None,
        }
    }

    pub fn is_over(&self) -> bool {
        self.ended.is_some()
    }

    /// Closes it if its time is up. Answers whether that changed anything.
    pub fn close_in_time(&mut self, now: Instant) -> bool {
        !self.is_closed && self.closes_at.is_some_and(|at| now >= at) && self.close()
    }

    /// Answers whether it was still open.
    pub fn close(&mut self) -> bool {
        !std::mem::replace(&mut self.is_closed, true)
    }

    /// Notices whether whoever asked is there. Answers whether that changed anything.
    pub fn notice_asker(&mut self, is_here: bool, now: Instant) -> bool {
        // One that closes by itself needs nobody until then.
        let needs_them = self.is_closed || self.closes_at.is_none();
        let away = (needs_them && !is_here).then(|| self.away_since.unwrap_or(now));
        std::mem::replace(&mut self.away_since, away) != away
    }

    pub fn is_abandoned(&self, now: Instant) -> bool {
        self.away_since.is_some_and(|since| now.saturating_duration_since(since) >= AWAY)
    }

    /// Puts `points` on an answer, instead of what the person chose before.
    pub fn guess(
        &mut self,
        user_id: Uuid,
        answer: usize,
        points: u64,
        evening: &mut Evening,
    ) -> Result<Guessed> {
        if user_id == self.started_by {
            return Err(Error::Forbidden("Whoever asks can't guess."));
        }
        if self.is_closed {
            return Err(Error::Conflict("It closed a moment before. Your points are still yours."));
        }
        if answer >= self.answers.len() {
            return invalid("There is no such answer.");
        }
        let new = Guess { answer, points };
        let old = self.guesses.get(&user_id).copied();
        if old == Some(new) {
            return Ok(Guessed::Same);
        }
        let left = evening.points_mut(self.place.server_id, user_id);
        let all = *left + old.map_or(0, |old| old.points);
        *left =
            all.checked_sub(points).ok_or(Error::Conflict("You don't have that many points."))?;
        self.guesses.insert(user_id, new);
        Ok(if old.is_some() { Guessed::Changed } else { Guessed::First })
    }

    /// Whoever asked says what happened, and the points are shared out.
    pub fn settle(&mut self, right: usize, evening: &mut Evening) -> Result<()> {
        if !self.is_closed {
            return Err(Error::Conflict("Close it first."));
        }
        if right >= self.answers.len() {
            return invalid("There is no such answer.");
        }
        let shares = share_out(&self.guesses, right);
        let returned = shares.is_none();
        let gets = shares.unwrap_or_else(|| self.stakes());
        for (user_id, guess) in &self.guesses {
            let gained = gets.get(user_id).copied().unwrap_or(0) as i64 - guess.points as i64;
            evening.note(self.place.channel_id, *user_id, gained);
        }
        let (why, by) = (Why::Settled, Some(self.started_by));
        let best = evening.best(self.place.channel_id);
        self.finish(Ended { why, by, gets, right: Some(right), returned, best }, evening);
        Ok(())
    }

    /// Ends it without a result, so everyone gets their points back.
    pub fn call_off(&mut self, why: Why, by: Option<Uuid>, evening: &mut Evening) {
        let (gets, best) = (self.stakes(), Arc::default());
        self.finish(Ended { why, by, gets, right: None, returned: true, best }, evening);
    }

    fn finish(&mut self, ended: Ended, evening: &mut Evening) {
        for (user_id, points) in &ended.gets {
            *evening.points_mut(self.place.server_id, *user_id) += points;
        }
        self.away_since = None;
        self.ended = Some(ended);
    }

    fn stakes(&self) -> BTreeMap<Uuid, u64> {
        self.guesses.iter().map(|(user_id, guess)| (*user_id, guess.points)).collect()
    }

    /// Takes out someone whose account was deleted. Answers whether that changed anything.
    pub fn forget(&mut self, user_id: Uuid) -> bool {
        self.guesses.remove(&user_id).is_some()
    }

    /// The only way to what is in it, so that nobody is sent more than they may see. `points`
    /// is what this person has left.
    pub fn seen_by(&self, user_id: Uuid, points: u64, now: Instant) -> Shown {
        let own = self.guesses.get(&user_id);
        let took_part = own.is_some() || user_id == self.started_by;
        let mut sums = vec![Sums::default(); self.answers.len()];
        for guess in self.guesses.values() {
            sums[guess.answer].points += guess.points;
            sums[guess.answer].people += 1;
        }
        let answers = self.answers.iter().zip(sums);
        let left = |until: Instant| until.saturating_duration_since(now).as_secs();
        let ended = self.ended.as_ref();
        Shown {
            id: self.id,
            started_by: self.started_by,
            in_call: self.place.in_call,
            stream_id: self.place.stream_id,
            question: self.question.clone(),
            answers: answers
                .map(|(text, sums)| ShownAnswer {
                    text: text.clone(),
                    sums: self.is_closed.then_some(sums),
                })
                .collect(),
            closed: self.is_closed,
            seconds_left: self.closes_at.filter(|_| !self.is_closed).map(left),
            guessed: self.guesses.len(),
            points,
            own: own.map(|guess| Own {
                answer: guess.answer,
                points: guess.points,
                gets: ended.map(|ended| ended.gets.get(&user_id).copied().unwrap_or(0)),
            }),
            away_seconds_left: self.away_since.map(|since| left(since + AWAY)),
            ended: ended.map(|ended| ShownEnd {
                why: ended.why,
                by: ended.by,
                right: ended.right,
                returned: ended.returned,
                best: (took_part && ended.why == Why::Settled).then(|| Arc::clone(&ended.best)),
            }),
        }
    }
}

/// What a guess did.
#[derive(Debug, PartialEq)]
pub enum Guessed {
    First,
    /// Nobody else may notice this.
    Changed,
    Same,
}

/// What each person who was right gets, with what they put in. Everything goes to them, in
/// proportion to that. `None` if nobody can have a share, so everyone gets theirs back.
fn share_out(guesses: &BTreeMap<Uuid, Guess>, right: usize) -> Option<BTreeMap<Uuid, u64>> {
    let all: u64 = guesses.values().map(|guess| guess.points).sum();
    let winners = guesses.iter().filter(|(_, guess)| guess.answer == right);
    let theirs: u64 = winners.clone().map(|(_, guess)| guess.points).sum();
    if theirs == 0 {
        return None;
    }
    // `all` is at least `theirs`, so rounding down never leaves someone less than they put in.
    let share = |points: u64| (u128::from(points) * u128::from(all) / u128::from(theirs)) as u64;
    Some(winners.map(|(user_id, guess)| (*user_id, share(guess.points))).collect())
}

/// The points that people have until the next morning.
#[derive(Default)]
pub struct Evening {
    /// By server, only for people who guessed. Everyone else has as many as at the start.
    points: HashMap<Uuid, HashMap<Uuid, u64>>,
    /// By channel, so that nobody learns from the list that someone guessed in a channel that
    /// they can't see.
    gained: HashMap<Uuid, HashMap<Uuid, i64>>,
}

impl Evening {
    pub fn is_unused(&self) -> bool {
        self.points.is_empty() && self.gained.is_empty()
    }

    fn points_mut(&mut self, server_id: Uuid, user_id: Uuid) -> &mut u64 {
        self.points.entry(server_id).or_default().entry(user_id).or_insert(START)
    }

    /// What everyone in this server has left, if it is not as at the start.
    pub fn all(&self, server_id: Uuid) -> HashMap<Uuid, u64> {
        self.points.get(&server_id).cloned().unwrap_or_default()
    }

    fn note(&mut self, channel_id: Uuid, user_id: Uuid, gained: i64) {
        *self.gained.entry(channel_id).or_default().entry(user_id).or_default() += gained;
    }

    fn best(&self, channel_id: Uuid) -> Arc<[Best]> {
        let all = self.gained.get(&channel_id).into_iter().flatten();
        let mut best: Vec<Best> =
            all.map(|(user_id, gained)| Best { user_id: *user_id, gained: *gained }).collect();
        best.sort_by_key(|one| (std::cmp::Reverse(one.gained), one.user_id));
        best.into()
    }

    pub fn forget(&mut self, user_id: Uuid) {
        self.points.values_mut().for_each(|people| _ = people.remove(&user_id));
        self.gained.values_mut().for_each(|people| _ = people.remove(&user_id));
    }
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    use super::*;

    struct Scene {
        prediction: Prediction,
        evening: Evening,
        now: Instant,
    }

    fn typed(answers: &[&str]) -> Vec<String> {
        answers.iter().map(|answer| (*answer).to_owned()).collect()
    }

    fn scene(seconds: Option<u64>) -> Scene {
        let (server_id, channel_id) = (Uuid::new_v4(), Uuid::new_v4());
        let place = Place { server_id, channel_id, in_call: true, stream_id: None };
        let asked = check("Who wins?", &typed(&["Red", "Blue", "Nobody"]), seconds).unwrap();
        let now = Instant::now();
        let prediction = Prediction::new(asked, place, Uuid::new_v4(), now);
        Scene { prediction, evening: Evening::default(), now }
    }

    impl Scene {
        fn guess(&mut self, who: Uuid, answer: usize, points: u64) -> Result<Guessed> {
            self.prediction.guess(who, answer, points, &mut self.evening)
        }

        fn left(&self, who: Uuid) -> u64 {
            let all = self.evening.all(self.prediction.place.server_id);
            all.get(&who).copied().unwrap_or(START)
        }

        fn seen_by(&self, who: Uuid) -> Value {
            let shown = self.prediction.seen_by(who, self.left(who), self.now);
            serde_json::to_value(shown).unwrap()
        }

        fn settle(&mut self, right: usize) {
            self.prediction.close();
            self.prediction.settle(right, &mut self.evening).unwrap();
        }

        /// The same people ask again on the same evening.
        fn again(&mut self) {
            let asked = check("And now?", &typed(&["Red", "Blue"]), None).unwrap();
            let old = &self.prediction;
            self.prediction = Prediction::new(asked, old.place, old.started_by, self.now);
        }
    }

    fn people<const N: usize>() -> [Uuid; N] {
        std::array::from_fn(|n| Uuid::from_u128(n as u128 + 1))
    }

    #[test]
    fn the_question_is_checked() {
        let answers = |answers: &[&str]| check("Who?", &typed(answers), None).is_ok();
        assert!(!answers(&["one"]));
        assert!(answers(&["one", "two"]));
        assert!(answers(&["1", "2", "3", "4", "5", "6"]));
        assert!(!answers(&["1", "2", "3", "4", "5", "6", "7"]));
        assert!(!answers(&["Red", " red "]));
        assert!(!answers(&["one", " "]));
        assert!(answers(&["one", &"x".repeat(60)]));
        assert!(!answers(&["one", &"x".repeat(61)]));
        let two = typed(&["one", "two"]);
        assert!(check(&"x".repeat(120), &two, Some(10)).is_ok());
        assert!(check(&"x".repeat(121), &two, None).is_err());
        assert!(check("", &two, None).is_err());
        assert!(check("Who?", &two, Some(600)).is_ok());
        assert!(check("Who?", &two, Some(9)).is_err());
        assert!(check("Who?", &two, Some(601)).is_err());
    }

    #[test]
    fn until_it_closes_nobody_learns_what_others_chose() {
        let mut s = scene(Some(60));
        let [ann, bob, cat] = people();
        let asker = s.prediction.started_by;
        s.guess(ann, 0, 25).unwrap();
        s.guess(bob, 1, 40).unwrap();
        for who in [ann, bob, cat, asker] {
            let seen = s.seen_by(who);
            assert_eq!(
                seen["answers"],
                json!([{ "text": "Red" }, { "text": "Blue" }, { "text": "Nobody" }])
            );
            assert_eq!((&seen["guessed"], &seen["closed"]), (&json!(2), &json!(false)));
            // Nobody else is even named.
            let whole = seen.to_string();
            for other in [ann, bob, cat].iter().filter(|other| **other != who) {
                assert!(!whole.contains(&other.to_string()), "{whole}");
            }
        }
        assert_eq!(s.seen_by(ann)["own"], json!({ "answer": 0, "points": 25 }));
        assert_eq!(
            (&s.seen_by(ann)["points"], &s.seen_by(cat)["points"]),
            (&json!(75), &json!(100))
        );
        // Whoever asked and whoever did not guess are sent the same.
        let (mut asker_sees, cat_sees) = (s.seen_by(asker), s.seen_by(cat));
        asker_sees["started_by"] = cat_sees["started_by"].clone();
        assert_eq!(asker_sees, cat_sees);
        assert!(asker_sees["own"].is_null());

        s.prediction.close();
        for who in [ann, bob, cat, asker] {
            let seen = s.seen_by(who);
            assert_eq!(seen["answers"][1], json!({ "text": "Blue", "points": 40, "people": 1 }));
            assert_eq!(seen["answers"][2], json!({ "text": "Nobody", "points": 0, "people": 0 }));
            assert!(!seen.to_string().contains(&(if who == ann { bob } else { ann }).to_string()));
        }
    }

    #[test]
    fn calling_it_off_early_tells_nobody_the_sums() {
        let mut s = scene(None);
        let [ann, bob] = people();
        s.guess(ann, 0, 25).unwrap();
        s.prediction.call_off(Why::CalledOff, Some(s.prediction.started_by), &mut s.evening);
        let seen = s.seen_by(bob);
        assert_eq!(seen["answers"][0], json!({ "text": "Red" }));
        let by = s.prediction.started_by;
        assert_eq!(seen["ended"], json!({ "why": "called_off", "by": by, "returned": true }));
        assert_eq!(s.seen_by(ann)["own"], json!({ "answer": 0, "points": 25, "gets": 25 }));
        assert_eq!(s.left(ann), 100);
    }

    #[test]
    fn a_guess_can_change_and_never_costs_more_than_there_is() {
        let mut s = scene(None);
        let [ann, bob] = people();
        assert!(s.guess(ann, 0, 101).is_err());
        assert!(s.guess(ann, 3, 10).is_err());
        assert_eq!(s.prediction.guesses.len(), 0);
        assert_eq!(s.guess(ann, 0, 100).unwrap(), Guessed::First);
        assert_eq!(s.left(ann), 0);
        // What is already on it counts.
        assert_eq!(s.guess(ann, 1, 60).unwrap(), Guessed::Changed);
        assert_eq!(s.guess(ann, 1, 60).unwrap(), Guessed::Same);
        assert!(s.guess(ann, 1, 101).is_err());
        assert_eq!((s.left(ann), s.prediction.guesses[&ann].points), (40, 60));
        assert!(s.guess(ann, 1, u64::MAX).is_err());
        let asker = s.prediction.started_by;
        assert!(matches!(s.guess(asker, 0, 0), Err(Error::Forbidden(_))));
        s.prediction.close();
        assert!(s.guess(bob, 0, 10).is_err() && s.guess(ann, 0, 10).is_err());
        assert_eq!((s.left(ann), s.left(bob)), (40, 100));
    }

    #[test]
    fn everything_goes_to_those_who_were_right() {
        let mut s = scene(None);
        let [ann, bob, cat, dan] = people();
        for (who, answer, points) in [(ann, 1, 25), (bob, 1, 75), (cat, 0, 60), (dan, 2, 40)] {
            s.guess(who, answer, points).unwrap();
        }
        s.settle(1);
        // As in the drawings: 200 points in all, and 100 on the right answer.
        assert_eq!([ann, bob, cat, dan].map(|who| s.left(who)), [125, 175, 40, 60]);
        assert_eq!(s.seen_by(ann)["own"]["gets"], 50);
        assert_eq!(s.seen_by(cat)["own"]["gets"], 0);
        let best = json!([
            { "user_id": bob, "gained": 75 }, { "user_id": ann, "gained": 25 },
            { "user_id": dan, "gained": -40 }, { "user_id": cat, "gained": -60 },
        ]);
        let ended = &s.seen_by(dan)["ended"];
        assert_eq!((&ended["right"], &ended["returned"]), (&json!(1), &json!(false)));
        assert_eq!(ended["best"], best);
        assert_eq!(s.seen_by(s.prediction.started_by)["ended"]["best"], best);
        // Only who took part gets the names.
        assert!(s.seen_by(Uuid::new_v4())["ended"].get("best").is_none());

        // It adds up over the evening.
        s.again();
        s.guess(cat, 0, 40).unwrap();
        s.guess(ann, 1, 20).unwrap();
        s.settle(0);
        assert_eq!((s.left(cat), s.left(ann)), (60, 105));
        assert_eq!(s.seen_by(cat)["ended"]["best"][1], json!({ "user_id": ann, "gained": 5 }));
    }

    #[test]
    fn nobody_who_was_right_gets_less_than_they_put_in() {
        for (right, wrong) in
            [(vec![1, 1, 1], 1), (vec![33, 33, 34], 7), (vec![99, 1], 50), (vec![7], 0)]
        {
            let mut guesses: BTreeMap<Uuid, Guess> = BTreeMap::new();
            for points in &right {
                guesses.insert(Uuid::new_v4(), Guess { answer: 0, points: *points });
            }
            guesses.insert(Uuid::new_v4(), Guess { answer: 1, points: wrong });
            let shares = share_out(&guesses, 0).unwrap();
            assert_eq!(shares.len(), right.len());
            assert!(shares.iter().all(|(who, share)| *share >= guesses[who].points));
            let all: u64 = right.iter().sum::<u64>() + wrong;
            let left_over = all - shares.values().sum::<u64>();
            assert!(left_over < right.len() as u64, "only parts of a point are lost");
        }
        let most = BTreeMap::from([(Uuid::new_v4(), Guess { answer: 0, points: u64::MAX / 2 })]);
        assert_eq!(share_out(&most, 0).unwrap().into_values().sum::<u64>(), u64::MAX / 2);
    }

    #[test]
    fn everyone_gets_theirs_back_if_nobody_can_have_a_share() {
        let mut s = scene(None);
        let [ann, bob] = people();
        s.guess(ann, 0, 25).unwrap();
        s.guess(bob, 1, 100).unwrap();
        s.settle(2);
        assert_eq!((s.left(ann), s.left(bob)), (100, 100));
        assert_eq!(s.seen_by(ann)["ended"]["returned"], true);

        // Without points, someone can guess and be right, but has no share of anything.
        s.again();
        s.guess(bob, 0, 100).unwrap();
        s.guess(ann, 1, 10).unwrap();
        s.settle(1);
        s.again();
        assert_eq!(s.left(bob), 0);
        s.guess(bob, 0, 0).unwrap();
        s.guess(ann, 1, 30).unwrap();
        s.settle(0);
        let seen = s.seen_by(bob);
        assert_eq!((&seen["own"]["gets"], &seen["ended"]["returned"]), (&json!(0), &json!(true)));
        assert_eq!(s.left(ann), 200);
    }

    #[test]
    fn it_can_only_be_settled_once_closed() {
        let mut s = scene(Some(60));
        assert!(s.prediction.settle(0, &mut s.evening).is_err());
        assert!(!s.prediction.close_in_time(s.now + Duration::from_secs(59)));
        assert_eq!(s.seen_by(Uuid::new_v4())["seconds_left"], 60);
        assert!(s.prediction.close_in_time(s.now + Duration::from_secs(60)));
        assert!(
            !s.prediction.close_in_time(s.now + Duration::from_secs(61)) && !s.prediction.close()
        );
        assert!(s.seen_by(Uuid::new_v4())["seconds_left"].is_null());
        assert!(s.prediction.settle(3, &mut s.evening).is_err() && !s.prediction.is_over());
        s.prediction.settle(0, &mut s.evening).unwrap();
        assert!(s.prediction.is_over());
    }

    #[test]
    fn whoever_asked_has_ten_minutes_to_come_back() {
        let mut s = scene(Some(60));
        let at = |second| s.now + Duration::from_secs(second);
        // It closes by itself, so nobody misses them before.
        assert!(!s.prediction.notice_asker(false, at(10)));
        s.prediction.close_in_time(at(60));
        assert!(s.prediction.notice_asker(false, at(60)));
        assert!(!s.prediction.notice_asker(false, at(61)));
        assert!(s.prediction.notice_asker(true, at(600)));
        assert!(!s.prediction.is_abandoned(at(5000)));
        assert!(s.prediction.notice_asker(false, at(1000)));
        assert!(!s.prediction.is_abandoned(at(1599)));
        assert!(s.prediction.is_abandoned(at(1600)));
        let shown = s.prediction.seen_by(Uuid::new_v4(), 100, at(1020));
        assert_eq!(shown.away_seconds_left, Some(580));

        // Nobody else could close this one.
        let mut s = scene(None);
        assert!(s.prediction.notice_asker(false, s.now));
        assert!(s.prediction.is_abandoned(s.now + AWAY));
    }

    #[test]
    fn a_deleted_account_leaves_nothing() {
        let mut s = scene(None);
        let [ann, bob] = people();
        s.guess(ann, 0, 25).unwrap();
        s.guess(bob, 0, 25).unwrap();
        s.settle(0);
        s.evening.forget(ann);
        assert_eq!((s.left(ann), s.evening.best(s.prediction.place.channel_id).len()), (100, 1));
        s.again();
        s.guess(bob, 0, 25).unwrap();
        assert!(s.prediction.forget(bob) && !s.prediction.forget(bob));
    }
}
