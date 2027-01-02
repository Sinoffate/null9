//! Follows which frames of an encoder show the cover. card.cc does the same on Windows.

use std::collections::VecDeque;

use crate::cover::Mark;

/// Knows what the frames of an encoder show. Some come out long after their picture went in.
#[derive(Default)]
pub struct Marks {
    /// Since when the pictures that go in have each mark.
    since: VecDeque<(i64, Mark)>,
}

impl Marks {
    /// A picture goes in at this time.
    pub fn goes_in(&mut self, time: i64, mark: Mark) {
        if self.since.back().is_none_or(|(_, last)| *last != mark) {
            self.since.push_back((time, mark));
        }
    }

    /// What the frame of the picture from this time shows. Frames come out in order.
    pub fn comes_out(&mut self, time: i64) -> Mark {
        while self.since.get(1).is_some_and(|(since, _)| *since <= time) {
            self.since.pop_front();
        }
        self.since.front().map(|(_, mark)| *mark).unwrap_or_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn knows_what_late_frames_show() {
        let mark = |turn| Mark { turn, is_cover: turn % 2 == 1 };
        let mut marks = Marks::default();
        for (time, turn) in [(10, 0), (20, 0), (30, 1), (40, 2), (50, 2), (60, 3)] {
            marks.goes_in(time, mark(turn));
        }
        assert_eq!([10, 20, 30].map(|time| marks.comes_out(time)), [mark(0), mark(0), mark(1)]);
        marks.goes_in(70, mark(3));
        // It left one out.
        assert_eq!([50, 60, 70].map(|time| marks.comes_out(time)), [mark(2), mark(3), mark(3)]);
    }
}
