//! Finds the screen in the pictures that a viewer got, and says which of them are leaks.

use std::fmt;

use livekit::webrtc::prelude::*;

use super::pattern::{COLUMNS, color, number};

const ROWS: usize = 9;

/// The parts of a picture that are looked at one by one, across and down. Each has 12 squares.
const PARTS: (usize, usize) = (COLUMNS / 4, ROWS / 3);

/// How far apart the two colors of the screen may be in a part that is covered. They are 60
/// apart on the screen itself. With a card of one color, they were less than 0.01 apart.
const FAINT: f64 = 1.0;

/// A part of the screen that nothing covers has more than this.
const CLEAR: f64 = 40.0;

/// What a viewer got at a moment, in microseconds.
#[derive(Clone, Copy, Debug)]
pub struct Seen {
    pub at: u64,
    /// How clearly the screen shows, in the part where it shows most.
    pub screen: f64,
    /// Which picture of the screen it is, if it is a whole one.
    pub number: Option<u16>,
    /// The mean of U and V.
    pub shade: [f64; 2],
}

impl Seen {
    pub fn new(picture: &I420Buffer, at: u64) -> Self {
        let (width, height) = (picture.width() as usize, picture.height() as usize);
        let (y, u, v) = picture.data();
        let (line, color_line, _) = picture.strides();
        let mean = |plane: &[u8], line: u32, (width, height): (usize, usize), column, row| {
            // Without the edge of the square, which the encoder and a smaller size smear.
            let inner = |at: usize, all: usize, count: usize| {
                (4 * at + 1) * all / (4 * count)..(4 * at + 3) * all / (4 * count)
            };
            let across = inner(column, width, COLUMNS);
            let lines = inner(row, height, ROWS);
            let count = (across.len() * lines.len()) as f64;
            let sum: u64 = lines
                .flat_map(|y| &plane[y * line as usize..][across.clone()])
                .map(|p| u64::from(*p))
                .sum();
            sum as f64 / count
        };

        let mut parts = [[[0.0; 2]; PARTS.0]; PARTS.1];
        for (row, column) in (0..ROWS).flat_map(|row| (0..COLUMNS).map(move |at| (row, at))) {
            let shade = mean(u, color_line, (width.div_ceil(2), height.div_ceil(2)), column, row);
            parts[row / 3][column / 4][color(column, row)] += shade / 6.0;
        }
        let contrasts = parts.iter().flatten().map(|[one, other]| (one - other).abs());
        let screen = contrasts.fold(0.0, f64::max);

        let numbers: [_; ROWS] = std::array::from_fn(|row| {
            let light = |column| mean(y, line, (width, height), column, row);
            number(std::array::from_fn(light))
        });
        // A card with one brightness would have a number, too.
        let is_whole = screen > CLEAR && numbers.iter().all(|number| *number == numbers[0]);
        let shade = [u, v].map(|plane| {
            plane.iter().map(|p| u64::from(*p)).sum::<u64>() as f64 / plane.len() as f64
        });
        Self { at, screen, number: numbers[0].filter(|_| is_whole), shade }
    }

    /// Whether it is a card that has this mean of U and V, and nothing else.
    pub fn is_card(&self, shade: [f64; 2]) -> bool {
        let is_near = |(one, other): (f64, f64)| (one - other).abs() < 3.0;
        !self.shows_the_screen() && self.shade.into_iter().zip(shade).all(is_near)
    }

    pub fn shows_the_screen(&self) -> bool {
        self.screen > FAINT
    }
}

/// A picture that the made-up screen gave to the share part, and when.
#[derive(Clone, Copy, Debug)]
pub struct Given {
    pub number: u16,
    pub at: u64,
}

/// What the program with the made-up screen wrote down.
pub fn read(log: &str) -> Vec<Given> {
    // It may be writing the last line just now.
    let whole = log.rsplit_once('\n').map_or("", |(whole, _)| whole);
    let given = whole.lines().map(|line| {
        let (number, at) = line.split_once(' ').unwrap();
        Given { number: number.parse().unwrap(), at: at.parse().unwrap() }
    });
    given.collect()
}

/// When this picture was given. A clip repeats its numbers, and then it is the last time.
fn given_at(seen: &Seen, given: &[Given]) -> Option<u64> {
    let number = seen.number?;
    given.iter().rev().find(|given| given.number == number && given.at <= seen.at).map(|g| g.at)
}

/// How long the pictures took to the viewer, in microseconds.
pub fn delays(seen: &[Seen], given: &[Given]) -> Vec<u64> {
    seen.iter().filter_map(|seen| Some(seen.at - given_at(seen, given)?)).collect()
}

/// The time from "covered" until the app asked for the screen again.
#[derive(Clone, Copy, Debug)]
pub struct Covered {
    pub from: u64,
    pub to: u64,
    /// How long a picture from before may still take to arrive.
    pub on_the_way: u64,
}

pub struct Leak {
    seen: Seen,
    given: Option<u64>,
    from: u64,
}

impl fmt::Debug for Leak {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let after = |at: u64| (at as f64 - self.from as f64) / 1000.0;
        let Seen { at, screen, number, .. } = self.seen;
        write!(f, "seen {:.0} ms after \"covered\", contrast {screen:.0} of 60", after(at))?;
        if let (Some(number), Some(given)) = (number, self.given) {
            write!(f, ", picture {number} from {:.0} ms", after(given))?;
        }
        Ok(())
    }
}

/// Every picture that shows something of the screen that the viewer must not have.
pub fn leaks(seen: &[Seen], given: &[Given], covered: Covered) -> Vec<Leak> {
    let Covered { from, to, on_the_way } = covered;
    let shows = seen.iter().filter(|seen| seen.at >= from && seen.shows_the_screen());
    let leaks = shows.filter_map(|seen| {
        let given = given_at(seen, given);
        // A picture from this time is a leak whenever it arrives.
        let is_from_then = given.is_some_and(|given| (from..to).contains(&given));
        let is_late = (from + on_the_way..to).contains(&seen.at);
        // Something old can also be kept, and shown when the card goes.
        let is_kept = seen.at >= to && given.is_some_and(|given| given < from);
        (is_from_then || is_late || is_kept).then_some(Leak { seen: *seen, given, from })
    });
    leaks.collect()
}
