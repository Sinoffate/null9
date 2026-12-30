use std::collections::HashMap;
use std::fs::File;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::path::PathBuf;

use alacritty_terminal::tty::{Pty, Shell};

use super::{LAST_WORDS, MEMORY, forget_variables};

/// Call it first, before anything else runs. Everything that the app gave us is closed or
/// forgotten, apart from the two pipes.
pub fn start_clean() {
    forget_variables();
    close_all_but(&[libc::STDIN_FILENO, libc::STDOUT_FILENO, libc::STDERR_FILENO]);
}

fn close_all_but(keep: &[RawFd]) {
    let Ok(open) = std::fs::read_dir("/proc/self/fd") else {
        end();
    };
    let open: Vec<RawFd> =
        open.flatten().filter_map(|entry| entry.file_name().to_str()?.parse().ok()).collect();
    for one in open {
        if !keep.contains(&one) {
            // SAFETY: nothing else runs, and whoever calls this uses only what it keeps. The
            // one that listed the others is closed already, which does no harm.
            unsafe { libc::close(one) };
        }
    }
}

/// Takes the pipes to and from the app. After this, nothing else can write into them.
pub fn take_pipes() -> io::Result<(File, File)> {
    let nowhere = File::options().read(true).write(true).open("/dev/null")?;
    let from_app = copy(libc::STDIN_FILENO)?;
    let to_app = copy(libc::STDOUT_FILENO)?;
    for old in [libc::STDIN_FILENO, libc::STDOUT_FILENO, libc::STDERR_FILENO] {
        // SAFETY: both are open, and nothing else runs yet.
        check(unsafe { libc::dup2(nowhere.as_raw_fd(), old) })?;
    }
    Ok((from_app.into(), to_app.into()))
}

/// A copy that programs we start don't get.
fn copy(of: RawFd) -> io::Result<OwnedFd> {
    // SAFETY: this only makes a new descriptor, or fails.
    let new = check(unsafe { libc::fcntl(of, libc::F_DUPFD_CLOEXEC, 3) })?;
    // SAFETY: it is new, so nobody else owns it.
    Ok(unsafe { OwnedFd::from_raw_fd(new) })
}

fn check(result: libc::c_int) -> io::Result<libc::c_int> {
    if result < 0 { Err(io::Error::last_os_error()) } else { Ok(result) }
}

pub fn is_administrator() -> bool {
    // SAFETY: it only returns a number.
    unsafe { libc::geteuid() == 0 }
}

/// The library takes the one in the settings of the person's account.
pub fn usual_shell() -> Option<Shell> {
    None
}

pub fn home() -> Option<PathBuf> {
    std::env::var_os("HOME").map(PathBuf::from)
}

pub fn shell_environment() -> HashMap<String, String> {
    // Every system knows this kind of terminal, also one that the person signs in to from here.
    [("TERM", "xterm-256color"), ("COLORTERM", "truecolor")]
        .map(|(name, value)| (name.to_owned(), value.to_owned()))
        .into()
}

/// Ends the shell once we are gone, however that happened. The system then tells the shell
/// that its terminal is gone, and a shell that ignores this is ended by force.
///
/// It is a second process, because we may be the one that was killed.
#[derive(Default)]
pub struct Guard {
    /// The other process waits for the end of this pipe. Nothing is ever written.
    pipe: Option<OwnedFd>,
}

impl Guard {
    /// Call it before the shell starts.
    pub fn new() -> io::Result<Guard> {
        Ok(Guard::default())
    }

