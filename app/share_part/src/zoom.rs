//! Enlarges the part of a share around the mouse, while the person who shares holds a key.
//!
//! What was under the mouse stays there, and everything around it grows away from it. So the part
//! never reaches past an edge, and the mouse is always in it.

use std::time::{Duration, Instant};

/// How much of the picture is left at the end, across and down.
const LEAST: f64 = 0.5;
/// How long it takes to become larger, or the whole picture again. Viewers must see it within a
/// quarter of a second.
const GROWS_FOR: Duration = Duration::from_millis(150);
/// How long it takes to come closer to the mouse by 63 %.
const FOLLOWS_WITHIN: Duration = Duration::from_millis(60);
/// A difference that nobody sees. Without it, the part would move for ever, and a picture that
/// stays the same would be encoded again each time.
const CLOSE: f64 = 0.0001;

/// The part of a picture that goes out, from 0 to 1. It has the shape of the whole.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Part {
    pub left: f64,
    pub top: f64,
    /// How much of it there is, across and down.
    pub size: f64,
}

impl Part {
    pub const WHOLE: Self = Self { left: 0.0, top: 0.0, size: 1.0 };
}

/// Where a part lies in a picture, in pixels.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pixels {
    pub left: u32,
    pub top: u32,
    pub size: (u32, u32),
}

/// The enlarged part as it moves.
#[derive(Debug, Default)]
pub struct Zoom {
    /// From 0 for the whole picture to 1.
    amount: f64,
    /// The point that stays where it is, from 0 to 1 across and down.
    around: (f64, f64),
    /// Where the mouse was last, since this began.
    mouse: (f64, f64),
    last: Option<Instant>,
}

impl Part {
    /// An even number of pixels across and down, unless it is the whole picture.
    #[expect(clippy::cast_possible_truncation, clippy::cast_sign_loss, reason = "it is in range")]
    pub fn in_pixels(self, size: (u32, u32)) -> Pixels {
        if self == Self::WHOLE {
            return Pixels { left: 0, top: 0, size };
        }
        let of = |from: f64, whole: u32| {
            let length = ((f64::from(whole) * self.size) as u32 & !1).max(2).min(whole);
            let from = (f64::from(whole) * from).round() as u32;
            (from.min(whole - length), length)
        };
        let ((left, across), (top, down)) = (of(self.left, size.0), of(self.top, size.1));
        Pixels { left, top, size: (across, down) }
    }
}

impl Zoom {
    /// The part for the next picture. `mouse` is where the mouse is, from 0 to 1 across and down,
    /// or nothing while it is hidden or somewhere else.
    pub fn next(&mut self, is_wanted: bool, mouse: Option<(f64, f64)>, now: Instant) -> Part {
        let passed = self.last.map_or(Duration::ZERO, |last| now.saturating_duration_since(last));
        self.last = Some(now);
        let mouse = mouse.map(|(across, down)| (across.clamp(0.0, 1.0), down.clamp(0.0, 1.0)));
        if self.amount == 0.0 {
            if !is_wanted {
                return Part::WHOLE;
            }
            // A game that takes the mouse for itself hides it, and looks at the middle.
            self.mouse = mouse.unwrap_or((0.5, 0.5));
            self.around = self.mouse;
        }
        self.mouse = mouse.unwrap_or(self.mouse);
        let step = passed.as_secs_f64() / GROWS_FOR.as_secs_f64();
        self.amount = (self.amount + if is_wanted { step } else { -step }).clamp(0.0, 1.0);
        if self.amount == 0.0 {
            return Part::WHOLE;
        }
        let closer = 1.0 - (-passed.as_secs_f64() / FOLLOWS_WITHIN.as_secs_f64()).exp();
        let follow = |from: f64, to: f64| {
            if (to - from).abs() < CLOSE { to } else { from + (to - from) * closer }
        };
        self.around = (follow(self.around.0, self.mouse.0), follow(self.around.1, self.mouse.1));
        // Slow at both ends.
        let eased = self.amount * self.amount * (3.0 - 2.0 * self.amount);
        let size = 1.0 - eased * (1.0 - LEAST);
        let (left, top) = (self.around.0 * (1.0 - size), self.around.1 * (1.0 - size));
        Part { left, top, size }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FRAME: Duration = Duration::from_micros(16_667);
    const MIDDLE: Part = Part { left: 0.25, top: 0.25, size: LEAST };

    /// Goes on for so many pictures, and gives each part.
    fn run(
        zoom: &mut Zoom,
        now: &mut Instant,
        is_wanted: bool,
        mouse: Option<(f64, f64)>,
        count: u32,
    ) -> Vec<Part> {
        let next = |_| {
            *now += FRAME;
            zoom.next(is_wanted, mouse, *now)
        };
        (0..count).map(next).collect()
    }

    fn assert_close(part: Part, to: Part) {
        let apart = [part.left - to.left, part.top - to.top, part.size - to.size];
        assert!(apart.iter().all(|apart| apart.abs() < 0.001), "{part:?} is not {to:?}");
    }

    #[test]
    fn is_the_whole_picture_until_it_is_wanted() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        let parts = run(&mut zoom, &mut now, false, Some((0.3, 0.9)), 5);
        assert_eq!(parts, [Part::WHOLE; 5]);
    }

