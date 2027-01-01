//! Starts the locked half and believes nothing that it says.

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
    path::Path,
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};

pub use system::tidy;

use crate::{
    MOST_TEXT, Stop, plain,
    wire::{self, Picture},
};

/// How long the locked half gets for everything, from its start to its answer.
const PATIENCE: Duration = Duration::from_secs(3);

/// Reads the words in a new program, which is gone afterwards.
pub fn read(program: &Path, arguments: &[&str], picture: Picture) -> Result<String, Stop> {
    check(talk(program, arguments, picture, PATIENCE)?)
}

/// Only plain text gets through.
fn check(words: Vec<u8>) -> Result<String, Stop> {
    let words = String::from_utf8(words).map_err(|_| Stop::Ended)?;
    let is_plain = words.chars().all(|c| c == '\n' || !plain::is_not_plain(c));
    if is_plain && words.chars().count() <= MOST_TEXT { Ok(words) } else { Err(Stop::Ended) }
}

/// Starts the program, sends the picture once it is locked in, and returns its answer. The
/// program is gone afterwards, whatever happened.
#[doc(hidden)]
pub fn talk(
    program: &Path,
    arguments: &[&str],
    picture: Picture,
    patience: Duration,
) -> Result<Vec<u8>, Stop> {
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
        let answer = picture.write(&mut to_program).and_then(|()| read_answer(&mut from_program));
        let _ = say_answer.send(answer);
    });
    let left = || end.saturating_duration_since(Instant::now());
    let code = || {
        #[cfg(windows)]
        return format!("code {:#x}", started.code());
        #[cfg(not(windows))]
        return String::new();
    };
    locked.recv_timeout(left()).map_err(|e| {
        mark("not locked", &(e, code()));
        Stop::NotLocked
    })?;
    mark("locked", &"");
    let answered = answer.recv_timeout(left());
    mark("answered", &(answered.as_ref().map(|a| a.as_ref().map(Vec::len)), code()));
    match answered {
        Ok(answer) => answer.map_err(|_| Stop::Ended),
        Err(mpsc::RecvTimeoutError::Timeout) => Err(Stop::TooLong),
        Err(mpsc::RecvTimeoutError::Disconnected) => Err(Stop::Ended),
    }
}

static MARKS: std::sync::Mutex<Vec<(Instant, String)>> = std::sync::Mutex::new(Vec::new());

/// For the trial.
pub fn mark(what: &str, more: &dyn std::fmt::Debug) {
    MARKS.lock().unwrap().push((Instant::now(), format!("{what} {more:?}")));
}

/// For the trial.
pub fn report(good: bool) {
    let marks = MARKS.lock().unwrap();
    let took = marks[0].0.elapsed().as_millis();
    if !good || took > 1500 || marks.iter().any(|(_, what)| what.starts_with("tidy")) {
        let all = marks.iter().map(|(at, what)| format!("{} {what}", (*at - marks[0].0).as_millis()));
        eprintln!("WHY good {good} took {took}: {}", all.collect::<Vec<_>>().join("; "));
    }
}

fn read_answer(from: &mut impl Read) -> io::Result<Vec<u8>> {
    if wire::read_byte(from)? != wire::DONE {
        return Err(io::ErrorKind::InvalidData.into());
    }
    wire::read_words(from)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_plain_text_gets_through() {
        assert_eq!(check("Play Dota\nStraße 日本".into()).unwrap(), "Play Dota\nStraße 日本");
        for bad in ["a\tb", "a\0", "\u{1B}[31m", "a\u{202E}b", "a\u{200B}b"] {
            assert_eq!(check(bad.into()), Err(Stop::Ended), "{bad:?}");
        }
        assert_eq!(check(vec![0xFF]), Err(Stop::Ended));
        assert_eq!(check("ä".repeat(MOST_TEXT + 1).into()), Err(Stop::Ended));
    }
}
