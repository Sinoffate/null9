//! A wheel that chooses one of its entries for everyone in a call. It is a kind of round.

use std::{
    collections::HashSet,
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    error::{Error, Result},
    text,
};

/// How long apps show it turning.
const TURNS: Duration = Duration::from_secs(5);
const ENTRIES: std::ops::RangeInclusive<usize> = 2..=30;
const LONGEST_ENTRY: usize = 60;

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Entry {
    text: String,
    /// The person that it stands for. Two people can have the same name.
    #[serde(skip_serializing_if = "Option::is_none")]
    user_id: Option<Uuid>,
}

/// What someone puts on a wheel.
#[derive(Deserialize)]
#[serde(untagged, deny_unknown_fields)]
pub enum NewEntry {
    Text { text: String },
    Person { user_id: Uuid },
}

#[derive(Clone, Debug)]
pub struct Wheel {
    entries: Vec<Entry>,
    /// Where in `entries` it lands. Known before it turns.
    chosen: usize,
    /// In the order in which they were chosen.
    taken_out: Vec<Entry>,
    spun_at: Instant,
    spins: u32,
}

#[derive(Debug, Serialize)]
pub struct ShownWheel {
    entries: Vec<Entry>,
    chosen: usize,
    taken_out: Vec<Entry>,
    /// Tells a new spin from the same one again.
    spins: u32,
    /// In milliseconds. At 5000, it has landed.
    turned_for: u64,
}

/// Checks what was typed. `name_of` answers for the people who are in the call.
pub fn entries(new: Vec<NewEntry>, name_of: impl Fn(Uuid) -> Option<String>) -> Result<Vec<Entry>> {
    if !ENTRIES.contains(&new.len()) {
        return Err(Error::Invalid("A wheel needs 2 to 30 entries.".into()));
    }
    let entries = new
        .into_iter()
        .map(|entry| match entry {
            NewEntry::Text { text } => {
                Ok(Entry { text: text::name("An entry", &text, LONGEST_ENTRY)?, user_id: None })
            }
            NewEntry::Person { user_id } => match name_of(user_id) {
                Some(text) => Ok(Entry { text, user_id: Some(user_id) }),
                None => Err(Error::Conflict("Someone on the wheel has left the call.")),
            },
        })
        .collect::<Result<Vec<_>>>()?;
    let mut seen = HashSet::new();
    // The same words twice would count more than the others.
    let is_new = |entry: &Entry| match entry.user_id {
        Some(user_id) => seen.insert((user_id.to_string(), true)),
        None => seen.insert((entry.text.to_lowercase(), false)),
    };
    if !entries.iter().all(is_new) {
        return Err(Error::Conflict("Something is on the wheel twice."));
    }
    Ok(entries)
}

impl Wheel {
    /// Spins it for the first time.
    pub fn new(entries: Vec<Entry>, now: Instant) -> Self {
        let chosen = pick(entries.len());
        Self { entries, chosen, taken_out: Vec::new(), spun_at: now, spins: 1 }
    }

    pub fn spin(&mut self, take_out: bool, now: Instant) -> Result<()> {
        if now < self.spun_at + TURNS {
            return Err(Error::Conflict("The wheel is still turning."));
        }
        if self.entries.len() < 2 {
            return Err(Error::Conflict("Only one entry is left."));
        }
        if take_out {
            self.taken_out.push(self.entries.remove(self.chosen));
        }
        self.chosen = pick(self.entries.len());
        self.spins += 1;
        // Nothing turns for the last one, because there is nothing left to choose.
        self.spun_at = match self.entries.len() {
            1 => now.checked_sub(TURNS).unwrap_or(now),
            _ => now,
        };
        Ok(())
    }

    pub fn result(&self) -> String {
        format!("The wheel chose {}", self.entries[self.chosen].text)
    }