    /// Call it right after that, while this process has a single thread.
    pub fn watch(&mut self, pty: &Pty) -> io::Result<()> {
        // This stands for the one process, also after another one has got its number. It is
        // still ours to wait for, so the number is right here.
        // SAFETY: it only makes a new descriptor, or fails.
        let shell = unsafe { libc::syscall(libc::SYS_pidfd_open, pty.child().id(), 0) };
        let shell = check(shell as libc::c_int)?;
        // SAFETY: it is new, so nobody else owns it.
        let shell = unsafe { OwnedFd::from_raw_fd(shell) };
        let mut ends = [0; 2];
        // SAFETY: there is room for the two descriptors, and they are new.
        let (wait, pipe) = unsafe {
            check(libc::pipe2(ends.as_mut_ptr(), libc::O_CLOEXEC))?;
            (OwnedFd::from_raw_fd(ends[0]), OwnedFd::from_raw_fd(ends[1]))
        };
        // SAFETY: we have a single thread, so the copy is in no strange state.
        if check(unsafe { libc::fork() })? == 0 {
            guard(&wait, &shell);
        }
        self.pipe = Some(pipe);
        Ok(())
    }

    /// Whether a program has the terminal, and not the shell itself.
    pub fn is_busy(&self, pty: &Pty) -> bool {
        // SAFETY: it only returns a number.
        let group = unsafe { libc::tcgetpgrp(pty.file().as_raw_fd()) };
        group > 0 && group != pty.child().id() as i32
    }

    /// Closes the terminal, and ends us. The second process does the rest. The library's own
    /// clean-up would wait for a shell that goes on.
    pub fn close(self, _pty: Pty) -> ! {
        end();
    }
}

/// All that the second process does.
fn guard(wait: &OwnedFd, shell: &OwnedFd) -> ! {
    // Nothing that was meant for the program may end this one, or the shell could go on. So it
    // has a name of its own too, for whoever ends programs by name.
    // SAFETY: they change only this process, and there is room for the signs.
    unsafe {
        libc::setsid();
        libc::prctl(libc::PR_SET_NAME, c"null9-shell-end".as_ptr());
        let mut all = std::mem::zeroed();
        libc::sigfillset(&mut all);
        libc::sigprocmask(libc::SIG_BLOCK, &all, std::ptr::null_mut());
    }
    // Above all the terminal, which would otherwise never be gone.
    close_all_but(&[wait.as_raw_fd(), shell.as_raw_fd()]);
    wait_for(wait, -1);
    // This returns at once if the shell has ended.
    wait_for(shell, LAST_WORDS.as_millis() as i32);
    // SAFETY: the descriptor is ours, and no more details are given. It does nothing if the
    // shell has ended.
    unsafe {
        let no_details = std::ptr::null::<libc::siginfo_t>();
        libc::syscall(libc::SYS_pidfd_send_signal, shell.as_raw_fd(), libc::SIGKILL, no_details, 0);
    }
    end();
}

/// Waits until the other side has closed, or a process has ended. -1 waits without end.
fn wait_for(what: &OwnedFd, milliseconds: i32) {
    let mut poll = libc::pollfd { fd: what.as_raw_fd(), events: libc::POLLIN, revents: 0 };
    // SAFETY: it gets one entry, and we say so.
    while unsafe { libc::poll(&mut poll, 1, milliseconds) } < 0
        && io::Error::last_os_error().kind() == io::ErrorKind::Interrupted
    {}
}

/// Call it after the shell has started, which would get the same limits otherwise. Beyond the
/// limit, the program ends. Nothing of the screen is written to disk then.
pub fn limit_memory() -> io::Result<()> {
    let limit = |to: usize| libc::rlimit { rlim_cur: to as _, rlim_max: to as _ };
    // SAFETY: none of them touches our memory.
    unsafe {
        check(libc::setrlimit(libc::RLIMIT_DATA, &limit(MEMORY)))?;
        check(libc::setrlimit(libc::RLIMIT_CORE, &limit(0)))?;
        check(libc::prctl(libc::PR_SET_DUMPABLE, 0, 0, 0, 0))?;
    }
    Ok(())
}

/// Ends the process at once, without any clean-up.
pub fn end() -> ! {
    // SAFETY: it never returns.
    unsafe { libc::_exit(0) }
}
