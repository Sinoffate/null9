//! What the program asks of the system: for itself, and for ending the shell with it.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "windows")]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::{
    Guard, end, home, is_administrator, limit_memory, shell_environment, start_clean, take_pipes,
    usual_shell,
};
#[cfg(target_os = "windows")]
pub use windows::{
    Guard, end, home, is_administrator, limit_memory, shell_environment, start_clean, take_pipes,
    usual_shell,
};

/// How much memory this program may use. What runs in the shell has no such limit.
pub const MEMORY: usize = 256 * 1024 * 1024;

/// How long a shell may go on after the system told it that its terminal is gone.
pub const LAST_WORDS: std::time::Duration = std::time::Duration::from_secs(2);

/// Takes away the variables of the app. The app does this too, before it starts us.
fn forget_variables() {
    for (name, _) in std::env::vars_os() {
        if name.to_string_lossy().to_uppercase().starts_with("NULL9_") {
            // SAFETY: nothing else runs yet.
            unsafe { std::env::remove_var(name) };
        }
    }
}
