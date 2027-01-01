//! Reads the words in a picture, for the app, in a program of its own that can reach nothing.
//! See the README.

pub mod languages;
pub mod launch;
pub mod lock;
pub mod plain;
pub mod wire;

/// The most pixels of a picture. A screen in 5K has 15 million. The app makes larger pictures
/// smaller.
pub const MOST_PIXELS: usize = 1 << 24;
/// The longest side. Tesseract can't count further than twice this.
pub const LONGEST_SIDE: u32 = 16_000;
/// The most characters that come back. The server takes no more either.
pub const MOST_TEXT: usize = 8_000;
/// How much memory the locked program can have.
pub const PROGRAM_MEMORY: usize = 384 * 1024 * 1024;

/// Why there are no words. The app hears nothing of it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stop {
    /// It is no picture that we take.
    NotAPicture,
    /// The program could not start or lock itself in. It got no picture.
    NotLocked,
    /// It took too long.
    TooLong,
    /// It ended without an answer, or with one that makes no sense.
    Ended,
}
