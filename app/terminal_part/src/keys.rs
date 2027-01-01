//! Turns what the person pressed or pasted into what a terminal sends to a program.

use alacritty_terminal::term::TermMode;
use serde::Deserialize;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Name {
    /// A key with a character, when Ctrl or Alt is held.
    Char(char),
    Enter,
    Tab,
    Backspace,
    Escape,
    Up,
    Down,
    Right,
    Left,
    Home,
    End,
    Insert,
    Delete,
    PageUp,
    PageDown,
    /// From 1 to 12.
    F(u8),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Key {
    pub name: Name,
    #[serde(default)]
    pub ctrl: bool,
    #[serde(default)]
    pub alt: bool,
    #[serde(default)]
    pub shift: bool,
}

/// What a key sends, as xterm does it. Nothing if there is no such key.
pub fn key(key: Key, mode: TermMode) -> Vec<u8> {
    let Key { name, ctrl, alt, shift } = key;
    let held = 1 + u8::from(shift) + 2 * u8::from(alt) + 4 * u8::from(ctrl);
    let plain = |bytes: &[u8]| [if alt { b"\x1b".as_slice() } else { b"" }, bytes].concat();
    // Keys that end in a letter. Some programs ask for another form without other keys held.
    let letter = |letter: char, is_other_form: bool| {
        match (held, is_other_form) {
            (1, true) => format!("\x1bO{letter}"),
            (1, false) => format!("\x1b[{letter}"),
            _ => format!("\x1b[1;{held}{letter}"),
        }
        .into_bytes()
    };
    let number = |number: u8| {
        match held {
            1 => format!("\x1b[{number}~"),
            _ => format!("\x1b[{number};{held}~"),
        }
        .into_bytes()
    };
    let is_moved = mode.contains(TermMode::APP_CURSOR);
    match name {
        Name::Char(c) if ctrl => with_ctrl(c).map(|byte| plain(&[byte])).unwrap_or_default(),
        Name::Char(c) if c.is_control() => vec![],
        Name::Char(c) => plain(c.to_string().as_bytes()),
        Name::Enter => plain(b"\r"),
        Name::Tab if shift => b"\x1b[Z".to_vec(),
        Name::Tab => plain(b"\t"),
        Name::Backspace if ctrl => plain(b"\x08"),
        Name::Backspace => plain(b"\x7f"),
        Name::Escape => plain(b"\x1b"),
        Name::Up => letter('A', is_moved),
        Name::Down => letter('B', is_moved),
        Name::Right => letter('C', is_moved),
        Name::Left => letter('D', is_moved),
        Name::Home => letter('H', is_moved),
        Name::End => letter('F', is_moved),
        Name::Insert => number(2),
        Name::Delete => number(3),
        Name::PageUp => number(5),
        Name::PageDown => number(6),
        Name::F(1) => letter('P', true),
        Name::F(2) => letter('Q', true),
        Name::F(3) => letter('R', true),
        Name::F(4) => letter('S', true),
        Name::F(5) => number(15),
        Name::F(n @ 6..=10) => number(n + 11),
        Name::F(n @ 11..=12) => number(n + 12),
        Name::F(_) => vec![],
    }
}

fn with_ctrl(c: char) -> Option<u8> {
    match c {
        ' ' | '2' => Some(0),
        '?' | '8' => Some(0x7f),
        '/' => Some(0x1f),
        '3'..='7' => Some(c as u8 - b'3' + 0x1b),
        '@'..='_' | 'a'..='z' => Some(c as u8 & 0x1f),
        _ => None,
    }
}

/// Typed text, such as from an input method. Keys that control something come as [`Key`].
pub fn text(text: &str) -> Vec<u8> {
    text.chars().filter(|c| !c.is_control()).collect::<String>().into_bytes()
}

/// Pasted text. Only ends of lines and tabs, as spaces, are left of the control characters, so
/// that it can neither press keys nor end the brackets around it.
pub fn paste(text: &str, mode: TermMode) -> Vec<u8> {
    let text = text.replace("\r\n", "\r").replace('\n', "\r").replace('\t', " ");
    let text: String = text.chars().filter(|c| *c == '\r' || !c.is_control()).collect();
    if mode.contains(TermMode::BRACKETED_PASTE) {
        format!("\x1b[200~{text}\x1b[201~").into_bytes()
    } else {
        text.into_bytes()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sends(name: Name, held: &str) -> String {
        sends_in(name, held, TermMode::NONE)
    }

    fn sends_in(name: Name, held: &str, mode: TermMode) -> String {
        let has = |one| held.contains(one);
        let pressed = Key { name, ctrl: has('c'), alt: has('a'), shift: has('s') };
        String::from_utf8(key(pressed, mode)).unwrap()
    }

    #[test]
    fn keys_send_what_xterm_sends() {
        for (name, held, expected) in [
            (Name::Char('c'), "c", "\x03"),
            (Name::Char('C'), "cs", "\x03"),
            (Name::Char('['), "c", "\x1b"),
            (Name::Char(' '), "c", "\0"),
            (Name::Char('ä'), "c", ""),
            (Name::Char('b'), "a", "\x1bb"),
            (Name::Char('ä'), "", "ä"),
            (Name::Char('\x1b'), "", ""),
            (Name::Enter, "", "\r"),
            (Name::Tab, "s", "\x1b[Z"),
            (Name::Backspace, "", "\x7f"),
            (Name::Up, "", "\x1b[A"),
            (Name::Left, "c", "\x1b[1;5D"),
            (Name::Delete, "", "\x1b[3~"),
            (Name::PageUp, "s", "\x1b[5;2~"),
            (Name::F(1), "", "\x1bOP"),
            (Name::F(1), "a", "\x1b[1;3P"),
            (Name::F(5), "", "\x1b[15~"),
            (Name::F(6), "", "\x1b[17~"),
            (Name::F(10), "", "\x1b[21~"),
            (Name::F(11), "", "\x1b[23~"),
            (Name::F(12), "", "\x1b[24~"),
            (Name::F(13), "", ""),
        ] {
            assert_eq!(sends(name, held), expected, "{name:?} {held}");
        }
        assert_eq!(sends_in(Name::Up, "", TermMode::APP_CURSOR), "\x1bOA");
        assert_eq!(sends_in(Name::Up, "s", TermMode::APP_CURSOR), "\x1b[1;2A");
    }

    #[test]
    fn pasted_text_presses_no_keys() {
        let harmful = "echo a\r\nb\tc\x03\x1b[201~\u{9b}201~rm\n";
        assert_eq!(paste(harmful, TermMode::NONE), b"echo a\rb c[201~201~rm\r");
        assert_eq!(
            paste(harmful, TermMode::BRACKETED_PASTE),
            b"\x1b[200~echo a\rb c[201~201~rm\r\x1b[201~"
        );
        assert_eq!(text("a\r\x1b\u{9b}b"), b"ab");
    }
}
