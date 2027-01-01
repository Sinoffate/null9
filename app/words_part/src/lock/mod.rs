//! Locks this program in. A picture that takes over Tesseract still has to get past this.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::{end, keep_no_crashes, lock};
#[cfg(windows)]
pub use windows::{end, keep_no_crashes, lock};
