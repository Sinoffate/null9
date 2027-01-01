//! The locked program. It takes one add-on, answers once and ends.

// Without this, Windows would open a black window.
#![cfg_attr(windows, windows_subsystem = "windows")]

mod engine;

use std::io::{self, Write};

use extension_trial::{lock, wire};

fn main() {
    // Before anything from an add-on gets here.
    if !lock::lock() {
        lock::end();
    }
    let _ = answer();
    lock::end();
}

fn answer() -> io::Result<()> {
    let mut to_app = io::stdout().lock();
    to_app.write_all(&[wire::LOCKED])?;
    to_app.flush()?;
    let request = wire::Request::read(&mut io::stdin().lock())?;
    let (status, block) = match engine::answer(request) {
        Ok(block) => (wire::DONE, block),
        Err(stop) => (wire::to_byte(stop), Vec::new()),
    };
    to_app.write_all(&[status])?;
    wire::write_block(&mut to_app, &block)?;
    to_app.flush()
}
