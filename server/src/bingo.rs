//! The rules of bingo: everyone has a card of their own and marks what happened. Knows nothing of
//! calls or connections.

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

const MOST_THINGS: usize = 100;
/// So that each one fits its field.
const THING_CHARS: usize = 40;
const TITLE_CHARS: usize = 40;
/// How long only the judge can say whether a line counts, once they are gone.
const KEPT: Duration = Duration::from_secs(60);

const NO_CARD: Error = Error::Conflict("You have no card.");

/// As it comes from whoever deals the cards. It is not `Debug`, so that nothing that people
/// wrote can end up in a log.
#[derive(Deserialize)]
pub struct Written {
    #[serde(default)]
    title: String,
    /// How many fields a card is wide and high.
    size: usize,
    things: Vec<String>,
}

/// Marks of one person that are new or taken back, by the place of the thing in the list.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Marks {
    /// For which cards they are, because an app may send them late.
    deal: u32,
    #[serde(default)]
    set: Vec<usize>,
    #[serde(default)]
    clear: Vec<usize>,
}

#[derive(Clone)]
struct Card {
    /// Places in the list of things, row by row.
    fields: Vec<usize>,
    /// Also places in the list of things.
    marked: HashSet<usize>,
    /// Lines that did not count, so that another full one is shown first.
    refused: Vec<Vec<usize>>,
}

#[derive(Clone)]
struct Called {
    user_id: Uuid,
    line: Vec<usize>,
}

#[derive(Clone)]
pub struct Bingo {
    title: String,
    size: usize,
    things: Arc<[String]>,
    /// Counts how often the cards were dealt.
    deal: u32,
    /// Also of people who left, so that nobody can tell from the numbers what those had marked.
    cards: HashMap<Uuid, Card>,
    /// Who is in the call.
    here: HashSet<Uuid>,
    /// Who else can play, because they watch the stream or stream it.
    watching: HashSet<Uuid>,
    /// Says whether a line counts. At first this is whoever dealt the cards.
    judge: Uuid,
    /// Since when the judge is not there.
    gone: Option<Instant>,
    /// Lines that nobody has judged yet, in the order in which they came.
    called: Vec<Called>,
    /// In the order in which they won.
    winners: Vec<Uuid>,
}

/// Bingo as one person may see it.
#[derive(Serialize)]
pub struct Shown {
    title: String,
    size: usize,
    deal: u32,
    /// How many things are in the list.
    count: usize,
    judge: Uuid,
    /// How long until someone else can be the judge, if they are gone.
    #[serde(skip_serializing_if = "Option::is_none")]
    kept_seconds: Option<u64>,
    /// How many people have a card and are there, in the call or watching the stream.
    playing: usize,
    /// Who of them is in the call. Only for the people in it.
    #[serde(skip_serializing_if = "Option::is_none")]
    players: Option<Vec<Uuid>>,
    /// The whole list, only for people with a card and for the judge.
    #[serde(skip_serializing_if = "Option::is_none")]
    things: Option<Vec<Thing>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    your_card: Option<ShownCard>,
    called: Vec<ShownCall>,
    winners: Vec<Uuid>,
}

/// With how many people marked it, and never who.
#[derive(Clone, Debug, PartialEq, Serialize)]
struct Thing {
    text: String,
    marks: usize,
}

#[derive(Debug, PartialEq, Serialize)]
struct ShownCard {
    /// Places in the list of things, row by row.
    fields: Vec<usize>,
    /// For each field.
    marked: Vec<bool>,
    /// Whether "Bingo!" can be pressed.
    has_line: bool,
}

#[derive(Debug, PartialEq, Serialize)]
struct ShownCall {
    user_id: Uuid,
    line: Vec<Thing>,
}

impl fmt::Debug for Bingo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Bingo")
    }
}

impl fmt::Debug for Shown {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Shown")
    }
}

impl Card {
    fn shuffled(size: usize, things: usize) -> Self {
        let fields = rand::seq::index::sample(&mut rand::rng(), things, size * size).into_vec();
        Self { fields, marked: HashSet::new(), refused: Vec::new() }
    }

