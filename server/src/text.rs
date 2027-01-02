//! Checks on text that people type in.

use std::fmt::Display;

use unicode_properties::{
    GeneralCategory, UnicodeEmoji, UnicodeGeneralCategory, emoji::is_regional_indicator,
};

use crate::error::{Error, Result, invalid};

pub const MESSAGE_CHARS: usize = 8_000;
pub const QUOTE_CHARS: usize = 300;
/// More than twice the fullest real screenshot in the trial.
const PICTURE_CHARS: usize = 8_000;
pub const PAGE_CHARS: usize = 10_000;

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

/// The most hidden characters in a row at the end of a picture that was cut: those of a flag.
const CUT_PICTURE_CHARS: usize = 8;

/// Words from a program that anyone may have written, such as a game server. Cuts them
/// instead of refusing them. `None` if nothing is left to see.
pub fn from_stranger(value: &str, max: usize) -> Option<String> {
    // Minecraft's colors are this sign and one more character.
    let mut chars = value.chars();
    let mut plain = String::new();
    while let Some(c) = chars.next() {
        if c == '\u{A7}' {
            chars.next();
        } else if !c.is_control() && !is_invisible(c) {
            plain.push(c);
        }
        // Trimming below can take a few more away.
        if plain.len() > max * 8 {
            break;
        }
    }
    let whole = plain.trim();
    let mut plain: String = whole.chars().take(max).collect();
    // The cut can go through a picture made of several characters.
    if plain.len() < whole.len() {
        for _ in 0..CUT_PICTURE_CHARS {
            if hides_something(&plain) {
                plain.pop();
            }
        }
    }
    let plain = plain.trim_end();
    (!plain.is_empty() && !hides_something(plain)).then(|| plain.to_owned())
}

/// What someone says about themselves.
pub fn about(value: &str) -> Result<String> {
    lines("The text about you", value, 300, 10)
}

/// What someone said, typed by hand.
pub fn quote(value: &str) -> Result<String> {
    const FIELD: &str = "The quote";
    let value = lines(FIELD, value, QUOTE_CHARS, 10)?;
    if value.is_empty() {
        return invalid(format!("{FIELD} is empty."));
    }
    Ok(value)
}

