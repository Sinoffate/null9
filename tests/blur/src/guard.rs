//! Stands between the camera and everything that shows or sends its picture. It never gives out
//! a picture as it came in.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::time::{Duration, Instant};

use tract_tflite::internal::TractResult;

use crate::effect::{Effect, Instead, Picture, Turn};

/// What changes a picture. The tests put broken ones in its place.
pub trait Change {
    fn change(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        changed: &mut [u8],
    ) -> TractResult<()>;
}

impl Change for Effect {
    fn change(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        changed: &mut [u8],
    ) -> TractResult<()> {
        self.run(picture, turn, instead, changed)
    }
}

/// What a picture that came out of the guard shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum Shown {
    /// The person, and the blur or color.
    Person = 0,
    /// Only [`COVER`], because the effect has not started yet.
    NotYet = 1,
    /// Only the cover, because the effect takes too long.
    TooSlow = 2,
    /// Only the cover, because the effect failed.
    Failed = 3,
}

/// Covers the whole picture: a dark gray.
pub const COVER: [u8; 3] = [45, 128, 128];

/// The average over this many pictures counts, so that one slow picture changes nothing.
const PICTURES: u32 = 30;

pub struct Guard<C> {
    change: Option<C>,
    /// Why everything stays covered, until somebody makes a new guard.
    ended: Option<Shown>,
    limit: Duration,
    average: Duration,
    seen: u32,
}

impl<C: Change> Guard<C> {
    /// Covers everything until [`start`](Self::start). `limit` is how long a picture may take.
    pub fn new(limit: Duration) -> Self {
        Self { change: None, ended: None, limit, average: Duration::ZERO, seen: 0 }
    }

    /// From now on, the effect runs. An error covers everything for good.
    pub fn start(&mut self, change: TractResult<C>) {
        match change {
            Ok(change) => self.change = Some(change),
            Err(_) => self.ended = Some(Shown::Failed),
        }
    }

    /// Writes what others may see to `out`, whose parts follow each other without a gap.
    pub fn picture(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        out: &mut [u8],
    ) -> Shown {
        let shown = self.try_change(picture, turn, instead, out);
        if shown != Shown::Person {
            // Also over what an effect may have left behind before it failed.
            cover(picture.width, picture.height, out);
        }
        shown
    }

    fn try_change(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        out: &mut [u8],
    ) -> Shown {
        if let Some(ended) = self.ended {
            return ended;
        }
        let Some(change) = &mut self.change else { return Shown::NotYet };
        let start = Instant::now();
        // After a panic, nothing uses what it may have left half done.
        let done = catch_unwind(AssertUnwindSafe(|| change.change(picture, turn, instead, out)));
        if !matches!(done, Ok(Ok(()))) {
            return self.end(Shown::Failed);
        }
        let took = start.elapsed();
        self.seen = (self.seen + 1).min(PICTURES);
        self.average = (self.average * (self.seen - 1) + took) / self.seen;
        if self.seen == PICTURES && self.average > self.limit {
            return self.end(Shown::TooSlow);
        }
        Shown::Person
    }

    fn end(&mut self, why: Shown) -> Shown {
        self.change = None;
        self.ended = Some(why);
        why
    }
}

/// Fills a picture with [`COVER`].
pub fn cover(width: usize, height: usize, mut out: &mut [u8]) {
    for ((width, height), color) in Picture::sizes(width, height).into_iter().zip(COVER) {
        let (part, rest) = out.split_at_mut(width * height);
        part.fill(color);
        out = rest;
    }
}
