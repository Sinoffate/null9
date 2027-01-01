//! One program with two halves. The app starts the first, which starts the second, locks it in,
//! and believes nothing that it says. Only the second reads the picture.

// Without this, Windows would open a black window.
#![cfg_attr(windows, windows_subsystem = "windows")]

mod words;

use std::{
    env,
    io::{self, Write},
};

use words_part::{
    launch, lock,
    wire::{self, Picture},
};

/// The word that makes this the locked half. A number for the language comes after it.
const LOCKED: &str = "locked";

fn main() {
    // Even an error in our own code must not say anything about the picture.
    std::panic::set_hook(Box::new(|_| lock::end()));
    if !lock::keep_no_crashes() {
        lock::end();
    }
    let mut arguments = env::args().skip(1);
    if arguments.next().is_some_and(|half| half == LOCKED) {
        words::be_silent();
        let language = arguments.next().and_then(|language| language.parse().ok());
        // Before anything of a picture gets here.
        if language.is_some_and(words::load) && lock::lock() {
            let _ = read();
        }
    } else {
        // Without words, the app hears nothing.
        let _ = ask();
    }
    lock::end();
}

/// The half that the app talks to.
fn ask() -> io::Result<()> {
    let (language, picture) = Picture::read_from_app(&mut io::stdin().lock())?;
    let program = env::current_exe()?;
    launch::mark("picture", &"");
    let words = launch::read(&program, &[LOCKED, &language.to_string()], picture);
    let good = words.is_ok();
    if let Ok(words) = words {
        wire::write_words(&mut io::stdout().lock(), &words)?;
    }
    launch::tidy();
    launch::report(good);
    Ok(())
}

/// The half that is locked in.
fn read() -> io::Result<()> {
    let mut to_launcher = io::stdout().lock();
    to_launcher.write_all(&[wire::LOCKED])?;
    to_launcher.flush()?;
    let picture = Picture::read(&mut io::stdin().lock())?;
    match words::read(&picture) {
        Some(words) => {
            to_launcher.write_all(&[wire::DONE])?;
            wire::write_words(&mut to_launcher, &words)
        }
        None => to_launcher.write_all(&[wire::FAILED]),
    }
}
