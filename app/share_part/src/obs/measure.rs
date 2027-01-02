//! Whether a stream keeps to what the server allows. We can't make it smaller, so it ends
//! if it has more.

use std::time::{Duration, Instant};

use crate::protocol::{Limits, Why};

/// Encoders may send more for a moment, so only the average over this time counts.
const WINDOW: Duration = Duration::from_secs(4);

pub struct Measure {
    since: Instant,
    frames: u32,
    bytes: usize,
}

impl Measure {
    pub fn new(now: Instant) -> Self {
        Self { since: now, frames: 0, bytes: 0 }
    }

    /// Counts a frame. Gives the reason if the stream has to end.
    pub fn add(
        &mut self,
        bytes: usize,
        size: (u32, u32),
        limits: Limits,
        now: Instant,
    ) -> Option<Why> {
        if limits.height.is_some_and(|height| size.1 > height) {
            return Some(Why::TooTall);
        }
        self.frames += 1;
        self.bytes += bytes;
        let time = now.saturating_duration_since(self.since);
        if time < WINDOW {
            return None;
        }
        let rate = f64::from(self.frames) / time.as_secs_f64();
        let kbps = self.bytes as f64 * 8.0 / 1000.0 / time.as_secs_f64();
        *self = Self::new(now);
        // Encoders don't hit their goal exactly.
        if rate > f64::from(limits.frame_rate) * 1.1 + 1.0 {
            Some(Why::TooFast)
        } else if kbps > f64::from(limits.kbps) * 1.25 {
            Some(Why::TooMuchData)
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const LIMITS: Limits = Limits { frame_rate: 30, height: Some(1080), kbps: 8000, light: None };

    /// Streams for 20 seconds.
    fn stream(rate: u32, kbps: u32, height: u32) -> Option<Why> {
        let start = Instant::now();
        let mut measure = Measure::new(start);
        let bytes = kbps as usize * 1000 / 8 / rate as usize;
        (1..rate * 20).find_map(|count| {
            let now = start + Duration::from_secs(1) * count / rate;
            measure.add(bytes, (1920, height), LIMITS, now)
        })
    }

    #[test]
    fn allows_what_the_server_allows() {
        assert_eq!(stream(30, 8000, 1080), None);
        assert_eq!(stream(30, 9500, 1080), None);
        assert_eq!(stream(5, 100, 16), None);
    }

    #[test]
    fn names_what_is_too_much() {
        assert_eq!(stream(30, 8000, 1088), Some(Why::TooTall));
        assert_eq!(stream(60, 8000, 1080), Some(Why::TooFast));
        assert_eq!(stream(30, 12000, 1080), Some(Why::TooMuchData));
    }

    #[test]
    fn allows_a_short_burst() {
        let start = Instant::now();
        let mut measure = Measure::new(start);
        // A big key frame at the start, and nothing much after it.
        assert_eq!(measure.add(3_000_000, (1920, 1080), LIMITS, start), None);
        let later = start + WINDOW;
        assert_eq!(measure.add(1000, (1920, 1080), LIMITS, later), None);
    }
}