/// A few lines, or nothing.
pub fn lines(field: &str, value: &str, max: usize, most_lines: usize) -> Result<String> {
    let lines: Vec<&str> = value.trim().lines().map(str::trim_end).collect();
    if lines.iter().any(|line| hides_something(line)) {
        return invalid(format!("{field} contains characters that are not allowed."));
    }
    let value = lines.join("\n");
    at_most(field, value.chars().count(), max)?;
    if lines.len() > most_lines {
        return invalid(format!("{field} has more than {most_lines} lines."));
    }
    Ok(value)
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

/// What a program read in a picture. Signs that nobody can see are left out instead of refused,
/// because a misread one is no reason to lose the rest.
pub fn words_in_picture(value: &str) -> Result<String> {
    let value: String = value
        .chars()
        .map(|c| if c == '\t' { ' ' } else { c })
        .filter(|&c| c == '\n' || !c.is_control() && !is_invisible(c))
        .collect();
    let value = value.trim();
    at_most("The text in the picture", value.chars().count(), PICTURE_CHARS)?;
    Ok(value.to_owned())
}

/// A longer text that people write together. May be empty.
pub fn page(value: &str) -> Result<&str> {
    if value.contains('\0') {
        return invalid("The text contains characters that are not allowed.");
    }
    at_most("The text", value.chars().count(), PAGE_CHARS)?;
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

/// Whether a message has `@ai` as a word of its own.
pub fn asks_ai(body: &str) -> bool {
    let is_part = |c: char| c.is_alphanumeric() || c == '_';
    let body = body.to_lowercase();
    body.match_indices("@ai").any(|(at, word)| {
        !body[..at].ends_with(is_part) && !body[at + word.len()..].starts_with(is_part)
    })
}

/// What is left of a text that a program wrote: letters, digits, signs, spaces and line ends.
/// Everything else goes, so that nothing in it can hide or change how the rest looks. Also says
/// whether it was longer than `max`.
pub fn plain(value: &str, max: usize) -> (String, bool) {
    let mut kept = String::new();
    let mut marks = 0;
    let chars: Vec<char> = value.replace("\r\n", "\n").chars().collect();
    let mut at = 0;
    while at < chars.len() {
        let c = if chars[at] == '\t' { ' ' } else { chars[at] };
        let is_mark = matches!(
            c.general_category(),
            GeneralCategory::NonspacingMark | GeneralCategory::EnclosingMark
        );
        marks = if is_mark { marks + 1 } else { 0 };
        let is_fine = c == '\n'
            || is_visible(c) && marks <= MOST_MARKS
            || works_here(&chars, at, kept.chars().next_back());
        if is_fine {
            kept.push(c);
        }
        at += 1;
        if c == '\u{1F3F4}' {
            let length = region_length(&chars[at..]);
            kept.extend(&chars[at..at + length]);
            at += length;
        }
    }
    let kept = kept.trim();
    let mut chars = kept.char_indices();
    match chars.nth(max) {
        Some((end, _)) => (kept[..end].trim_end().to_owned(), true),
        None => (kept.to_owned(), false),
    }
}

/// More than any language stacks on one letter. A pile of them would cover other lines.
const MOST_MARKS: usize = 4;

fn is_visible(c: char) -> bool {
    use GeneralCategory::*;
    let is_kind = match c.general_category() {
        UppercaseLetter | LowercaseLetter | TitlecaseLetter | ModifierLetter | OtherLetter
        | NonspacingMark | SpacingMark | EnclosingMark | DecimalNumber | LetterNumber
        | OtherNumber | ConnectorPunctuation | DashPunctuation | OpenPunctuation
        | ClosePunctuation | InitialPunctuation | FinalPunctuation | OtherPunctuation
        | MathSymbol | CurrencySymbol | ModifierSymbol | OtherSymbol | SpaceSeparator => true,
        LineSeparator | ParagraphSeparator | Control | Format | Surrogate | PrivateUse
        | Unassigned => false,
    };
    // Some of these kinds have members without a picture.
    is_kind && !is_invisible(c) && !matches!(c, '\u{FE0E}' | '\u{FE0F}')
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
        let fine = match c {
            '\u{200C}' | '\u{200D}' | '\u{FE0E}' | '\u{FE0F}' => works_here(&chars, at, before),
            '\u{1F3F4}' => {
                at += region_length(&chars[at + 1..]);
                true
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

/// Whether this is a character that nobody can see, in one of the places where it does its work.
/// `before` is what stands before it.
fn works_here(chars: &[char], at: usize, before: Option<char>) -> bool {
    let before = before.unwrap_or('\0');
    let after = chars.get(at + 1).copied().unwrap_or('\0');
    match chars[at] {
        joiner @ ('\u{200C}' | '\u{200D}') => can_join(before, joiner, after),
        // Selects the colourful or the plain form of a symbol, or makes a keycap.
        '\u{FE0E}' | '\u{FE0F}' => is_symbol(before) || is_keycap(before) && after == '\u{20E3}',
        _ => false,
    }
}

/// Joiners are for joined emoji, for Persian and its relatives, and for Indian scripts,
/// where they stand next to the sign that drops a vowel. Elsewhere they do nothing.
fn can_join(before: char, joiner: char, after: char) -> bool {
    if joiner == '\u{200D}' && is_symbol(after) {
        return is_symbol(before) || is_skin_tone(before) || before == '\u{FE0F}';
    }
    let indian = |c| matches!(c, '\u{900}'..='\u{DFF}');
    joiner == '\u{200C}' && is_arabic(before) && is_arabic(after)
        || indian(before) && indian(after) && (drops_vowel(before) || drops_vowel(after))
}

fn is_arabic(c: char) -> bool {
    let block = matches!(c, '\u{600}'..='\u{6FF}' | '\u{750}'..='\u{77F}' | '\u{870}'..='\u{8FF}');
    block && c.is_alphabetic()
}

/// The virama of each Indian script.
fn drops_vowel(c: char) -> bool {
    matches!(
        c,
        '\u{94D}'
            | '\u{9CD}'
            | '\u{A4D}'
            | '\u{ACD}'
            | '\u{B4D}'
            | '\u{BCD}'
            | '\u{C4D}'
            | '\u{CCD}'
            | '\u{D4D}'
            | '\u{DCA}'
    )
}

/// An emoji that is a picture by itself.
fn is_symbol(c: char) -> bool {
    c.is_emoji_char() && !is_keycap(c) && !is_skin_tone(c) && !is_regional_indicator(c)
}

fn is_keycap(c: char) -> bool {
    matches!(c, '0'..='9' | '#' | '*')
}

fn is_skin_tone(c: char) -> bool {
    matches!(c, '\u{1F3FB}'..='\u{1F3FF}')
}

/// How many hidden letters after a black flag say that it is England's, Scotland's or
/// Wales's. Those are the only ones with a picture.
fn region_length(after: &[char]) -> usize {
    let hidden = |c: char| char::from_u32(0xE0000 + u32::from(c));
    let known = ["gbeng\u{7F}", "gbsct\u{7F}", "gbwls\u{7F}"];
    let is = |region: &&str| region.chars().map(hidden).eq(after.iter().take(6).map(|c| Some(*c)));
    if known.iter().any(is) { 6 } else { 0 }
}

/// Text direction controls, blank letters and characters without a picture. The ones
/// that are sometimes needed are in `hides_something`.
fn is_invisible(c: char) -> bool {
    matches!(c, '\u{AD}' | '\u{34F}' | '\u{61C}' | '\u{115F}' | '\u{1160}'
        | '\u{17B4}' | '\u{17B5}' | '\u{180B}'..='\u{180F}' | '\u{200B}' | '\u{200E}'
        | '\u{200F}' | '\u{2028}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{2800}'
        | '\u{3164}' | '\u{FE00}'..='\u{FE0D}' | '\u{FEFF}' | '\u{FFA0}'
        | '\u{FFF0}'..='\u{FFFC}' | '\u{13430}'..='\u{13442}' | '\u{16FE4}'
        | '\u{1BCA0}'..='\u{1BCA3}' | '\u{1D159}' | '\u{1D173}'..='\u{1D17A}'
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
    fn words_from_strangers_are_cut_and_cleaned() {
        for (said, shown) in [
            (" Crossroads ", Some("Crossroads")),
            ("\u{A7}aGreen\u{A7}r \u{A7}", Some("Green")),
            ("a\u{202E}b\0c\n", Some("abc")),
            ("12345678901234", Some("1234567890")),
            ("123456789 1", Some("123456789")),
            ("\u{3164}\u{200B}", None),
            ("a\u{200D}b", None),
            ("12345678👩\u{200D}💻", Some("12345678👩")),
            ("12345🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}", Some("12345🏴")),
            ("", None),
        ] {
            assert_eq!(from_stranger(said, 10).as_deref(), shown, "{said:?}");
        }
        assert!(from_stranger(&"\u{A7}a".repeat(100_000), 10).is_none());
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
            // Other hidden text in a flag, and a flag that has no picture.
            "🏴\u{E0068}\u{E0069}\u{E007F}",
            "🏴\u{E0075}\u{E0073}\u{E0063}\u{E0061}\u{E007F}",
            "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}",
            "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}\u{E007F}",
            // Characters without a picture.
            "\u{1D159}",
            "\u{13430}",
            "\u{13442}",
            "\u{16FE4}",
            "\u{FFFC}",
            // Joiners and selectors where they do nothing.
            "東\u{200D}京",
            "한\u{200D}국",
            "さ\u{200C}く",
            "ש\u{200D}ל",
            "ệ\u{200D}ể",
            "क\u{200D}ख",
            "س\u{200D}ل",
            "س\u{200C}\u{200C}ل",
            "1\u{200D}2",
            "👍\u{FE0F}\u{FE0F}",
            "👍\u{200D}\u{FE0F}\u{200D}\u{FE0F}",
            "👍🏽\u{FE0F}",
            "Jose\u{301}\u{FE0F}",
            "—\u{FE0F}",
            "1\u{FE0F}",
            "a\u{FE0F}\u{20E3}",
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
            "র\u{200D}্যাব",
            "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}",
            "🏴\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}",
            "🏳\u{FE0F}\u{200D}🌈",
            "👁\u{FE0F}\u{200D}🗨\u{FE0F}",
            "👨\u{200D}👩\u{200D}👧",
            "☀\u{FE0E}",
            "Jose\u{301}",
            "Zoë 東京 한국",
        ] {
            assert_eq!(name("Name", good, 40).unwrap(), good);
        }
    }

    #[test]
    fn text_about_someone_is_a_few_plain_lines() {
        assert_eq!(about(" Hi \r\n\nI fix bikes 🚲 ").unwrap(), "Hi\n\nI fix bikes 🚲");
        assert_eq!(about(" \n ").unwrap(), "");
        assert!(about(&"é".repeat(300)).is_ok());
        for bad in ["a\u{202E}b", "a\tb", "a\rb", &"é".repeat(301), &"a\n".repeat(11)] {
            assert!(about(bad).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn what_a_program_wrote_is_cut_down_to_what_people_can_see() {
        for same in [
            "Zoë 東京 한국\n\n1. <b>\"x\"</b> $5 → €3",
            "👩\u{200D}💻 می\u{200C}خواهم क्\u{200D}ष 1\u{FE0F}\u{20E3} ❤\u{FE0F}",
            "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} e\u{301}\u{323}",
        ] {
            assert_eq!(plain(same, 100), (same.into(), false));
        }
        for hidden in [
            '\0',
            '\u{7}',
            '\u{1B}',
            '\r',
            '\u{85}',
            '\u{AD}',
            '\u{34F}',
            '\u{61C}',
            '\u{115F}',
            '\u{180E}',
            '\u{200B}',
            '\u{200D}',
            '\u{200E}',
            '\u{200F}',
            '\u{2028}',
            '\u{2029}',
            '\u{202A}',
            '\u{202E}',
            '\u{2060}',
            '\u{2066}',
            '\u{2069}',
            '\u{2800}',
            '\u{3164}',
            '\u{E000}',
            '\u{FE0F}',
            '\u{FEFF}',
            '\u{FFF9}',
            '\u{FFFE}',
            '\u{E0041}',
            '\u{F0000}',
            // Not a character yet.
            '\u{378}',
        ] {
            assert_eq!(plain(&format!("a{hidden}b"), 9).0, "ab", "{hidden:?}");
        }
        assert_eq!(plain("a\tb\r\nc", 9).0, "a b\nc");
        assert_eq!(plain(&format!("a{}b", "\u{301}".repeat(50)), 99).0.chars().count(), 6);
        assert_eq!(plain("🏴\u{E0067}\u{E007F}", 9).0, "🏴");
        assert_eq!(plain("  \n\u{200B} ", 9), (String::new(), false));
        assert_eq!(plain("abc d", 4), ("abc".into(), true));
    }

    #[test]
    fn asking_the_ai_takes_a_word_of_its_own() {
        for asks in ["@ai", "hi @AI, why?", "(@ai)", "@aid @ai"] {
            assert!(asks_ai(asks), "{asks}");
        }
        for not in ["ai", "@aid", "a@ai", "@ai2", "@ai_", "@ aı", "@aié"] {
            assert!(!asks_ai(not), "{not}");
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
