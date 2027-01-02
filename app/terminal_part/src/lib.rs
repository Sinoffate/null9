//! A shell in a terminal, for the app. It works out the screen, and gives the app finished
//! rows. See docs/shared-terminal.md.

pub mod answers;
pub mod keys;
mod old_text;
pub use null9_terminal_picture as picture;
pub mod process;
pub mod protocol;
pub mod run;
pub mod screen;
