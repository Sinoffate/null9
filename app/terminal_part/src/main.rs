// Without this, Windows would open a black window for it.
#![cfg_attr(windows, windows_subsystem = "windows")]

fn main() {
    null9_terminal::run::run(&null9_terminal::run::Options {
        shell: None,
        refuses_administrators: true,
    });
}
