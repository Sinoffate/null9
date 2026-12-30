//! Reads dice such as `2d6+3`, and rolls them.

use std::fmt::{self, Display, Formatter};

use rand::RngExt;
use serde::{Deserialize, Serialize};

use crate::{
    error::{Result, invalid},
    text,
};

const MOST_CHARS: usize = 100;
const MOST_WORDS_CHARS: usize = 50;
/// Of all that is typed. Room for both, with letters that take four bytes.
const MOST_BYTES: usize = 400;
const MOST_DICE: u16 = 100;
const MOST_SIDES: u16 = 1_000;
const MOST_ADDED: u16 = 10_000;
const MOST_PARTS: usize = 20;

/// Dice and numbers that are added up. There is at least one die among them.
#[derive(Debug)]
pub struct Dice {
    parts: Vec<Part>,
    /// What was typed behind them. May be empty.
    what_for: String,
}

/// What came of rolling them. Messages keep it in this form.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Outcome {
    /// As we write them, whatever was typed.
    pub dice: String,
    /// What was typed behind the dice. May be empty.
    pub what_for: String,
    pub rolled: Vec<Rolled>,
    pub total: i32,
}

#[derive(Debug)]
struct Part {
    minus: bool,
    what: What,
}

#[derive(Clone, Copy, Debug)]
enum What {
    Dice { count: u16, sides: u16 },
    Number(u16),
}

/// Dice of one kind that were rolled together.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Rolled {
    pub sides: u16,
    pub faces: Vec<u16>,
    /// They count against the total.
    pub minus: bool,
}

impl Dice {
    pub fn read(typed: &str) -> Result<Self> {
        // First, because `split` takes long for a long text.
        if typed.len() > MOST_BYTES {
            return invalid("That is too long for dice.");
        }
        let (text, words) = split(typed);
        let what_for = text::line("What the dice are for", words, MOST_WORDS_CHARS)?;
        if text.len() > MOST_CHARS {
            return invalid("That is too long for dice.");
        }
        let mut parts = Vec::new();
        let mut minus = false;
        for piece in text.split_inclusive(['+', '-']) {
            let word = piece.trim_end_matches(['+', '-']);
            let Some(what) = What::read(word.trim()) else {
                return invalid("Those are not dice. Write them like 2d6+3.");
            };
            parts.push(Part { minus, what });
            minus = piece.ends_with('-');
        }
        if text.ends_with(['+', '-']) {
            return invalid("Something is missing at the end of the dice.");
        }
        let mut dice = 0_u16;
        for part in &parts {
            match part.what {
                What::Dice { count, sides } => {
                    dice = dice.saturating_add(count);
                    if count == 0 || !(2..=MOST_SIDES).contains(&sides) {
                        return invalid(format!("Dice have 2 to {MOST_SIDES} sides."));
                    }
                }
                What::Number(number) if number > MOST_ADDED => {
                    return invalid(format!("Add at most {MOST_ADDED}."));
                }
                What::Number(_) => {}
            }
        }
        if dice == 0 {
            return invalid("There are no dice in that. Write them like 2d6+3.");
        }
        if dice > MOST_DICE || parts.len() > MOST_PARTS {
            return invalid(format!("Roll at most {MOST_DICE} dice, in {MOST_PARTS} parts."));
        }
        Ok(Self { parts, what_for })
    }

    pub fn roll(self) -> Outcome {
        // Seeded by the system and made for secrets, so nobody can work out the next roll from
        // the ones before.
        let mut random = rand::rng();
        let mut all = Vec::new();
        let mut total = 0;
        for &Part { minus, what } in &self.parts {
            let sum = match what {
                What::Number(number) => i32::from(number),
                What::Dice { count, sides } => {
                    let faces: Vec<u16> =
                        (0..count).map(|_| random.random_range(1..=sides)).collect();
                    let sum = faces.iter().map(|face| i32::from(*face)).sum();
                    all.push(Rolled { sides, faces, minus });
                    sum
                }
            };
            total += if minus { -sum } else { sum };
        }
        Outcome { dice: self.to_string(), what_for: self.what_for, rolled: all, total }
    }
}

/// Parts the dice from the words behind them. Words start after a space that has no sign on
/// either side, and must not look like more dice.
fn split(typed: &str) -> (&str, &str) {
    let typed = typed.trim();
    for (at, _) in typed.char_indices().filter(|(_, c)| c.is_whitespace()) {
        let (dice, words) = (typed[..at].trim_end(), typed[at..].trim_start());
        if dice.ends_with(['+', '-']) || words.starts_with(['+', '-', '*', '/']) {
            continue;
        }
        let first = words.split(|c: char| c.is_whitespace() || c == '+' || c == '-').next();
        if first.is_some_and(|word| What::read(word).is_none()) {
            return (dice, words);
        }
        break;
    }
    (typed, "")
}

/// For apps that know nothing of dice: "Rolled 2d6+3 climbing: 14 (5, 6)".
impl Display for Outcome {
    fn fmt(&self, f: &mut Formatter<'_>) -> fmt::Result {
        let space = if self.what_for.is_empty() { "" } else { " " };
        let faces = self.rolled.iter().flat_map(|one| &one.faces);
        let faces: Vec<String> = faces.map(u16::to_string).collect();
        let Self { dice, what_for, total, .. } = self;
        write!(f, "Rolled {dice}{space}{what_for}: {total} ({})", faces.join(", "))
    }
}

