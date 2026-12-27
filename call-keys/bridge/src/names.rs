//! Finds names that are easy to mistake for each other.
#![forbid(unsafe_code)]

use flutter_rust_bridge::frb;
use unicode_normalization::UnicodeNormalization;
use unicode_security::confusable_detection::skeleton;

/// What a name looks like, without case, spaces, accents and the difference between
/// letters that look alike. Two names look alike if they share a shape. A name that shows
/// nothing has none.
///
/// Which letters look alike comes from Unicode's own list, in its technical standard 39.
/// This is for warnings only: names that share no shape can still be mistaken.
#[frb(sync)]
pub fn name_shapes(name: &str) -> Vec<String> {
    let name: String = name.nfkd().filter(|&c| !is_unseen(c)).collect();
    // The list goes by case, so a letter can look like another one before or after it is
    // made small. A capital I looks like a small L, and its small letter does not.
    let mut shapes = vec![shape(&name), shape(&skeleton(&name).collect::<String>())];
    shapes.dedup();
    shapes.retain(|shape| !shape.is_empty());
    shapes
}

fn shape(name: &str) -> String {
    skeleton(&name.to_lowercase())
        .filter(|&c| !is_unseen(c))
        .map(|c| if c == 'i' { 'l' } else { c })
        .collect()
}

fn is_unseen(c: char) -> bool {
    // Accents, and the Braille sign without dots, which does not count as a space.
    c.is_whitespace() || matches!(c, '\u{300}'..='\u{36f}' | '\u{2800}')
}

#[cfg(test)]
mod tests {
    use super::*;

    fn looks_like(one: &str, other: &str) -> bool {
        let others = name_shapes(other);
        name_shapes(one).iter().any(|shape| others.contains(shape))
    }

    #[test]
    fn names_that_look_alike_match() {
        for (one, other) in [
            ("Ben", "Ben"),
            ("Ben", "bEN "),
            ("Ben Ito", "ben\u{a0}ito"),
            ("Bill", "BILL"),
            ("Bill", "BiII"),
            ("Bill", "bi1l"),
            // Cyrillic letters, alone and together with a capital I.
            ("Ben", "\u{412}\u{435}n"),
            ("bill", "\u{412}ILL"),
            ("\u{41d}\u{438}\u{43d}\u{430}", "\u{43d}\u{438}\u{43d}\u{430}"),
            // Wide letters, letters made for mathematics, and letters in circles.
            ("Ben", "\u{ff22}\u{ff45}\u{ff4e}"),
            ("Ben", "\u{1d401}\u{1d41e}\u{1d427}"),
            ("Ben", "\u{24b7}\u{24d4}\u{24dd}"),
            // Nothing to see: a joiner, a filler and an empty Braille sign.
            ("Ben", "B\u{200d}e\u{3164}n\u{2800}"),
            // An accent, or a dot below, is easy to miss.
            ("Ben", "B\u{e9}n"),
            ("Ben", "B\u{1eb9}n"),
            ("rnia", "mia"),
            ("Mia", "mia"),
        ] {
            assert!(looks_like(one, other), "{one} and {other}");
            assert!(looks_like(other, one), "{other} and {one}");
        }
    }

    #[test]
    fn other_names_do_not_match() {
        for (one, other) in [
            ("Ben", "Tess"),
            ("Ben", "Benn"),
            ("Ben", "Ben 2"),
            ("Ben", ""),
            // Two names that show nothing at all.
            (" ", "\u{200b}"),
            // Vowel signs are letters, unlike accents.
            ("\u{915}\u{93f}", "\u{915}\u{940}"),
        ] {
            assert!(!looks_like(one, other), "{one} and {other}");
        }
    }
}