    /// Of those that are full, one that was not refused before if there is one.
    fn full_line(&self, size: usize) -> Option<Vec<usize>> {
        let line = |start: usize, step: usize| -> Vec<usize> {
            (0..size).map(|n| self.fields[start + n * step]).collect()
        };
        let mut lines: Vec<_> = (0..size).map(|row| line(row * size, 1)).collect();
        lines.extend((0..size).map(|column| line(column, size)));
        lines.extend([line(0, size + 1), line(size - 1, size - 1)]);
        lines.retain(|line| line.iter().all(|thing| self.marked.contains(thing)));
        lines.sort_by_key(|line| self.refused.contains(line));
        lines.into_iter().next()
    }
}

impl Bingo {
    /// Whoever deals gets a card at once. Everyone else has to ask for one.
    pub fn deal(user_id: Uuid, written: Written, here: HashSet<Uuid>) -> Result<Self> {
        let Written { title, size, things } = written;
        if !(3..=5).contains(&size) {
            return invalid("A card is 3 by 3, 4 by 4 or 5 by 5.");
        }
        let (enough, found) = (size * size, things.len());
        if found < enough {
            return invalid(format!("{size} by {size} needs {enough} things. There are {found}."));
        }
        text::at_most("The number of things", found, MOST_THINGS)?;
        let title = text::line("The title", &title, TITLE_CHARS)?;
        let things = things
            .iter()
            .map(|thing| text::name("One of the things", thing, THING_CHARS))
            .collect::<Result<Arc<[String]>>>()?;
        let mut seen = HashSet::new();
        // Nobody could say how many marked the same.
        if !things.iter().all(|thing| seen.insert(thing.to_lowercase())) {
            return Err(Error::Conflict("Something is in the list twice."));
        }
        let mut bingo = Self {
            title,
            size,
            things,
            deal: 1,
            cards: HashMap::new(),
            here,
            watching: HashSet::new(),
            judge: user_id,
            gone: None,
            called: Vec::new(),
            winners: Vec::new(),
        };
        bingo.give_card(user_id);
        Ok(bingo)
    }

    /// Gives someone a card, if they have none yet. Answers whether that changed anything, as all
    /// of these do.
    pub fn give_card(&mut self, user_id: Uuid) -> bool {
        if self.cards.contains_key(&user_id) {
            return false;
        }
        let card = Card::shuffled(self.size, self.things.len());
        self.cards.insert(user_id, card);
        if !self.here.contains(&user_id) {
            self.watching.insert(user_id);
        }
        true
    }

    pub fn mark(&mut self, user_id: Uuid, marks: &Marks) -> Result<bool> {
        let card = self.cards.get_mut(&user_id).ok_or(NO_CARD)?;
        if marks.deal != self.deal {
            return Err(Error::Conflict("There are new cards."));
        }
        if !marks.set.iter().chain(&marks.clear).all(|thing| card.fields.contains(thing)) {
            return invalid("That is not on your card.");
        }
        let before = card.marked.clone();
        card.marked.extend(&marks.set);
        card.marked.retain(|thing| !marks.clear.contains(thing));
        Ok(card.marked != before)
    }

    /// Shows a full line of theirs to everyone.
    pub fn call(&mut self, user_id: Uuid) -> Result<bool> {
        let card = self.cards.get(&user_id).ok_or(NO_CARD)?;
        if self.winners.contains(&user_id) {
            return Err(Error::Conflict("You have won already."));
        }
        if self.is_waiting(user_id) {
            return Ok(false);
        }
        let line = card.full_line(self.size).ok_or(Error::Conflict("You have no full line."))?;
        self.called.push(Called { user_id, line });
        Ok(true)
    }

    /// Says whether the line of `caller` counts, which has to be the first one that waits.
    pub fn judge(&mut self, user_id: Uuid, caller: Uuid, counts: bool) -> Result<bool> {
        self.require_judge(user_id)?;
        if self.called.first().is_none_or(|first| first.user_id != caller) {
            return Err(Error::Conflict("Somebody was faster."));
        }
        let Called { line, .. } = self.called.remove(0);
        if counts {
            self.winners.push(caller);
        } else if let Some(card) = self.cards.get_mut(&caller)
            && !card.refused.contains(&line)
        {
            card.refused.push(line);
        }
        Ok(true)
    }

