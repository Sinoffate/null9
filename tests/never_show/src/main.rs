//! Tries to keep a chosen app out of pictures of the screen. See README.md.

#[cfg(windows)]
mod act;
#[cfg(windows)]
mod chosen;
#[cfg(windows)]
mod guard;
#[cfg_attr(not(windows), allow(dead_code))]
mod judge;
#[cfg(windows)]
mod sys;
#[cfg(windows)]
mod watch;

#[cfg(not(windows))]
fn main() {
    eprintln!("This only runs on Windows");
    std::process::exit(1);
}

#[cfg(windows)]
fn main() -> windows::core::Result<()> {
    use std::process::{Command, exit};

    use windows::Win32::UI::HiDpi::{
        DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, SetProcessDpiAwarenessContext,
    };

    // SAFETY: nothing has asked for a size yet.
    unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)? };
    let is_app = std::env::current_exe()
        .is_ok_and(|path| path.file_stem().is_some_and(|name| name == "chosen-app"));
    if is_app {
        return chosen::run();
    }
    let words: Vec<String> = std::env::args().skip(1).collect();
    let words: Vec<&str> = words.iter().map(|word| word.as_str()).collect();
    let number = |word: &str| word.parse().unwrap_or_else(|_| panic!("{word} is not a number"));
    match words.as_slice() {
        ["act", times, who @ ("ordinary" | "administrator"), seed] => {
            let is_good = act::run(number(times), *who == "administrator", number(seed) as u64)?;
            exit(i32::from(!is_good));
        }
        ["watch", chosen] => watch::run(chosen),
        ["cost", chosen, seconds] => watch::cost(chosen, number(seconds) as i64),
        ["see", chosen] => watch::see(chosen),
        ["crowd", windows] => act::crowd(number(windows)),
        // What it starts has as few rights as this program after it gave its own away.
        ["ordinary", program, arguments @ ..] => {
            sys::become_ordinary()?;
            let status = Command::new(program).args(arguments).status().expect("cannot start");
            exit(status.code().unwrap_or(1));
        }
        _ => {
            eprintln!("Say what to do: act <times> ordinary|administrator <seed>");
            exit(2);
        }
    }
}
