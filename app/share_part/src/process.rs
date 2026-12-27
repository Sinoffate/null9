//! What the share part asks of the system for its own process.

use std::fs::File;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::time::Duration;

/// Takes the pipes to and from the app. After this, nothing else can write into them: what
/// the libraries print goes nowhere, because it can hold addresses and tokens.
pub fn take_pipes() -> io::Result<(OwnedFd, OwnedFd)> {
    let nowhere = File::options().read(true).write(true).open("/dev/null")?;
    let from_app = copy(libc::STDIN_FILENO)?;
    let to_app = copy(libc::STDOUT_FILENO)?;
    for old in [libc::STDIN_FILENO, libc::STDOUT_FILENO, libc::STDERR_FILENO] {
        // SAFETY: both are open, and nothing else runs yet.
        if unsafe { libc::dup2(nowhere.as_raw_fd(), old) } < 0 {
            return Err(io::Error::last_os_error());
        }
    }
    Ok((from_app, to_app))
}

/// A copy that programs we start don't get.
fn copy(of: RawFd) -> io::Result<OwnedFd> {
    // SAFETY: this only makes a new descriptor, or fails.
    let new = unsafe { libc::fcntl(of, libc::F_DUPFD_CLOEXEC, 3) };
    if new < 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: it is new, so nobody else owns it.
    Ok(unsafe { OwnedFd::from_raw_fd(new) })
}

/// Keeps other programs of the same person from reading our memory, and the system from
/// writing it to disk after a crash. Call it before the first secret arrives, but not before
/// the person has chosen: the desktop looks at our process to decide who is asking.
pub fn hide_memory() {
    let none = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
    // SAFETY: neither touches our memory.
    let hidden = unsafe {
        libc::setrlimit(libc::RLIMIT_CORE, &none) == 0
            && libc::prctl(libc::PR_SET_DUMPABLE, 0, 0, 0, 0) == 0
    };
    if !hidden {
        end();
    }
}

/// Waits until there is something to read, or the other side has closed. False if there was
/// nothing in time.
pub fn wait_for_input(pipe: RawFd, time: Duration) -> bool {
    let mut poll = libc::pollfd { fd: pipe, events: libc::POLLIN, revents: 0 };
    let time = i32::try_from(time.as_millis()).unwrap_or(i32::MAX);
    // SAFETY: it gets one entry, and we say so.
    unsafe { libc::poll(&mut poll, 1, time) > 0 }
}

/// Reads what is there. 0 if the other side has closed.
pub fn read(pipe: RawFd, into: &mut [u8]) -> usize {
    // SAFETY: it writes no more than the length that we give.
    let count = unsafe { libc::read(pipe, into.as_mut_ptr().cast(), into.len()) };
    usize::try_from(count).unwrap_or(0)
}

/// Ends the process at once. The media library's own clean-up could hang or crash.
pub fn end() -> ! {
    // SAFETY: it never returns.
    unsafe { libc::_exit(0) }
}