    /// Makes someone else in the call the judge, once the last one is gone for long enough.
    pub fn take_over(&mut self, user_id: Uuid, now: Instant) -> Result<bool> {
        if !self.here.contains(&user_id) {
            return Err(Error::Conflict("Only people in the call can do that."));
        }
        let is_free = self.gone.is_some_and(|gone| now.saturating_duration_since(gone) >= KEPT);
        if !is_free {
            return Err(Error::Conflict("Someone else says whether a line counts."));
        }
        self.judge = user_id;
        self.gone = None;
        Ok(true)
    }

    /// Starts again from the same list, with new cards for everyone who has one.
    pub fn deal_again(&mut self, user_id: Uuid) -> Result<bool> {
        self.require_judge(user_id)?;
        self.deal += 1;
        self.called.clear();
        self.winners.clear();
        for card in self.cards.values_mut() {
            *card = Card::shuffled(self.size, self.things.len());
        }
        Ok(true)
    }

    pub fn is_judge(&self, user_id: Uuid) -> bool {
        self.judge == user_id
    }

    /// Notices who is in the call, and who watches the stream if it is for them too.
    pub fn follow(&mut self, here: &HashSet<Uuid>, watching: &HashSet<Uuid>, now: Instant) -> bool {
        let before = (self.playing(), self.gone.is_some());
        let changed = self.here != *here;
        self.here.clone_from(here);
        self.watching.clone_from(watching);
        self.gone = if self.is_there(&self.judge) { None } else { self.gone.or(Some(now)) };
        changed || before != (self.playing(), self.gone.is_some())
    }

    /// Takes out everything about someone whose account was deleted.
    pub fn forget(&mut self, user_id: Uuid) -> bool {
        self.called.retain(|one| one.user_id != user_id);
        self.winners.retain(|one| *one != user_id);
        self.cards.remove(&user_id).is_some()
    }

    fn is_there(&self, user_id: &Uuid) -> bool {
        self.here.contains(user_id) || self.watching.contains(user_id)
    }

    /// How many people have a card and are there.
    fn playing(&self) -> usize {
        self.cards.keys().filter(|one| self.is_there(one)).count()
    }

    /// The only way to what is in it, so that nobody is sent more than they may see.
    pub fn seen_by(&self, user_id: Uuid, now: Instant) -> Shown {
        let card = self.cards.get(&user_id);
        let may_read = card.is_some() || self.is_judge(user_id);
        let can_call = !self.winners.contains(&user_id) && !self.is_waiting(user_id);
        Shown {
            title: self.title.clone(),
            size: self.size,
            deal: self.deal,
            count: self.things.len(),
            judge: self.judge,
            kept_seconds: self
                .gone
                .map(|gone| (gone + KEPT).saturating_duration_since(now).as_secs()),
            playing: self.playing(),
            players: self.here.contains(&user_id).then(|| {
                self.cards.keys().filter(|one| self.here.contains(one)).copied().collect()
            }),
            things: may_read.then(|| (0..self.things.len()).map(|n| self.thing(n)).collect()),
            your_card: card.map(|card| ShownCard {
                fields: card.fields.clone(),
                marked: card.fields.iter().map(|thing| card.marked.contains(thing)).collect(),
                has_line: can_call && card.full_line(self.size).is_some(),
            }),
            called: self
                .called
                .iter()
                .map(|one| ShownCall {
                    user_id: one.user_id,
                    line: one.line.iter().map(|thing| self.thing(*thing)).collect(),
                })
                .collect(),
            winners: self.winners.clone(),
        }
    }

    fn thing(&self, at: usize) -> Thing {
        let marks = self.cards.values().filter(|card| card.marked.contains(&at)).count();
        Thing { text: self.things[at].clone(), marks }
    }

    fn is_waiting(&self, user_id: Uuid) -> bool {
        self.called.iter().any(|one| one.user_id == user_id)
    }

