//! What the app and this program say to each other.
//!
//! The app writes one line of JSON for each [`Command`]. Anything unknown or too long is an
//! error, and the program then ends. It also ends when the app closes the pipe.
//!
//! The program answers with [`Answer`]s: a byte for the kind, the length in 4 bytes, the lowest
//! first, and then that many bytes.

use std::io::{self, BufRead, Read, Write};

use serde::Deserialize;

use crate::keys::Key;
use crate::picture::{COLUMNS, ROWS};

/// Longer than any message but a huge paste, which the app must refuse.
const LONGEST_LINE: u64 = 4 * 1024 * 1024;

#[derive(Debug, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    /// Start the shell. This comes first, and only once.
    Start(Size),
    Size(Size),
    Key(Key),
    /// Typed text without control characters.
    Text(String),
    Paste(String),
    /// Give the app one picture, as soon as there is something new, or at once and with every
    /// row. There is never more than one on its way for each side, so the app sets the pace. Only
    /// the last one, when the shell has ended, comes without asking.
    Picture {
        #[serde(rename = "for")]
        side: Side,
        #[serde(default)]
        whole: bool,
    },
    /// Give the app a picture of what the call would see, for the person to agree to.
    Look,
    /// The call may see it from now on. Lines that left at the top before this are never in a
    /// picture for the call.
    Show(Start),
    /// Make no picture for the call until the next `Show`.
    Hide,
    /// Say whether something runs in the shell.
    Busy,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Side {
    /// The window of the person who shares.
    Window,
    /// Everyone else.
    Call,
}

/// What the call sees first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Start {
    /// Nothing, until something new is printed.
    Empty,
    /// The picture with this number, the last one that [`Command::Look`] gave. If anything on
    /// the screen has changed since, the call sees nothing, and [`Why::Changed`] comes.
    LookedAt(u32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Size {
    pub columns: u16,
    pub rows: u8,
}

impl Command {
    fn makes_sense(&self) -> bool {
        match self {
            Command::Start(size) | Command::Size(size) => {
                COLUMNS.contains(&size.columns) && ROWS.contains(&size.rows)
            }
            _ => true,
        }
    }
}

/// The next command, or `None` once the app has closed the pipe.
pub fn read(from: &mut impl BufRead) -> io::Result<Option<Command>> {
    let mut line = vec![];
    from.take(LONGEST_LINE).read_until(b'\n', &mut line)?;
    if line.is_empty() {
        return Ok(None);
    }
    // The cause is left out, because it can hold what was typed.
    let wrong = || io::Error::from(io::ErrorKind::InvalidData);
    if line.pop() != Some(b'\n') {
        return Err(wrong());
    }
    let command: Command = serde_json::from_slice(&line).map_err(|_| wrong())?;
    if command.makes_sense() { Ok(Some(command)) } else { Err(wrong()) }
}

#[derive(Debug, PartialEq)]
pub enum Answer {
    /// The shell runs.
    Started,
    Picture(Side, Vec<u8>),
    /// There is no picture for the call after this one, until the next `Show`.
    Hidden(Why),
    Busy(bool),
    /// Only for the person who shares. It must never go to the call.
    Look(Vec<u8>),
    /// The last answer. The program may also end without it.
    Ended(End),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Why {
    Asked = 0,
    /// Something can come back to the screen that was hidden when it was last shown, and that
    /// the person has not looked at. Ask them again.
    OldText = 1,
    /// The screen is no longer the one that the person agreed to. Ask them again.
    Changed = 2,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum End {
    /// The shell ended by itself.
    Shell = 0,
    /// The app runs as an administrator.
    Administrator = 1,
    /// The shell could not be started.
    NoShell = 2,
    /// The app said something wrong.
    Command = 3,
}

impl Answer {
    pub fn write(&self, to: &mut impl Write) -> io::Result<()> {
        let byte;
        let (kind, body): (u8, &[u8]) = match self {
            Answer::Started => (0, &[]),
            Answer::Picture(Side::Window, picture) => (1, picture),
            Answer::Picture(Side::Call, picture) => (2, picture),
            Answer::Hidden(why) => {
                byte = [*why as u8];
                (3, &byte)
            }
            Answer::Busy(is_busy) => {
                byte = [u8::from(*is_busy)];
                (4, &byte)
            }
            Answer::Ended(end) => {
                byte = [*end as u8];
                (5, &byte)
            }
            Answer::Look(picture) => (6, picture),
        };
        let mut all = vec![kind];
        all.extend((body.len() as u32).to_le_bytes());
        all.extend(body);
        to.write_all(&all)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::keys::Name;

    fn read_all(text: &str) -> io::Result<Vec<Command>> {
        let mut from = text.as_bytes();
        std::iter::from_fn(|| read(&mut from).transpose()).collect()
    }

    #[test]
    fn every_command_can_be_read() {
        let commands = read_all(
            r#"{"start":{"columns":80,"rows":24}}
{"size":{"columns":300,"rows":100}}
{"key":{"name":{"char":"c"},"ctrl":true}}
{"key":{"name":"page_up"}}
{"key":{"name":{"f":5}}}
{"text":"é"}
{"paste":"a\nb"}
{"picture":{"for":"window"}}
{"picture":{"for":"call","whole":true}}
"look"
{"show":"empty"}
{"show":{"looked_at":7}}
"hide"
"busy"
"#,
        );
        let key = |name, ctrl| Command::Key(Key { name, ctrl, alt: false, shift: false });
        assert_eq!(
            commands.unwrap(),
            [
                Command::Start(Size { columns: 80, rows: 24 }),
                Command::Size(Size { columns: 300, rows: 100 }),
                key(Name::Char('c'), true),
                key(Name::PageUp, false),
                key(Name::F(5), false),
                Command::Text("é".into()),
                Command::Paste("a\nb".into()),
                Command::Picture { side: Side::Window, whole: false },
                Command::Picture { side: Side::Call, whole: true },
                Command::Look,
                Command::Show(Start::Empty),
                Command::Show(Start::LookedAt(7)),
                Command::Hide,
                Command::Busy,
            ]
        );
    }

    #[test]
    fn anything_else_is_an_error() {
        for line in [
            "\n",
            "{}\n",
            "\"stop\"\n",
            "\"hide\"",
            "{\"start\":{\"columns\":19,\"rows\":24}}\n",
            "{\"start\":{\"columns\":80,\"rows\":101}}\n",
            "{\"size\":{\"columns\":301,\"rows\":24}}\n",
            "{\"size\":{\"columns\":80,\"rows\":24,\"x\":1}}\n",
            "{\"show\":{}}\n",
            "\"show\"\n",
            "{\"show\":{\"looked_at\":-1}}\n",
            "{\"key\":{\"name\":\"any\"}}\n",
        ] {
            assert!(read_all(line).is_err(), "{line:?}");
        }
        assert!(read(&mut io::repeat(b'x').take(u64::MAX).buffered()).is_err());
    }

    trait Buffered: Read + Sized {
        fn buffered(self) -> io::BufReader<Self> {
            io::BufReader::new(self)
        }
    }

    impl<R: Read> Buffered for R {}
}
