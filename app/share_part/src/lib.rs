//! The share part of Null9: captures a screen or window, or takes a stream from OBS, and sends
//! it into a call.
//!
//! The app starts it as a process of its own and talks to it through its input and output.
//! See "Sharing from a separate part" in docs/call-keys.md,
//! and docs/obs-streams.md.

pub mod apps;
pub mod area;
pub mod av1;
pub mod capture;
pub mod checks;
pub mod cover;
pub mod h265;
pub mod obs;
pub mod previews;
mod process;
pub mod protocol;
pub mod rebuild;
mod recorder;
pub mod run;
pub mod share;
mod two_sizes;
pub mod zoom;