    pub fn show(&self, now: Instant) -> ShownWheel {
        let turned = now.saturating_duration_since(self.spun_at).min(TURNS);
        ShownWheel {
            entries: self.entries.clone(),
            chosen: self.chosen,
            taken_out: self.taken_out.clone(),
            spins: self.spins,
            turned_for: turned.as_millis() as u64,
        }
    }
}

fn pick(entries: usize) -> usize {
    rand::random_range(0..entries)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn typed(texts: &[&str]) -> Vec<NewEntry> {
        texts.iter().map(|text| NewEntry::Text { text: (*text).into() }).collect()
    }

    fn wheel(entries: usize, now: Instant) -> Wheel {
        let texts: Vec<String> = (0..entries).map(|n| n.to_string()).collect();
        let texts: Vec<&str> = texts.iter().map(String::as_str).collect();
        Wheel::new(super::entries(typed(&texts), |_| None).unwrap(), now)
    }

    #[test]
    fn it_takes_2_to_30_different_entries() {
        let check = |new| entries(new, |_| None);
        assert!(check(typed(&["one"])).is_err());
        assert_eq!(check(typed(&["one", " two "])).unwrap()[1].text, "two");
        assert!(check(typed(&["one", " "])).is_err());
        assert!(check(typed(&["one", &"x".repeat(60)])).is_ok());
        assert!(check(typed(&["one", &"x".repeat(61)])).is_err());
        assert!(check(typed(&["Valheim", "valheim "])).is_err());
        let many: Vec<String> = (0..31).map(|n| n.to_string()).collect();
        let many: Vec<&str> = many.iter().map(String::as_str).collect();
        assert!(check(typed(&many[..30])).is_ok());
        assert!(check(typed(&many)).is_err());
    }

    #[test]
    fn two_people_with_the_same_name_are_two_entries() {
        let [ann, other, gone] = [(); 3].map(|()| Uuid::new_v4());
        let name_of = |id| (id != gone).then(|| "Ann".to_owned());
        let people = |ids: &[Uuid]| {
            entries(ids.iter().map(|id| NewEntry::Person { user_id: *id }).collect(), name_of)
        };
        assert_eq!(people(&[ann, other]).unwrap().len(), 2);
        assert!(people(&[ann, ann]).is_err());
        assert!(people(&[ann, gone]).is_err());
    }

    #[test]
    fn every_entry_has_the_same_chance() {
        let mut hits = [0; 5];
        for _ in 0..50_000 {
            hits[wheel(5, Instant::now()).chosen] += 1;
        }
        // 10,000 each. This far off happens less than once in a billion runs.
        assert!(hits.iter().all(|hits| (9_400..10_600).contains(hits)), "{hits:?}");
    }

    #[test]
    fn taking_out_makes_an_order_of_everything() {
        let mut now = Instant::now() + TURNS;
        let mut wheel = wheel(4, now);
        assert!(wheel.spin(true, now + TURNS / 2).is_err(), "it still turns");
        let mut order = Vec::new();
        for left in (1..4).rev() {
            now += TURNS;
            order.push(wheel.entries[wheel.chosen].clone());
            wheel.spin(true, now).unwrap();
            assert_eq!((wheel.entries.len(), &wheel.taken_out), (left, &order));
            assert_eq!(wheel.show(now).turned_for, if left == 1 { 5000 } else { 0 });
        }
        assert!(wheel.spin(true, now + TURNS).is_err());
        assert!(wheel.spin(false, now + TURNS).is_err());
        order.push(wheel.entries[0].clone());
        let all: HashSet<&str> = order.iter().map(|entry| entry.text.as_str()).collect();
        assert_eq!(all.len(), 4);
    }

    #[test]
    fn spinning_again_keeps_everything() {
        let now = Instant::now();
        let mut wheel = wheel(3, now);
        wheel.spin(false, now + TURNS).unwrap();
        let shown = wheel.show(now + TURNS * 3);
        assert_eq!((shown.entries.len(), shown.taken_out.len(), shown.spins), (3, 0, 2));
        assert_eq!(shown.turned_for, 5000);
    }
}
