//! Limits how many messages are taken in a second.

use std::time::{Duration, Instant};

/// 500 a second. A gamepad on a cable reports up to 250 times a second, some up to 1000, but
/// the app would send far fewer.
const GAP: Duration = Duration::from_millis(2);
/// How many may come at once after a pause.
const BURST: u32 = 20;

pub struct Pace {
    /// When the next message would be due if they came evenly.
    due: Instant,
}

impl Pace {
    pub fn new(now: Instant) -> Self {
        Self { due: now }
    }

    /// Counts one message, and says how long to wait before taking the next.
    pub fn count(&mut self, now: Instant) -> Duration {
        self.due = self.due.max(now) + GAP;
        self.due.saturating_duration_since(now + GAP * (BURST - 1))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_flood_is_held_to_the_limit() {
        let start = Instant::now();
        let mut now = start;
        let mut pace = Pace::new(now);
        let mut taken = 0;
        while now < start + Duration::from_secs(10) {
            now += pace.count(now);
            taken += 1;
        }
        assert!((5000..=5020).contains(&taken), "{taken}");
    }

    #[test]
    fn an_ordinary_gamepad_never_waits() {
        let mut now = Instant::now();
        let mut pace = Pace::new(now);
        for _ in 0..5000 {
            now += Duration::from_millis(4);
            assert_eq!(pace.count(now), Duration::ZERO);
        }
    }
}
