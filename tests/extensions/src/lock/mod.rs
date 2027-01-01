//! Locks this program in. An add-on that breaks out of the engine still has to get past this.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::{end, lock};
#[cfg(windows)]
pub use windows::{end, lock};
