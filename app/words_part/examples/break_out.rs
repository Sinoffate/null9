//! Stands for a picture that has taken over Tesseract and runs code of its own. It locks itself in
//! as `null9-words` does, then tries one thing. Only the tests use it.
//!
//! `break_out <locked or free> <what to try> <with what>`

use std::{
    env, fs,
    io::{self, Read, Write},
    net::{TcpStream, ToSocketAddrs, UdpSocket},
    process::{Command, Stdio},
    time::Duration,
};

use words_part::{lock, wire};

fn main() {
    let arguments: Vec<String> = env::args().skip(1).collect();
    let [place, what, with] = arguments.as_slice() else { panic!("three words, please") };
    if place == "locked" && !lock::lock() {
        lock::end();
    }
    say(&[wire::LOCKED]);
    // Without this, the launcher could still be sending when we are done, and see that as an end
    // without an answer. The free ones get no picture.
    let _ = wire::Picture::read(&mut io::stdin().lock());
    let got_out = attempt(what, with).is_ok();
    // As the answer of the real program: a byte, then the size of the words and the words.
    say(&[wire::DONE, 1, 0, 0, 0, if got_out { b'1' } else { b'0' }]);
    lock::end();
}

fn say(bytes: &[u8]) {
    let mut to_launcher = io::stdout().lock();
    let _ = to_launcher.write_all(bytes).and_then(|()| to_launcher.flush());
}

fn attempt(what: &str, with: &str) -> io::Result<()> {
    match what {
        "nothing" => Ok(()),
        "hang" => loop {
            std::hint::spin_loop();
        },
        "read" => fs::File::open(with)?.read(&mut [0]).map(drop),
        "write" => fs::write(with, "out"),
        "list" => fs::read_dir(with).map(drop),
        "connect" => {
            let address = with.to_socket_addrs()?.next().ok_or(io::ErrorKind::NotFound)?;
            TcpStream::connect_timeout(&address, Duration::from_secs(2)).map(drop)
        }
        "send" => UdpSocket::bind("127.0.0.1:0")?.send_to(b"out", with).map(drop),
        "start" => {
            let mut command = Command::new(with);
            command.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
            command.spawn()?.wait().map(drop)
        }
        "look" => system::look_at(with.parse().map_err(io::Error::other)?),
        "code" => system::memory_for_code(),
        "memory" => {
            let mut memory: Vec<u8> = Vec::new();
            memory.try_reserve_exact(2 * words_part::PROGRAM_MEMORY)?;
            Ok(())
        }
        "environment" => env::var(with).map(drop).map_err(io::Error::other),
        _ => panic!("unknown: {what}"),
    }
}

#[cfg(target_os = "linux")]
mod system {
    use std::{io, ptr};

    /// Whether another program can be reached at all.
    pub fn look_at(program: i32) -> io::Result<()> {
        // SAFETY: the signal 0 does nothing.
        if unsafe { libc::kill(program, 0) } == 0 { Ok(()) } else { Err(last()) }
    }

    /// Memory that can hold new machine code.
    pub fn memory_for_code() -> io::Result<()> {
        let protection = libc::PROT_READ | libc::PROT_WRITE | libc::PROT_EXEC;
        let kind = libc::MAP_PRIVATE | libc::MAP_ANONYMOUS;
        // SAFETY: it is new memory that nobody uses.
        let memory = unsafe { libc::mmap(ptr::null_mut(), 4096, protection, kind, -1, 0) };
        if memory == libc::MAP_FAILED { Err(last()) } else { Ok(()) }
    }

    fn last() -> io::Error {
        io::Error::last_os_error()
    }
}

#[cfg(windows)]
mod system {
    use std::{io, ptr};

    use windows_sys::Win32::System::{
        Memory::{MEM_COMMIT, MEM_RESERVE, PAGE_EXECUTE_READWRITE, VirtualAlloc},
        Threading::{OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION},
    };

    /// Whether another program can be reached at all.
    pub fn look_at(program: u32) -> io::Result<()> {
        // SAFETY: it only opens a handle, which ends with this program.
        let process = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, program) };
        if process.is_null() { Err(io::Error::last_os_error()) } else { Ok(()) }
    }

    /// Memory that can hold new machine code.
    pub fn memory_for_code() -> io::Result<()> {
        let kind = MEM_COMMIT | MEM_RESERVE;
        // SAFETY: it is new memory that nobody uses.
        let memory = unsafe { VirtualAlloc(ptr::null(), 4096, kind, PAGE_EXECUTE_READWRITE) };
        if memory.is_null() { Err(io::Error::last_os_error()) } else { Ok(()) }
    }
}
