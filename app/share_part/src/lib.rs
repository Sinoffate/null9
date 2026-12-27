//! The share part of Null9: captures a screen or window, and sends it into a call.
//!
//! The app starts it as a process of its own and talks to it through its input and output.
//! See "Sharing from a separate part" in docs/call-keys.md.

pub mod capture;
pub mod checks;
mod process;
pub mod protocol;
pub mod run;
pub mod share;
