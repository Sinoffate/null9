use std::fs::File;
use std::net::UdpSocket;
use std::os::fd::AsRawFd;
use std::os::unix::process::CommandExt;
use std::process::Command;

pub struct Process(u32);

impl Process {
    pub fn new(id: u32) -> Process {
        Process(id)
    }

    pub fn is_alive(&self) -> bool {
        let state = std::fs::read_to_string(format!("/proc/{}/stat", self.0)).unwrap_or_default();
        !state.is_empty() && !state.contains(") Z ")
    }

    /// In bytes, or 0 if it has ended.
    pub fn memory(&self) -> usize {
        let sizes = std::fs::read_to_string(format!("/proc/{}/statm", self.0)).unwrap_or_default();
        let pages = sizes.split(' ').nth(1).and_then(|pages| pages.parse::<usize>().ok());
        pages.unwrap_or(0) * 4096
    }
}

pub fn is_administrator() -> bool {
    // SAFETY: it only returns a number.
    unsafe { libc::geteuid() == 0 }
}

/// A file and a connection that the program gets, as if C code in the app had opened them.
pub struct Given(File, UdpSocket);

impl Given {
    pub fn new() -> Given {
        Given(File::open("/etc/hostname").unwrap(), UdpSocket::bind("127.0.0.1:0").unwrap())
    }

    pub fn to(&self, command: &mut Command) {
        let both = [self.0.as_raw_fd(), self.1.as_raw_fd()];
        // SAFETY: it only changes two descriptors, which are open.
        unsafe {
            command.pre_exec(move || {
                for one in both {
                    assert_eq!(libc::fcntl(one, libc::F_SETFD, 0), 0);
                }
                Ok(())
            });
        }
    }

    /// The shell lists what it has open here.
    pub fn was_used(&self) -> bool {
        false
    }
}