impl What {
    fn read(word: &str) -> Option<Self> {
        let Some((count, sides)) = word.split_once(['d', 'D']) else {
            return number(word).map(Self::Number);
        };
        let count = if count.is_empty() { 1 } else { number(count)? };
        let sides = if sides == "%" { 100 } else { number(sides)? };
        Some(Self::Dice { count, sides })
    }
}

/// Only plain digits, unlike `parse`, which also takes a sign.
fn number(word: &str) -> Option<u16> {
    word.bytes().all(|b| b.is_ascii_digit()).then(|| word.parse().ok())?
}

/// The same dice are always written the same way, however someone typed them.
impl Display for Dice {
    fn fmt(&self, f: &mut Formatter<'_>) -> fmt::Result {
        for (at, part) in self.parts.iter().enumerate() {
            if at > 0 {
                f.write_str(if part.minus { "-" } else { "+" })?;
            }
            match part.what {
                What::Dice { count, sides } => write!(f, "{count}d{sides}")?,
                What::Number(number) => write!(f, "{number}")?,
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::Error;

    fn read(text: &str) -> Dice {
        Dice::read(text).unwrap_or_else(|_| panic!("refused {text}"))
    }

    #[test]
    fn dice_are_read_and_written_the_same_way() {
        for (typed, meant) in [
            ("2d6+3", "2d6+3"),
            (" 2D6 + 3 ", "2d6+3"),
            ("d20", "1d20"),
            ("d%", "1d100"),
            ("1d8+2d4-1", "1d8+2d4-1"),
            ("10-d4", "10-1d4"),
            ("02d06", "2d6"),
            ("100d1000", "100d1000"),
        ] {
            assert_eq!(read(typed).to_string(), meant);
        }
    }

    #[test]
    fn words_behind_the_dice_say_what_they_are_for() {
        for (typed, dice, what_for) in [
            ("2d6+3 climbing", "2d6+3", "climbing"),
            (" 2d6 + 3   climbing  the wall ", "2d6+3", "climbing  the wall"),
            ("d20 2nd attack", "1d20", "2nd attack"),
            ("d20 über", "1d20", "über"),
            ("d20", "1d20", ""),
        ] {
            let read = read(typed);
            assert_eq!((&*read.to_string(), &*read.what_for), (dice, what_for));
        }
    }

    /// Reading looks at the text again at every space, so a long one would take seconds.
    #[test]
    fn long_text_is_refused_before_it_is_read() {
        let spaces = " ".repeat(60_000);
        for text in [format!("d6{spaces}climbing"), format!("d6{spaces}+1")] {
            let start = std::time::Instant::now();
            assert!(matches!(Dice::read(&text), Err(Error::Invalid(_))));
            assert!(start.elapsed().as_millis() < 100, "{:?}", start.elapsed());
        }
        // The longest that is allowed, in letters that take the most bytes.
        assert_eq!(read(&format!("d6 {}", "𐐨".repeat(50))).what_for.chars().count(), 50);
    }

    #[test]
    fn what_is_not_dice_or_too_much_is_refused() {
        let long = format!("d6{}", "+1".repeat(50));
        let wordy = format!("d6 {}", "x".repeat(51));
        let many = format!("d6{}", "+1".repeat(20));
        for text in [
            "",
            " ",
            "d",
            "2d",
            "5",
            "1+2",
            "hello",
            "2d6+",
            "+2d6",
            "2d6++3",
            "2d6 3",
            "2 d6",
            "2x6",
            "2d6*2",
            "2d6 * 2",
            "d20 + 5 -- no",
            "d6 d8",
            "d6climb",
            "hello d6",
            "d6 a\u{202E}b",
            &wordy,
            "-1d6",
            "0d6",
            "1d0",
            "1d1",
            "1d1001",
            "101d6",
            "60d6+41d6",
            "1d6+10001",
            "99999999999999999999d6",
            "1d99999999999999999999",
            "1d6.5",
            "1dd6",
            "٢d٦",
            "d6\0",
            &long,
            &many,
        ] {
            assert!(matches!(Dice::read(text), Err(Error::Invalid(_))), "took {text:?}");
        }
    }

    #[test]
    fn the_total_is_what_the_faces_add_up_to() {
        for _ in 0..200 {
            let Outcome { rolled, total, .. } = read("3d6-2d4+10-3").roll();
            assert_eq!((rolled[0].sides, rolled[0].faces.len(), rolled[0].minus), (6, 3, false));
            assert_eq!((rolled[1].sides, rolled[1].faces.len(), rolled[1].minus), (4, 2, true));
            assert_eq!(rolled.len(), 2);
            let sum = |one: &Rolled| one.faces.iter().map(|face| i32::from(*face)).sum::<i32>();
            assert_eq!(total, sum(&rolled[0]) - sum(&rolled[1]) + 7);
        }
    }

    #[test]
    fn every_face_comes_up_about_equally_often() {
        for sides in [2, 6, 20, 100] {
            let mut seen = vec![0_u32; sides + 1];
            let each = 2_000;
            for _ in 0..each * sides / 100 {
                let dice = read(&format!("100d{sides}"));
                for face in &dice.roll().rolled[0].faces {
                    seen[usize::from(*face)] += 1;
                }
            }
            assert_eq!(seen[0], 0);
            // Seven standard deviations: chance alone fails this less than once in a billion runs.
            let far = 7.0 * (each as f64).sqrt();
            for (face, count) in seen.iter().enumerate().skip(1) {
                let off = (f64::from(*count) - each as f64).abs();
                assert!(off < far, "{face} of {sides} came up {count} times");
            }
        }
    }
}
