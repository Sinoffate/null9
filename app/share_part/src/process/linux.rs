use std::fs::File;
use std::io;
use std::net::{Ipv4Addr, TcpListener};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::time::Duration;

/// Takes the pipes to and from the app. After this, nothing else can write into them: what
/// the libraries print goes nowhere, because it can hold addresses and tokens.
pub fn take_pipes() -> io::Result<(File, File)> {
    let nowhere = File::options().read(true).write(true).open("/dev/null")?;
    let from_app = copy(libc::STDIN_FILENO)?;
    let to_app = copy(libc::STDOUT_FILENO)?;
    for old in [libc::STDIN_FILENO, libc::STDOUT_FILENO, libc::STDERR_FILENO] {
        // SAFETY: both are open, and nothing else runs yet.
        if unsafe { libc::dup2(nowhere.as_raw_fd(), old) } < 0 {
            return Err(io::Error::last_os_error());
        }
    }
    Ok((from_app.into(), to_app.into()))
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
pub fn wait_for_input(pipe: &File, time: Duration) -> bool {
    let mut poll = libc::pollfd { fd: pipe.as_raw_fd(), events: libc::POLLIN, revents: 0 };
    let time = i32::try_from(time.as_millis()).unwrap_or(i32::MAX);
    // SAFETY: it gets one entry, and we say so.
    unsafe { libc::poll(&mut poll, 1, time) > 0 }
}

/// Waits for connections from this computer only.
pub fn listen(port: u16) -> io::Result<TcpListener> {
    TcpListener::bind((Ipv4Addr::LOCALHOST, port))
}

/// Ends the process at once. The media library's own clean-up could hang or crash.
pub fn end() -> ! {
    // SAFETY: it never returns.
    unsafe { libc::_exit(0) }
}
