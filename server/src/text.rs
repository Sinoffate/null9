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
    if value.chars().any(|c| c.is_control() || is_invisible(c)) {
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

/// Text direction controls and zero-width characters, except the joiners that
/// some scripts and emoji need.
fn is_invisible(c: char) -> bool {
    matches!(c, '\u{200B}' | '\u{200E}' | '\u{200F}' | '\u{202A}'..='\u{202E}'
        | '\u{2028}' | '\u{2029}' | '\u{2060}'..='\u{2069}' | '\u{FEFF}')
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
