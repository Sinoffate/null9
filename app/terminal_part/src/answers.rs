//! What the library wants from us, and the few answers that programs get.
//!
//! A program can ask its terminal something, and the answer then comes as if someone had typed
//! it. So only answers go back that hold nothing the program chose.

use std::cell::RefCell;
use std::rc::Rc;

use alacritty_terminal::event::{Event, EventListener};

use crate::picture::{COLUMNS, ROWS};

/// More than this never waits for a program that asks without reading the answers.
const LONGEST: usize = 4096;

/// Collects the answers until they can be written.
#[derive(Clone, Default)]
pub struct Answers(Rc<RefCell<Vec<u8>>>);

impl Answers {
    pub fn take(&self) -> Vec<u8> {
        self.0.take()
    }
}

impl EventListener for Answers {
    fn send_event(&self, event: Event) {
        if let Some(answer) = allowed(&event) {
            let mut all = self.0.borrow_mut();
            if all.len() + answer.len() <= LONGEST {
                all.extend(answer.as_bytes());
            }
        }
    }
}

/// The text to write back for an event. Everything that is not on this list is dropped, also
/// what a new version of the library adds. Never log an event: it can hold what was on the
/// screen.
fn allowed(event: &Event) -> Option<&str> {
    match event {
        Event::PtyWrite(text) if is_known(text) => Some(text),
        // The others that would write something are the colors, the size in pixels, and the
        // clipboard. The rest are the title, the bell, and news for the window.
        _ => None,
    }
}

fn is_known(text: &str) -> bool {
    let Some(rest) = text.strip_prefix("\x1b[") else {
        return false;
    };
    // Which kind of terminal it is.
    if rest == "?6c" {
        return true;
    }
    if let Some(version) = rest.strip_prefix(">0;").and_then(|rest| rest.strip_suffix(";1c")) {
        return number(version).is_some();
    }
    // Where the cursor is.
    if let Some(place) = rest.strip_suffix('R') {
        return is_inside(place);
    }
    // The size in characters.
    if let Some(size) = rest.strip_prefix("8;").and_then(|rest| rest.strip_suffix('t')) {
        return is_inside(size);
    }
    false
}

/// Whether it is a row and a column that a terminal can have.
fn is_inside(text: &str) -> bool {
    text.split_once(';')
        .and_then(|(row, column)| Some((number(row)?, number(column)?)))
        .is_some_and(|(row, column)| {
            (1..=u16::from(*ROWS.end())).contains(&row) && (1..=*COLUMNS.end()).contains(&column)
        })
}

fn number(text: &str) -> Option<u16> {
    let is_plain = text.bytes().all(|byte| byte.is_ascii_digit());
    if is_plain { text.parse().ok() } else { None }
}

#[cfg(test)]
mod tests {
    use std::process::ExitStatus;
    use std::sync::Arc;

    use alacritty_terminal::term::ClipboardType;

    use super::*;

    fn writes(text: &str) -> bool {
        allowed(&Event::PtyWrite(text.into())).is_some()
    }

    #[test]
    fn programs_learn_the_kind_the_cursor_and_the_size() {
        for text in ["\x1b[?6c", "\x1b[>0;2600;1c", "\x1b[1;1R", "\x1b[100;300R", "\x1b[8;24;80t"] {
            assert!(writes(text), "{text:?}");
        }
    }

    #[test]
    fn no_other_text_is_written() {
        for text in [
            "",
            "ls\r",
            "\x1b[0n",
            "\x1b[?25;1$y",
            "\x1b[4;2$y",
            "\x1b[?0u",
            "\x1b[?6c\r",
            "x\x1b[?6c",
            "\x1b[>0;26x;1c",
            "\x1b[>0;+26;1c",
            "\x1b[>0;;1c",
            "\x1b[0;1R",
            "\x1b[101;1R",
            "\x1b[1;301R",
            "\x1b[1;1;1R",
            "\x1b[1;-1R",
            "\x1b[99999999;1R",
            "\x1b[8;24;80;1t",
            "\x1b[4;600;800t",
            "\x1b]52;c;aGk=\x07",
            "\x1b]10;rgb:ff/ff/ff\x07",
        ] {
            assert!(!writes(text), "{text:?}");
        }
    }

    /// Each kind by its name. The functions in three of them would make the text to write.
    #[test]
    fn no_other_kind_of_event_writes_anything() {
        let never = || -> String { panic!("nothing may ask for this text") };
        for event in [
            Event::MouseCursorDirty,
            Event::Title("\x1b[?6c".into()),
            Event::ResetTitle,
            Event::ClipboardStore(ClipboardType::Clipboard, "\x1b[?6c".into()),
            Event::ClipboardStore(ClipboardType::Selection, "\x1b[?6c".into()),
            Event::ClipboardLoad(ClipboardType::Clipboard, Arc::new(move |_| never())),
            Event::ColorRequest(1, Arc::new(move |_| never())),
            Event::TextAreaSizeRequest(Arc::new(move |_| never())),
            Event::CursorBlinkingChange,
            Event::Wakeup,
            Event::Bell,
            Event::Exit,
            Event::ChildExit(ExitStatus::default()),
        ] {
            assert_eq!(allowed(&event), None, "{event:?}");
        }
    }

    #[test]
    fn a_program_that_never_reads_the_answers_fills_no_memory() {
        let answers = Answers::default();
        for _ in 0..100_000 {
            answers.send_event(Event::PtyWrite("\x1b[?6c".into()));
        }
        assert!(answers.take().len() <= LONGEST);
        assert!(answers.take().is_empty());
    }
}
