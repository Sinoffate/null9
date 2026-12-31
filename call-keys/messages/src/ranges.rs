//! Sets of entry numbers, as `[from, to]` in the index of the locked backup.

use serde::{Deserialize, Serialize};

/// In order, without overlaps, and with room between them.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "Vec<(u64, u64)>")]
pub(crate) struct Ranges(Vec<(u64, u64)>);

impl TryFrom<Vec<(u64, u64)>> for Ranges {
    type Error = &'static str;

    fn try_from(all: Vec<(u64, u64)>) -> Result<Self, Self::Error> {
        // SQLite counts only this far.
        let is_fine = |&(from, to): &(u64, u64)| {
            0 < from && from <= to && i64::try_from(to).is_ok_and(|to| to < i64::MAX)
        };
        if all.iter().all(is_fine) { Ok(Self::of(all)) } else { Err("not a range") }
    }
}

impl Ranges {
    fn of(mut all: Vec<(u64, u64)>) -> Self {
        all.sort_unstable();
        let mut joined: Vec<(u64, u64)> = Vec::with_capacity(all.len());
        for (from, to) in all {
            match joined.last_mut() {
                Some(last) if from <= last.1 + 1 => last.1 = last.1.max(to),
                _ => joined.push((from, to)),
            }
        }
        Self(joined)
    }

    /// Empty if `to` comes before `from`.
    pub fn one(from: u64, to: u64) -> Self {
        Self(if from <= to { vec![(from, to)] } else { vec![] })
    }

    pub fn numbers(all: impl IntoIterator<Item = u64>) -> Self {
        Self::of(all.into_iter().map(|one| (one, one)).collect())
    }

    pub fn with(&self, other: &Self) -> Self {
        Self::of([&self.0[..], &other.0].concat())
    }

    pub fn without(&self, other: &Self) -> Self {
        let mut left = Vec::new();
        let mut others = other.0.iter().peekable();
        for &(mut from, to) in &self.0 {
            while others.next_if(|(_, end)| *end < from).is_some() {}
            // One of the others can reach into several of these, so it stays for the next.
            let mut ahead = others.clone();
            while let Some(&(start, end)) = ahead.next_if(|(start, _)| *start <= to) {
                if from < start {
                    left.push((from, start - 1));
                }
                from = from.max(end + 1);
            }
            if from <= to {
                left.push((from, to));
            }
        }
        Self(left)
    }

    pub fn shared(&self, other: &Self) -> Self {
        self.without(&self.without(other))
    }

    pub fn has(&self, number: u64) -> bool {
        let place = self.0.partition_point(|(_, to)| *to < number);
        self.0.get(place).is_some_and(|(from, _)| *from <= number)
    }

    pub fn last(&self) -> Option<u64> {
        self.0.last().map(|(_, to)| *to)
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = (u64, u64)> {
        self.0.iter().copied()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every set of the numbers from 1 to 7.
    fn all() -> impl Iterator<Item = (u32, Ranges)> {
        (0..128).map(|bits: u32| {
            (bits, Ranges::numbers((1..=7).filter(move |number| bits & (1 << number >> 1) != 0)))
        })
    }

    #[test]
    fn they_are_sets() {
        let bits = |ranges: &Ranges| {
            (1..=7).filter(|number| ranges.has(*number)).fold(0, |bits, one| bits | 1 << one >> 1)
        };
        for (one, ranges) in all() {
            assert_eq!(bits(&ranges), one);
            assert_eq!(ranges.is_empty(), one == 0);
            assert_eq!(ranges.last().unwrap_or(0), u64::from(u32::BITS - one.leading_zeros()));
            for (other, others) in all() {
                let (with, without) = (ranges.with(&others), ranges.without(&others));
                assert_eq!(bits(&with), one | other);
                assert_eq!(bits(&without), one & !other);
                assert_eq!(bits(&ranges.shared(&others)), one & other);
                // There is only one way to write each.
                assert_eq!(with, Ranges::numbers((1..=7).filter(|number| with.has(*number))));
                assert_eq!(without, Ranges::numbers((1..=7).filter(|one| without.has(*one))));
            }
        }
    }

    #[test]
    fn only_real_ranges_are_read() {
        let read = |text| serde_json::from_str::<Ranges>(text).ok();
        assert_eq!(read("[[4,6],[1,2],[3,3],[9,9]]"), Some(Ranges(vec![(1, 6), (9, 9)])));
        assert_eq!(read("[]"), Some(Ranges::default()));
        for broken in ["[[0,1]]", "[[2,1]]", "[[1]]", "[[1,18446744073709551615]]", "[[-1,1]]"] {
            assert_eq!(read(broken), None, "{broken}");
        }
        assert_eq!(serde_json::to_string(&Ranges::one(2, 5)).unwrap(), "[[2,5]]");
        assert!(Ranges::one(5, 2).is_empty());
    }
}
