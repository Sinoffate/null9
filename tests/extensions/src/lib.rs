//! Runs add-ons for Null9 in a program of its own that can reach nothing. A trial, see the
//! README.

pub mod launch;
pub mod lock;
pub mod wire;

use std::fmt;

/// The largest add-on, in bytes.
pub const LARGEST_ADD_ON: usize = 1024 * 1024;
/// The longest text that an add-on gets, in bytes.
pub const LARGEST_TEXT: usize = 64 * 1024;
/// The longest answer, in bytes.
pub const LARGEST_ANSWER: usize = 16 * 1024;
/// How much memory an add-on can have.
pub const ADD_ON_MEMORY: usize = 16 * 1024 * 1024;
/// How much memory the whole program can have, with the engine and the add-on.
pub const PROGRAM_MEMORY: usize = 128 * 1024 * 1024;

/// Everything that an add-on can ask for. What isn't here doesn't exist for it.
///
/// It asks by importing the function of the same name, so an add-on can't use a right that
/// it doesn't show.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Right {
    /// What the person typed after its command.
    TypedText,
    /// The words of the one message that the person used it on.
    MessageText,
}

impl Right {
    pub const ALL: [Right; 2] = [Right::TypedText, Right::MessageText];

    pub fn name(self) -> &'static str {
        match self {
            Right::TypedText => "typed_text",
            Right::MessageText => "message_text",
        }
    }
}

/// Why there is no answer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stop {
    /// It is no WebAssembly, or is built in a way that we don't take.
    NotAnAddOn,
    /// It asks for something that isn't on the list of rights.
    AsksForUnknown,
    /// It asks for a right that the person didn't give it.
    AsksForMore,
    /// It ran for too long.
    TooLong,
    /// It wanted too much memory.
    TooMuchMemory,
    /// It made a mistake.
    Broke,
    /// Its answer is too long, or no plain text.
    BadAnswer,
    /// The program could not start or lock itself in. Nothing ran.
    NotLocked,
    /// The program ended without a word.
    Ended,
}

impl fmt::Display for Stop {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Stop::NotAnAddOn => "This is not an add-on for Null9.",
            Stop::AsksForUnknown => "It asks for something that no add-on can have.",
            Stop::AsksForMore => "It asks for more than you gave it.",
            Stop::TooLong => "It took too long, so it was stopped.",
            Stop::TooMuchMemory => "It wanted too much memory, so it was stopped.",
            Stop::Broke => "It made a mistake, so it was stopped.",
            Stop::BadAnswer => "Its answer was not plain text.",
            Stop::NotLocked => "This computer can't lock add-ons in, so they don't run.",
            Stop::Ended => "It ended without an answer.",
        })
    }
}

impl std::error::Error for Stop {}