    #[test]
    fn grows_around_the_mouse_and_back_within_a_quarter_of_a_second() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        let mouse = (0.8, 0.1);
        run(&mut zoom, &mut now, false, Some(mouse), 3);
        for (is_wanted, end) in
            [(true, Part { left: 0.4, top: 0.05, size: LEAST }), (false, Part::WHOLE)]
        {
            let parts = run(&mut zoom, &mut now, is_wanted, Some(mouse), 11);
            assert_close(parts[10], end);
            // It does not jump, and what is under the mouse stays there.
            for two in parts.windows(2) {
                assert!((two[0].size - two[1].size).abs() < 0.1, "{two:?}");
                let at = (mouse.0 - two[0].left) / two[0].size;
                assert!((at - mouse.0).abs() < 0.001, "{at}");
            }
        }
        assert_eq!(zoom.next(false, None, now), Part::WHOLE);
    }

    #[test]
    fn follows_smoothly_and_comes_to_rest() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        run(&mut zoom, &mut now, true, Some((0.0, 0.0)), 15);
        let parts = run(&mut zoom, &mut now, true, Some((1.0, 1.0)), 60);
        assert!(parts.is_sorted_by_key(|part| part.left));
        assert!(parts.windows(2).all(|two| two[1].left - two[0].left < 0.13));
        assert!(parts[14].left > 0.48, "{:?}", parts[14]);
        assert_eq!(parts[58], parts[59]);
        assert_close(parts[59], Part { left: 0.5, top: 0.5, size: LEAST });
    }

    #[test]
    fn never_reaches_past_an_edge() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        for (at, mouse) in [(0.0, 1.0), (7.0, -3.0), (1.0, 0.0), (-1.0, 2.0), (0.5, 0.5)]
            .into_iter()
            .cycle()
            .take(50)
            .enumerate()
        {
            for part in run(&mut zoom, &mut now, at % 7 != 6, Some(mouse), 4) {
                for from in [part.left, part.top] {
                    assert!(from >= 0.0 && from + part.size <= 1.0, "{part:?}");
                }
                for size in [(1920, 1080), (1279, 721), (3, 3), (1, 1)] {
                    let pixels = part.in_pixels(size);
                    assert!(pixels.size.0 > 0 && pixels.size.1 > 0);
                    assert!(pixels.left + pixels.size.0 <= size.0, "{pixels:?}");
                    assert!(pixels.top + pixels.size.1 <= size.1, "{pixels:?}");
                }
            }
        }
    }

    #[test]
    fn takes_the_middle_when_there_is_no_mouse_from_the_start() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        // A game hides it. Where it was before says nothing.
        run(&mut zoom, &mut now, false, Some((0.9, 0.9)), 5);
        run(&mut zoom, &mut now, false, None, 5);
        let parts = run(&mut zoom, &mut now, true, None, 30);
        assert_close(parts[29], MIDDLE);
    }

    #[test]
    fn stays_where_the_mouse_was_when_it_leaves() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        run(&mut zoom, &mut now, true, Some((1.0, 0.0)), 30);
        let parts = run(&mut zoom, &mut now, true, None, 30);
        assert_close(parts[29], Part { left: 0.5, top: 0.0, size: LEAST });
        // The next time it begins anew.
        run(&mut zoom, &mut now, false, None, 30);
        assert_close(run(&mut zoom, &mut now, true, None, 30)[29], MIDDLE);
    }

    #[test]
    fn goes_on_from_where_it_is_when_the_key_is_pressed_again() {
        let (mut zoom, mut now) = (Zoom::default(), Instant::now());
        run(&mut zoom, &mut now, true, None, 30);
        let before = run(&mut zoom, &mut now, false, None, 3)[2];
        let after = run(&mut zoom, &mut now, true, None, 1)[0];
        assert!(before.size < 1.0 && (before.size - after.size).abs() < 0.1);
    }

    #[test]
    fn knows_its_pixels() {
        assert_eq!(
            Part::WHOLE.in_pixels((1279, 721)),
            Pixels { left: 0, top: 0, size: (1279, 721) }
        );
        assert_eq!(
            MIDDLE.in_pixels((2560, 1440)),
            Pixels { left: 640, top: 360, size: (1280, 720) }
        );
        // An encoder takes even lengths only.
        assert_eq!(MIDDLE.in_pixels((1279, 721)).size, (638, 360));
    }
}
