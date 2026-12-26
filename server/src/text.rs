//! Checks on text that people type in.

use std::fmt::Display;

use crate::error::{Error, Result, invalid};

pub const MESSAGE_CHARS: usize = 8_000;

/// A one-line name: trimmed, not empty, and free of invisible control characters
/// that could make it look like another name.
pub fn name(field: &str, value: &str, max: usize) -> Result<String> {
    let value = value.trim();
    if value.is_empty() {
        return invalid(format!("{field} is empty."));
    }
    line(field, value, max)
}

/// Like `name`, but may be empty.
pub fn line(field: &str, value: &str, max: usize) -> Result<String> {
    let value = value.trim();
    if hides_something(value) {
        return invalid(format!("{field} contains characters that are not allowed."));
    }
    at_most(field, value.chars().count(), max)?;
    Ok(value.to_owned())
}

/// Message text keeps its line breaks and spacing, which matter in code.
pub fn message(value: &str, has_files: bool) -> Result<&str> {
    if value.trim().is_empty() && !has_files {
        return invalid("The message is empty.");
    }
    if value.contains('\0') {
        return invalid("The message contains characters that are not allowed.");
    }
    at_most("The message", value.chars().count(), MESSAGE_CHARS)?;
    Ok(value)
}

pub fn username(value: &str) -> Result<String> {
    let value = value.trim().to_ascii_lowercase();
    let valid = (2..=32).contains(&value.len())
        && value
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b"._-".contains(&b));
    if !valid {
        return invalid(
            "A username has 2 to 32 characters: letters a to z, digits, dots, dashes and underscores.",
        );
    }
    Ok(value)
}

pub fn password(value: &str) -> Result<()> {
    if value.chars().count() < 10 {
        return invalid("A password needs at least 10 characters.");
    }
    if value.len() > 1_000 {
        return invalid("That password is too long.");
    }
    Ok(())
}

pub fn at_most<T: PartialOrd + Display>(field: &str, value: T, max: T) -> Result<()> {
    if value > max {
        return Err(Error::Invalid(format!("{field} is over the limit of {max}.")));
    }
    Ok(())
}

/// Finds characters that nobody can see, which could make a name look empty or like
/// another one. Some scripts and emoji are built with such characters, so those pass
/// in the places where they do their work.
fn hides_something(value: &str) -> bool {
    let chars: Vec<char> = value.chars().collect();
    let mut at = 0;
    while at < chars.len() {
        let c = chars[at];
        let before = at.checked_sub(1).map(|i| chars[i]);
        let after = chars.get(at + 1).copied();
        let fine = match c {
            // Joiners, for Persian, Indian scripts and joined emoji. Latin, Greek and
            // Cyrillic have no use for them.
            '\u{200C}' | '\u{200D}' => before.is_some_and(can_join) && after.is_some_and(can_join),
            // Selects the colourful or the plain form of a symbol, or makes a keycap.
            '\u{FE0E}' | '\u{FE0F}' => {
                before.is_some_and(|b| b > '\u{A0}' && !b.is_alphabetic() && !is_invisible(b))
                    || after == Some('\u{20E3}')
            }
            // Spells out which region's flag this is, such as Scotland's.
            '\u{1F3F4}' => {
                let tags = chars[at + 1..].iter().take_while(|c| is_tag(**c)).count();
                at += tags;
                tags == 0 || chars[at] == '\u{E007F}'
            }
            _ => !c.is_control() && !is_invisible(c),
        };
        if !fine {
            return true;
        }
        at += 1;
    }
    false
}

fn can_join(c: char) -> bool {
    c >= '\u{590}' && !matches!(c, '\u{200C}' | '\u{200D}') && !is_invisible(c)
}

fn is_tag(c: char) -> bool {
    matches!(c, '\u{E0020}'..='\u{E007F}')
}

/// Text direction controls, blank letters and characters without a picture. The ones
/// that are sometimes needed are in `hides_something`.
fn is_invisible(c: char) -> bool {
    matches!(c, '\u{AD}' | '\u{34F}' | '\u{61C}' | '\u{115F}' | '\u{1160}'
        | '\u{17B4}' | '\u{17B5}' | '\u{180B}'..='\u{180F}' | '\u{200B}' | '\u{200E}'
        | '\u{200F}' | '\u{2028}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{2800}'
        | '\u{3164}' | '\u{FE00}'..='\u{FE0D}' | '\u{FEFF}' | '\u{FFA0}'
        | '\u{FFF0}'..='\u{FFFB}' | '\u{1BCA0}'..='\u{1BCA3}' | '\u{1D173}'..='\u{1D17A}'
        | '\u{E0000}'..='\u{E0FFF}')
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_reject_hidden_characters() {
        assert_eq!(name("Name", "  Café 🎧 ", 10).unwrap(), "Café 🎧");
        for bad in ["", "   ", "a\u{202E}b", "a\nb", "a\0b", "12345678901"] {
            assert!(name("Name", bad, 10).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn names_cannot_look_empty_or_like_another_name() {
        for bad in [
            "\u{3164}",
            "\u{2800}",
            "\u{200D}",
            "a\u{AD}b",
            "a\u{61C}b",
            "a\u{180E}b",
            "a\u{E0041}b",
            "a\u{200D}b",
            "a\u{FE0F}b",
            "👍\u{200D}",
            "👩\u{200D}\u{200D}💻",
            "🏴\u{E0067}",
            "🏴\u{E0067}\u{E007F}\u{E007F}\u{E0067}",
        ] {
            assert!(name("Name", bad, 40).is_err(), "{bad:?}");
        }
        for good in [
            "👩\u{200D}💻",
            "👩🏽\u{200D}❤\u{FE0F}\u{200D}👨🏿",
            "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} Ann",
            "🏴",
            "🏴\u{200D}☠\u{FE0F}",
            "🇨🇦",
            "1\u{FE0F}\u{20E3}",
            "می\u{200C}خواهم",
            "क्\u{200D}ष",
            "Zoë 東京 한국",
        ] {
            assert_eq!(name("Name", good, 40).unwrap(), good);
        }
    }

    #[test]
    fn usernames_are_lowercase_ascii() {
        assert_eq!(username(" Jo.Ann_9 ").unwrap(), "jo.ann_9");
        for bad in ["a", "jo ann", "jörg", &"a".repeat(33)] {
            assert!(username(bad).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn messages_keep_their_spacing() {
        assert_eq!(message("  if x:\n\ty", false).unwrap(), "  if x:\n\ty");
        assert!(message(" \n ", false).is_err());
        assert!(message("", true).is_ok());
        assert!(message(&"é".repeat(MESSAGE_CHARS), false).is_ok());
        assert!(message(&"é".repeat(MESSAGE_CHARS + 1), false).is_err());
    }
}
