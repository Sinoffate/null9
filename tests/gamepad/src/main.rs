//! Makes one gamepad for the games on this computer, and moves it as the messages on its
//! standard input say. See README.md.

#[cfg(not(target_os = "linux"))]
compile_error!("This trial is for Linux only.");

mod lock;
mod message;
mod pace;
mod pad;

use std::fs::File;
use std::io::{self, ErrorKind, Read};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::process::ExitCode;
use std::thread::sleep;
use std::time::{Duration, Instant};

use message::State;
use pace::Pace;
use pad::Pad;

/// With no news for this long, everything is let go.
const SILENCE: Duration = Duration::from_millis(250);

fn main() -> ExitCode {
    match run() {
        Ok(why) => {
            eprintln!("Ended: {why}");
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("Failed: {error}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> io::Result<String> {
    let mut messages = messages()?;
    let mut pad = Pad::new(uinput()?)?;
    lock::lock()?;
    let ended = follow(&mut messages, &mut pad);
    pad.show(&State::default())?;
    ended
}

/// Shows every message on the gamepad, until the sender hangs up or sends anything wrong.
fn follow(messages: &mut File, pad: &mut Pad) -> io::Result<String> {
    let mut pace = Pace::new(Instant::now());
    // Longer than a message, so that one that is too long does not look right.
    let mut message = [0; message::SIZE + 1];
    loop {
        let size = match messages.read(&mut message) {
            Ok(0) => return Ok("the sender hung up".into()),
            Ok(size) => size,
            Err(error) if error.kind() == ErrorKind::WouldBlock => {
                pad.show(&State::default())?;
                continue;
            }
            Err(error) if error.kind() == ErrorKind::Interrupted => continue,
            Err(error) => return Err(error),
        };
        match State::read(&message[..size]) {
            Ok(state) => pad.show(&state)?,
            Err(wrong) => return Ok(format!("a message was wrong ({wrong:?})")),
        }
        let wait = pace.count(Instant::now());
        if !wait.is_zero() {
            sleep(wait);
        }
    }
}

/// The standard input, which must be a socket that keeps messages apart.
fn messages() -> io::Result<File> {
    let input = io::stdin();
    let mut kind: libc::c_int = 0;
    let mut size = size_of_val(&kind) as libc::socklen_t;
    // SAFETY: writes at most `size` bytes into `kind`, and the real size into `size`.
    let result = unsafe {
        let kind = (&raw mut kind).cast();
        libc::getsockopt(input.as_raw_fd(), libc::SOL_SOCKET, libc::SO_TYPE, kind, &mut size)
    };
    if result != 0 || kind != libc::SOCK_SEQPACKET {
        return Err(io::Error::other("the standard input is not a SOCK_SEQPACKET socket"));
    }
    let silence = libc::timeval { tv_sec: 0, tv_usec: SILENCE.subsec_micros().into() };
    let size = size_of_val(&silence) as libc::socklen_t;
    // SAFETY: reads `size` bytes of `silence`, which lives through the call.
    let result = unsafe {
        let silence = (&raw const silence).cast();
        libc::setsockopt(input.as_raw_fd(), libc::SOL_SOCKET, libc::SO_RCVTIMEO, silence, size)
    };
    if result != 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: the standard input is open, as the calls above showed, and nothing else reads it.
    Ok(unsafe { File::from_raw_fd(input.as_raw_fd()) })
}

/// `/dev/uinput`, already opened by systemd. This program never opens it itself.
fn uinput() -> io::Result<File> {
    let named = |name| std::env::var(name).unwrap_or_default();
    // systemd 255 also names the connection there, but doesn't count or pass it.
    let passed = named("LISTEN_FDS") == "1" && named("LISTEN_FDNAMES").ends_with("uinput");
    if !passed || named("LISTEN_PID") != std::process::id().to_string() {
        return Err(io::Error::other("only systemd can start this, see README.md"));
    }
    // SAFETY: systemd passes its first file as number 3, and nothing else here uses it.
    Ok(unsafe { OwnedFd::from_raw_fd(3) }.into())
}
