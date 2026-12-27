// Without this, Windows would open a black window for it.
#![cfg_attr(windows, windows_subsystem = "windows")]

fn main() {
    null9_share::run::run(null9_share::capture::Desktop);
}
