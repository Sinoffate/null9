//! The app's side: starts the locked program and believes nothing that it says.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
use linux as system;
#[cfg(windows)]
use windows as system;

use std::{
    io::{self, Read},
    path::{Path, PathBuf},
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};

use crate::{
    LARGEST_ADD_ON, LARGEST_ANSWER, LARGEST_TEXT, Right, Stop,
    wire::{self, Request, Task},
};

/// How long the program gets for everything, from its start to its answer.
const PATIENCE: Duration = Duration::from_secs(5);

pub struct Launcher {
    program: PathBuf,
}

/// What the person gives to one run. `None` is a right that they didn't give.
#[derive(Clone, Copy, Default)]
pub struct Given<'a> {
    pub typed: Option<&'a str>,
    pub message: Option<&'a str>,
}

impl Launcher {
    /// `program` is the full path of `null9-extension`.
    pub fn new(program: impl AsRef<Path>) -> Self {
        Self { program: program.as_ref().to_owned() }
    }

    /// The rights that the add-on asks for, to show before it is installed. It doesn't run.
    pub fn look(&self, add_on: &[u8]) -> Result<Vec<Right>, Stop> {
        let bytes = self.ask(Task::Look, add_on, Given::default())?;
        let mut rights = Vec::new();
        for byte in bytes {
            let right = *Right::ALL.get(usize::from(byte)).ok_or(Stop::Ended)?;
            if rights.contains(&right) {
                return Err(Stop::Ended);
            }
            rights.push(right);
        }
        Ok(rights)
    }

    /// Runs the add-on once, in a new program, and returns its answer.
    pub fn run(&self, add_on: &[u8], given: Given<'_>) -> Result<String, Stop> {
        let answer = self.ask(Task::Run, add_on, given)?;
        let answer = String::from_utf8(answer).map_err(|_| Stop::BadAnswer)?;
        if answer.chars().any(is_no_plain_text) { Err(Stop::BadAnswer) } else { Ok(answer) }
    }

    fn ask(&self, task: Task, add_on: &[u8], given: Given<'_>) -> Result<Vec<u8>, Stop> {
        if add_on.len() > LARGEST_ADD_ON {
            return Err(Stop::NotAnAddOn);
        }
        // In the order of `Right::ALL`.
        let given = [given.typed, given.message].map(|text| text.map(|t| cut(t).into()));
        let request = Request { task, add_on: add_on.to_owned(), given };
        let (status, block) = talk(&self.program, &[], request, PATIENCE)?;
        if status == wire::DONE { Ok(block) } else { Err(wire::from_byte(status)) }
    }
}

/// Starts the program, sends the request once it is locked in, and returns its answer. The
/// program is gone afterwards, whatever happened.
#[doc(hidden)]
pub fn talk(
    program: &Path,
    arguments: &[&str],
    request: Request,
    patience: Duration,
) -> Result<(u8, Vec<u8>), Stop> {
    let end = Instant::now() + patience;
    // Ends the program when it goes out of scope.
    let mut started = system::start(program, arguments).map_err(|_| Stop::NotLocked)?;
    let (mut to_program, mut from_program) = started.take_pipes().ok_or(Stop::NotLocked)?;
    let (say_locked, locked) = mpsc::channel();
    let (say_answer, answer) = mpsc::channel();
    thread::spawn(move || {
        if !wire::read_byte(&mut from_program).is_ok_and(|byte| byte == wire::LOCKED) {
            return;
        }
        let _ = say_locked.send(());
        let answer = request.write(&mut to_program).and_then(|()| read_answer(&mut from_program));
        let _ = say_answer.send(answer);
    });
    let left = || end.saturating_duration_since(Instant::now());
    locked.recv_timeout(left()).map_err(|_| Stop::NotLocked)?;
    match answer.recv_timeout(left()) {
        Ok(answer) => answer.map_err(|_| Stop::Ended),
        Err(mpsc::RecvTimeoutError::Timeout) => Err(Stop::TooLong),
        Err(mpsc::RecvTimeoutError::Disconnected) => Err(Stop::Ended),
    }
}

fn read_answer(from: &mut impl Read) -> io::Result<(u8, Vec<u8>)> {
    Ok((wire::read_byte(from)?, wire::read_block(from, LARGEST_ANSWER)?))
}

/// The start of the text, if it is too long.
fn cut(text: &str) -> &str {
    &text[..text.floor_char_boundary(LARGEST_TEXT)]
}

/// Control characters, and those that turn text around, are invisible or look blank. The app
/// has the same list for names in `app/lib/api/host_info.dart`. Emoji need the two that it leaves out.
fn is_no_plain_text(c: char) -> bool {
    (c.is_control() && c != '\n')
        || matches!(c, '\u{AD}' | '\u{34F}' | '\u{61C}' | '\u{115F}' | '\u{1160}'
            | '\u{17B4}' | '\u{17B5}' | '\u{180B}'..='\u{180F}' | '\u{200B}' | '\u{200E}'
            | '\u{200F}' | '\u{2028}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{2800}'
            | '\u{3164}' | '\u{FE00}'..='\u{FE0D}' | '\u{FEFF}' | '\u{FFA0}'
            | '\u{FFF0}'..='\u{FFFC}' | '\u{13430}'..='\u{13442}' | '\u{16FE4}'
            | '\u{1BCA0}'..='\u{1BCA3}' | '\u{1D159}' | '\u{1D173}'..='\u{1D17A}'
            | '\u{E0000}'..='\u{E0FFF}')
}