    fn require_judge(&self, user_id: Uuid) -> Result<()> {
        if !self.is_judge(user_id) {
            return Err(Error::Forbidden("Someone else says whether a line counts."));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn written(size: usize, things: usize) -> Written {
        let things = (0..things).map(|n| format!("thing {n}")).collect();
        Written { title: "Bad films".into(), size, things }
    }

    struct Scene {
        bingo: Bingo,
        ann: Uuid,
        bob: Uuid,
        cat: Uuid,
        start: Instant,
    }

    /// Ann dealt cards of 3 by 3 from 12 things. Bob has one too, and Cat only looks on.
    fn scene() -> Scene {
        let [ann, bob, cat] = [(); 3].map(|()| Uuid::new_v4());
        let mut bingo = Bingo::deal(ann, written(3, 12), [ann, bob, cat].into()).unwrap();
        assert!(bingo.give_card(bob));
        Scene { bingo, ann, bob, cat, start: Instant::now() }
    }

    impl Scene {
        fn card(&self, person: Uuid) -> ShownCard {
            self.see(person).your_card.unwrap()
        }

        fn see(&self, person: Uuid) -> Shown {
            self.bingo.seen_by(person, self.start)
        }

        fn marks(&self, person: Uuid) -> Vec<usize> {
            self.see(person).things.unwrap().iter().map(|thing| thing.marks).collect()
        }

        /// Marks these places on the card, or takes the marks back.
        fn mark(&mut self, person: Uuid, places: &[usize], is_set: bool) -> bool {
            let fields = self.card(person).fields;
            let things = places.iter().map(|place| fields[*place]).collect();
            let (set, clear) = if is_set { (things, vec![]) } else { (vec![], things) };
            self.bingo.mark(person, &Marks { deal: self.bingo.deal, set, clear }).unwrap()
        }
    }

    #[test]
    fn a_list_needs_enough_different_things_for_a_card() {
        let deal = |written| Bingo::deal(Uuid::new_v4(), written, HashSet::new());
        for (size, enough) in [(3, 9), (4, 16), (5, 25)] {
            assert!(deal(written(size, enough)).is_ok());
            assert!(deal(written(size, enough - 1)).is_err());
        }
        assert!(deal(written(2, 50)).is_err());
        assert!(deal(written(6, 50)).is_err());
        assert!(deal(written(3, 100)).is_ok());
        assert!(deal(written(3, 101)).is_err());

        let with = |thing: &str| {
            let mut new = written(3, 9);
            new.things.push(thing.into());
            deal(new)
        };
        assert!(with(&"x".repeat(40)).is_ok());
        assert!(with(&"x".repeat(41)).is_err());
        assert!(with(" ").is_err());
        assert!(with("Thing 3 ").is_err(), "there already");
        let long = Written { title: "x".repeat(41), ..written(3, 9) };
        assert!(deal(long).is_err());
        assert!(deal(Written { title: String::new(), ..written(3, 9) }).is_ok());
    }

    #[test]
    fn everyone_who_asks_gets_a_shuffled_card_of_their_own() {
        let mut s = scene();
        let ann = s.card(s.ann);
        assert_eq!(ann.marked, [false; 9]);
        let different: HashSet<_> = ann.fields.iter().collect();
        assert_eq!(different.len(), 9);
        assert!(ann.fields.iter().all(|thing| *thing < 12));
        // The chance that two of 50 are the same is about 1 in 60,000.
        let mut cards = HashSet::new();
        for _ in 0..50 {
            let person = Uuid::new_v4();
            assert!(s.bingo.give_card(person));
            assert!(cards.insert(s.card(person).fields));
        }
        // Asking twice keeps the card and its marks.
        s.mark(s.bob, &[4], true);
        let before = s.card(s.bob);
        assert!(!s.bingo.give_card(s.bob));
        assert_eq!(s.card(s.bob), before);
    }

    #[test]
    fn someone_without_a_card_sees_neither_the_list_nor_a_card() {
        let s = scene();
        let seen = s.see(s.cat);
        assert!(seen.things.is_none() && seen.your_card.is_none());
        assert_eq!((seen.count, seen.size, seen.judge), (12, 3, s.ann));
        assert_eq!(HashSet::from_iter(seen.players.unwrap()), HashSet::from([s.ann, s.bob]));
    }

    #[test]
    fn others_learn_only_how_many_marked_a_thing() {
        let mut s = scene();
        assert!(s.mark(s.bob, &[0, 1], true));
        assert!(!s.mark(s.bob, &[0], true), "marked already");
        let things = s.card(s.bob).fields;
        let expected: Vec<usize> = (0..12).map(|n| usize::from(things[..2].contains(&n))).collect();
        assert_eq!(s.marks(s.ann), expected);
        assert_eq!(s.card(s.ann).marked, [false; 9]);
        assert_eq!(s.card(s.bob).marked[..3], [true, true, false]);
        // What Ann is sent has Bob only as one of the players.
        let sent = serde_json::to_string(&s.see(s.ann)).unwrap();
        assert_eq!(sent.matches(&s.bob.to_string()).count(), 1);

        assert!(s.mark(s.bob, &[0, 1], false));
        assert!(!s.mark(s.bob, &[0], false));
        assert_eq!(s.marks(s.ann), [0; 12]);
    }

    #[test]
    fn the_marks_of_someone_who_left_still_count() {
        let mut s = scene();
        s.mark(s.bob, &[0], true);
        let before = s.marks(s.ann);
        assert!(s.bingo.follow(&[s.ann, s.cat].into(), &HashSet::new(), s.start));
        assert_eq!(s.see(s.ann).players.unwrap(), [s.ann]);
        assert_eq!(s.see(s.ann).playing, 1);
        assert_eq!(s.marks(s.ann), before);
        // Back again, with the same card.
        assert!(s.bingo.follow(&[s.ann, s.bob].into(), &HashSet::new(), s.start));
        assert!(s.card(s.bob).marked[0]);
    }

    #[test]
    fn a_mark_must_be_on_the_card() {
        let mut s = scene();
        let fields = s.card(s.bob).fields;
        let missing = (0..12).find(|thing| !fields.contains(thing)).unwrap();
        let mut mark = |person, deal, set: &[usize], clear: &[usize]| {
            s.bingo.mark(person, &Marks { deal, set: set.into(), clear: clear.into() })
        };
        assert!(mark(s.bob, 1, &[missing], &[]).is_err());
        assert!(mark(s.bob, 1, &[], &[usize::MAX]).is_err());
        assert!(mark(s.bob, 1, &[fields[0], missing], &[]).is_err());
        assert!(mark(s.cat, 1, &[], &[]).is_err(), "no card");
        assert!(mark(s.bob, 2, &[fields[0]], &[]).is_err(), "not those cards");
        // A refusal changes nothing.
        assert_eq!(s.card(s.bob).marked, [false; 9]);
    }

    #[test]
    fn lines_go_across_down_and_from_corner_to_corner() {
        let lines = [
            [0, 1, 2],
            [3, 4, 5],
            [6, 7, 8],
            [0, 3, 6],
            [1, 4, 7],
            [2, 5, 8],
            [0, 4, 8],
            [2, 4, 6],
        ];
        for places in lines {
            let mut s = scene();
            s.mark(s.bob, &places[..2], true);
            assert!(!s.card(s.bob).has_line);
            assert!(s.bingo.call(s.bob).is_err());
            s.mark(s.bob, &places[2..], true);
            assert!(s.card(s.bob).has_line);
            assert!(s.bingo.call(s.bob).unwrap(), "{places:?}");
        }
        let mut s = scene();
        s.mark(s.bob, &[0, 1, 5, 6], true);
        assert!(s.bingo.call(s.bob).is_err(), "no line");
        assert!(s.bingo.call(s.cat).is_err(), "no card");
        // On a larger card too.
        let ann = s.ann;
        s.bingo = Bingo::deal(ann, written(5, 25), [ann].into()).unwrap();
        s.mark(ann, &[4, 8, 12, 16], true);
        assert!(!s.card(ann).has_line);
        s.mark(ann, &[20], true);
        assert!(s.card(ann).has_line);
    }

    #[test]
    fn a_full_line_is_a_secret_until_it_is_called() {
        let mut s = scene();
        // One mark more than the line has.
        s.mark(s.bob, &[0, 1, 2, 4], true);
        assert!(s.see(s.ann).called.is_empty() && !s.card(s.ann).has_line);
        s.bingo.call(s.bob).unwrap();
        assert!(!s.bingo.call(s.bob).unwrap(), "it waits already");
        let fields = s.card(s.bob).fields;
        let line: Vec<Thing> = fields[..3]
            .iter()
            .map(|thing| Thing { text: format!("thing {thing}"), marks: 1 })
            .collect();
        // Also for someone without a card, and nothing but the line.
        for person in [s.ann, s.cat] {
            assert_eq!(s.see(person).called, [ShownCall { user_id: s.bob, line: line.clone() }]);
        }
        assert!(s.see(s.cat).things.is_none());
    }

    #[test]
    fn the_judge_says_whether_a_line_counts() {
        let mut s = scene();
        for person in [s.bob, s.ann] {
            s.mark(person, &[0, 1, 2], true);
            s.bingo.call(person).unwrap();
        }
        assert!(s.bingo.judge(s.bob, s.bob, true).is_err(), "not the judge");
        assert!(s.bingo.judge(s.ann, s.ann, true).is_err(), "Bob was first");
        assert!(s.bingo.judge(s.ann, s.bob, false).unwrap());
        assert!(s.bingo.judge(s.ann, s.bob, false).is_err(), "pressed twice");
        assert_eq!(s.card(s.bob).marked[..3], [true; 3], "the card stays");
        assert!(s.bingo.judge(s.ann, s.ann, true).unwrap());
        assert_eq!(s.see(s.bob).winners, [s.ann]);
        assert!(s.see(s.bob).called.is_empty());
        // Whoever has won is done, and the others go on for the second place.
        assert!(s.bingo.call(s.ann).is_err());
        assert!(!s.card(s.ann).has_line);
        s.bingo.call(s.bob).unwrap();
        s.bingo.judge(s.ann, s.bob, true).unwrap();
        assert_eq!(s.see(s.cat).winners, [s.ann, s.bob]);
    }

    #[test]
    fn after_a_line_that_did_not_count_another_one_comes_first() {
        let mut s = scene();
        s.mark(s.bob, &[0, 1, 2], true);
        s.bingo.call(s.bob).unwrap();
        s.bingo.judge(s.ann, s.bob, false).unwrap();
        s.mark(s.bob, &[6, 7, 8], true);
        s.bingo.call(s.bob).unwrap();
        let last = &s.card(s.bob).fields[6..];
        let shown: Vec<String> =
            s.see(s.ann).called[0].line.iter().map(|thing| thing.text.clone()).collect();
        assert_eq!(shown, [0, 1, 2].map(|n| format!("thing {}", last[n])));
    }

    #[test]
    fn someone_else_judges_once_the_judge_is_gone_for_a_minute() {
        let mut s = scene();
        let at = |second| s.start + Duration::from_secs(second);
        let (early, late, back) = (at(69), at(70), at(80));
        assert!(s.bingo.take_over(s.bob, late).is_err(), "Ann is there");
        assert!(s.bingo.follow(&[s.bob, s.cat].into(), &HashSet::new(), at(10)));
        assert!(!s.bingo.follow(&[s.bob, s.cat].into(), &HashSet::new(), at(20)));
        assert_eq!(s.bingo.seen_by(s.bob, at(20)).kept_seconds, Some(50));
        assert!(s.bingo.take_over(s.bob, early).is_err());
        assert!(s.bingo.take_over(s.cat, late).unwrap());
        assert!(s.bingo.take_over(s.bob, late).is_err(), "Cat was faster");
        assert!(s.bingo.is_judge(s.cat) && !s.bingo.is_judge(s.ann));
        let seen = s.bingo.seen_by(s.cat, late);
        assert_eq!((seen.judge, seen.kept_seconds), (s.cat, None));
        assert!(seen.things.is_some(), "the judge can read the list");
        // Ann plays on, but no longer judges.
        assert!(s.bingo.follow(&[s.ann, s.bob, s.cat].into(), &HashSet::new(), back));
        assert_eq!(s.bingo.seen_by(s.ann, back).judge, s.cat);
    }

    #[test]
    fn a_judge_who_comes_back_in_time_stays_the_judge() {
        let mut s = scene();
        s.bingo.follow(&[s.bob].into(), &HashSet::new(), s.start);
        assert!(s.bingo.follow(&[s.ann, s.bob].into(), &HashSet::new(), s.start + KEPT / 2));
        assert_eq!(s.see(s.bob).kept_seconds, None);
        assert!(s.bingo.take_over(s.bob, s.start + KEPT * 2).is_err());
    }

    #[test]
    fn new_cards_start_again_from_the_same_list() {
        let mut s = scene();
        for person in [s.ann, s.bob] {
            s.mark(person, &[0, 1, 2], true);
            s.bingo.call(person).unwrap();
        }
        s.bingo.judge(s.ann, s.ann, true).unwrap();
        let old = s.card(s.bob).fields;
        assert!(s.bingo.deal_again(s.bob).is_err(), "not the judge");
        assert!(s.bingo.deal_again(s.ann).unwrap());
        let seen = s.see(s.bob);
        assert_eq!((seen.deal, seen.count), (2, 12));
        assert!(seen.winners.is_empty() && seen.called.is_empty());
        assert_eq!(s.marks(s.bob), [0; 12]);
        assert!(s.see(s.cat).your_card.is_none());
        // A mark that was for the old card changes nothing on this one.
        assert!(s.bingo.mark(s.bob, &Marks { deal: 1, set: old, clear: vec![] }).is_err());
        s.mark(s.ann, &[0, 1, 2], true);
        assert!(s.bingo.call(s.ann).unwrap(), "she can win again");
    }

    #[test]
    fn whoever_only_watches_plays_without_seeing_who_else_does() {
        let mut s = scene();
        let dan = Uuid::new_v4();
        assert!(s.bingo.give_card(dan));
        // At once, before anyone looked who is there.
        assert_eq!((s.see(s.ann).playing, s.see(dan).playing), (3, 3));
        s.bingo.follow(&[s.ann, s.bob].into(), &[dan].into(), s.start);
        s.mark(dan, &[0, 1, 2], true);
        s.mark(s.bob, &[0], true);
        let seen = s.see(dan);
        assert!(seen.players.is_none() && seen.things.is_some());
        let sent = serde_json::to_string(&seen).unwrap();
        assert!(!sent.contains(&s.bob.to_string()), "{sent}");
        // The people in the call don't see who watches, only how many play.
        let seen = s.see(s.ann);
        assert_eq!((seen.playing, seen.players.as_ref().unwrap().len()), (3, 2));
        let sent = serde_json::to_string(&seen).unwrap();
        assert!(!sent.contains(&dan.to_string()), "{sent}");
        // Until they call.
        s.bingo.call(dan).unwrap();
        assert_eq!(s.see(s.bob).called[0].user_id, dan);
        assert!(s.bingo.judge(s.ann, dan, true).unwrap());
        assert_eq!(s.see(s.bob).winners, [dan]);
    }

    #[test]
    fn only_someone_in_the_call_takes_over() {
        let mut s = scene();
        let dan = Uuid::new_v4();
        s.bingo.give_card(dan);
        s.bingo.follow(&[s.bob].into(), &[dan].into(), s.start);
        assert!(s.bingo.take_over(dan, s.start + KEPT).is_err());
        assert!(s.bingo.take_over(s.bob, s.start + KEPT).unwrap());
    }

    #[test]
    fn whoever_streams_is_there_without_being_in_the_call() {
        let mut s = scene();
        let (none, ann) = (HashSet::new(), HashSet::from([s.ann]));
        s.bingo.follow(&none, &ann, s.start);
        let seen = s.see(s.ann);
        assert_eq!((seen.kept_seconds, seen.playing), (None, 1));
        s.bingo.follow(&none, &none, s.start);
        assert_eq!(s.see(s.ann).kept_seconds, Some(60));
    }

    #[test]
    fn only_people_with_a_card_are_news_when_they_come_or_stop_watching() {
        let mut s = scene();
        let (here, dan) = (HashSet::from([s.ann, s.bob, s.cat]), Uuid::new_v4());
        assert!(!s.bingo.follow(&here, &[dan].into(), s.start));
        s.bingo.give_card(dan);
        s.mark(dan, &[0], true);
        let before = s.marks(s.ann);
        assert!(!s.bingo.follow(&here, &[dan].into(), s.start));
        assert!(s.bingo.follow(&here, &HashSet::new(), s.start));
        assert_eq!(s.see(s.ann).playing, 2);
        assert_eq!(s.marks(s.ann), before);
    }

    #[test]
    fn a_deleted_account_leaves_nothing_behind() {
        let mut s = scene();
        s.bingo.judge = s.cat;
        for person in [s.ann, s.bob] {
            s.mark(person, &[0, 1, 2], true);
            s.bingo.call(person).unwrap();
        }
        s.bingo.judge(s.cat, s.ann, true).unwrap();
        assert!(s.bingo.forget(s.ann) && s.bingo.forget(s.bob));
        assert!(!s.bingo.forget(s.bob));
        let seen = s.see(s.cat);
        assert!(seen.winners.is_empty() && seen.called.is_empty());
        assert_eq!((seen.playing, s.marks(s.cat)), (0, vec![0; 12]));
    }

    #[test]
    fn nothing_that_people_wrote_gets_into_a_log() {
        let s = scene();
        assert_eq!(format!("{:?} {:?}", s.bingo, s.see(s.ann)), "Bingo Shown");
    }
}
