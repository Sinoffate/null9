//! Stands between the camera and everything that shows or sends its picture. It never gives out
//! a picture as it came in: if the effect can't change one, there is none.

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

/// The same order as `BackgroundState` in the Dart half.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum State {
    Runs = 0,
    Starting = 1,
    /// No picture comes out. It tries again by itself.
    TooSlow = 2,
    /// No picture comes out until somebody starts it again.
    Stopped = 3,
}

/// The average over this many pictures counts, so that one slow picture changes nothing.
const PICTURES: u32 = 30;
/// A camera gives a picture every 33 ms.
const LIMIT: Duration = Duration::from_millis(33);
/// How long it waits before it tries again. Twice as long the next time.
const REST: Duration = Duration::from_secs(10);
/// The last of these ends it.
const CHANCES: u32 = 3;
/// After this long without trouble, it has all its chances again.
const GOOD: Duration = Duration::from_secs(5 * 60);

/// From here on, every second picture is enough.
const LONG: Duration = Duration::from_millis(20);
/// The same if the effect spends more than one part of this many waiting, because other
/// programs have all of the processor.
const WAITS: u32 = 8;
/// How long it has to be calm before all pictures count again.
const CALM: Duration = Duration::from_secs(5);
/// A bit more than a picture of 30 a second takes, and less than two.
const APART: Duration = Duration::from_millis(50);

/// Tells the time.
#[derive(Clone, Copy, Debug)]
pub struct Time {
    pub now: Instant,
    /// How long this thread has worked so far, without the time that it waited.
    pub worked: Duration,
}

enum Phase {
    Starting,
    Runs,
    Rests { until: Instant },
    Tries,
    Stopped,
}

pub struct Guard<C> {
    clock: Box<dyn Fn() -> Time + Send>,
    change: Option<C>,
    phase: Phase,
    slow: u32,
    /// Since when it runs without trouble.
    since: Instant,
    average: Duration,
    seen: u32,
    /// The average time that it waited for the processor.
    waited: Duration,
    /// Until when it is enough to change every second picture.
    busy_until: Option<Instant>,
    last: Option<Instant>,
}

impl<C: Change> Guard<C> {
    /// Gives nothing until [`start`](Self::start). `clock` has to be read on the thread
    /// of the camera only.
    pub fn new(clock: Box<dyn Fn() -> Time + Send>) -> Self {
        let since = Instant::now();
        Self {
            clock,
            change: None,
            phase: Phase::Starting,
            slow: 0,
            since,
            average: Duration::ZERO,
            seen: 0,
            waited: Duration::ZERO,
            busy_until: None,
            last: None,
        }
    }

    /// From now on, the effect runs. After an error, nothing comes out.
    pub fn start(&mut self, change: TractResult<C>) {
        self.restart();
        match change {
            Ok(change) => {
                self.change = Some(change);
                self.run((self.clock)().now);
            }
            Err(_) => self.stop(),
        }
    }

    /// Forgets everything that went wrong, and waits for [`start`](Self::start).
    pub fn restart(&mut self) {
        self.change = None;
        self.phase = Phase::Starting;
        self.slow = 0;
        self.measure_anew();
    }

    pub fn state(&self) -> State {
        match self.phase {
            Phase::Runs => State::Runs,
            Phase::Starting => State::Starting,
            Phase::Rests { .. } | Phase::Tries => State::TooSlow,
            Phase::Stopped => State::Stopped,
        }
    }

    /// Writes what others may see to `out`, whose parts follow each other without a gap, and
    /// says whether it did. If not, nothing may use `out`, and there is no picture.
    pub fn picture(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        out: &mut [u8],
    ) -> bool {
        let Time { now: start, worked } = (self.clock)();
        match self.phase {
            Phase::Starting | Phase::Stopped => return false,
            Phase::Rests { until } if start < until => return false,
            Phase::Rests { .. } => {
                self.measure_anew();
                self.phase = Phase::Tries;
            }
            Phase::Runs if self.may_skip(start) => return false,
            Phase::Runs | Phase::Tries => {}
        }
        self.last = Some(start);
        let Some(change) = &mut self.change else { return false };
        // After a panic, nothing uses what it may have left half done.
        let done = catch_unwind(AssertUnwindSafe(|| change.change(picture, turn, instead, out)));
        if !matches!(done, Ok(Ok(()))) {
            self.stop();
            return false;
        }
        let end = (self.clock)();
        let took = end.now - start;
        self.measure(took, took.saturating_sub(end.worked - worked), end.now);
        matches!(self.phase, Phase::Runs)
    }

    /// Whether the computer is busy, and the last picture is not long ago.
    fn may_skip(&self, now: Instant) -> bool {
        self.busy_until.is_some_and(|until| now < until)
            && self.last.is_some_and(|last| now - last < APART)
    }

    fn measure(&mut self, took: Duration, waited: Duration, now: Instant) {
        self.seen = (self.seen + 1).min(PICTURES);
        // Once in a while a computer stops for a moment. That isn't the effect's fault.
        let took = took.min(LIMIT * 2);
        self.average = (self.average * (self.seen - 1) + took) / self.seen;
        self.waited = (self.waited * (self.seen - 1) + waited.min(took)) / self.seen;
        if self.seen < PICTURES {
            return;
        }
        if self.average > LIMIT {
            self.slow += 1;
            if self.slow == CHANCES {
                self.stop();
            } else {
                self.phase = Phase::Rests { until: now + REST * 2_u32.pow(self.slow - 1) };
            }
            return;
        }
        if matches!(self.phase, Phase::Tries) {
            self.run(now);
        }
        if now - self.since >= GOOD {
            self.slow = 0;
        }
        if self.average > LONG || self.waited * WAITS > self.average {
            self.busy_until = Some(now + CALM);
        }
    }

    fn measure_anew(&mut self) {
        self.average = Duration::ZERO;
        self.waited = Duration::ZERO;
        self.seen = 0;
        self.busy_until = None;
        self.last = None;
    }

    fn run(&mut self, now: Instant) {
        self.phase = Phase::Runs;
        self.since = now;
    }

    fn stop(&mut self) {
        self.change = None;
        self.phase = Phase::Stopped;
    }
}
