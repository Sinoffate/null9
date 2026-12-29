//! What the share part asks of the system for its own process.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "windows")]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::{end, hide_memory, listen, take_pipes, wait_for_input};
#[cfg(target_os = "windows")]
pub use windows::{end, hide_memory, listen, take_pipes, wait_for_input};
