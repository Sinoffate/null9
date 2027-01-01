//! For the tests: the program with a shell that does what a test wants, and that shell.
//!
//! `made_up_shell run <what> ...` is the program, and starts `made_up_shell shell <what> ...`
//! in its terminal. `made_up_shell usual` has the person's own shell.

use std::io::{Read, Write};
use std::process::Command;
use std::thread::sleep;
use std::time::Duration;

use null9_terminal::run::{Options, run};

/// What harmful programs print, and what may come back as if it were typed.
#[path = "../tests/harmful/mod.rs"]
mod harmful;

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let me = std::env::current_exe().unwrap().to_str().unwrap().to_owned();
    match arguments[0].as_str() {
        "run" => {
            let mut rest = arguments;
            rest[0] = "shell".into();
            // The library passes the path on as it is, so spaces need quotes on Windows.
            let program = if cfg!(windows) { format!("\"{me}\"") } else { me };
            run(&Options { shell: Some((program, rest)), refuses_administrators: false })
        }
        "usual" => run(&Options { shell: None, refuses_administrators: false }),
        #[cfg(windows)]
        "careless" => system::load_conpty(),
        "shell" => {
            system::raw();
            shell(&me, &arguments[1..]);
        }
        other => panic!("unknown: {other}"),
    }
}

fn shell(me: &str, arguments: &[String]) {
    let mut out = std::io::stdout();
    let mut print = |bytes: &[u8]| {
        // Bytes as they are: on Windows, the standard library refuses some on a console.
        let _ = system::print(&mut out, bytes);
    };
    let note = |name: &str, text: &str| {
        // In one step, so that a test never reads half of it.
        let to = std::path::Path::new(&arguments[1]).join(name);
        let draft = to.with_extension("draft");
        std::fs::write(&draft, text).unwrap();
        std::fs::rename(draft, to).unwrap();
    };
    let wait_for = |name: &str| {
        while !std::path::Path::new(&arguments[1]).join(name).exists() {
            sleep(Duration::from_millis(5));
        }
    };
    match arguments[0].as_str() {
        "say" => {
            for text in &arguments[1..] {
                print(text.as_bytes());
            }
            loop {
                sleep(Duration::from_secs(60));
            }
        }
        // Prints something harmful, and says what then came as input.
        "harm" => {
            let which: usize = arguments[2].parse().unwrap();
            print(harmful::ALL[which].1);
            print(b"\r\nEND");
            let input = std::sync::Arc::new(std::sync::Mutex::new(vec![]));
            let all = input.clone();
            std::thread::spawn(move || {
                let mut byte = [0];
                while std::io::stdin().read_exact(&mut byte).is_ok() {
                    all.lock().unwrap().push(byte[0]);
                }
            });
            sleep(Duration::from_millis(700));
            note("input", &format!("{:?}", String::from_utf8_lossy(&input.lock().unwrap())));
            sleep(Duration::from_secs(60));
        }
        // Prints a secret once the test says so, and says when all of it is out.
        "secret" => {
            wait_for("go");
            print(&b"SECRET\r\n".repeat(5000));
            note("done", "");
            sleep(Duration::from_secs(60));
        }
        // Prints a secret, and then runs a program with the whole screen until the test says so.
        "under" => {
            wait_for("go");
            print(b"SECRET\r\n");
            if arguments[3] == "slow" {
                sleep(Duration::from_millis(300));
            }
            let run = |print: &mut dyn FnMut(&[u8])| {
                print(b"\x1b[2J\x1b[HEDITOR");
                note("runs", "");
                wait_for("end");
            };
            match arguments[2].as_str() {
                #[cfg(windows)]
                "old" => system::on_another_screen(run),
                _ => {
                    print(b"\x1b[?1049h");
                    run(&mut print);
                    print(b"\x1b[?1049l");
                }
            }
            print(b"after");
            sleep(Duration::from_secs(60));
        }
        // Asks for an answer again and again, and reads none until the test says so.
        "ask" => {
            for _ in 0..200 {
                print(&b"\x1b[c".repeat(10_000));
            }
            note("asked", "");
            let mut byte = [0];
            while std::io::stdin().read_exact(&mut byte).is_ok() && byte != [3] {}
            note("ctrl_c", "");
            sleep(Duration::from_secs(60));
        }
        "look" => {
            note("seen", &system::what_we_got());
            sleep(Duration::from_secs(60));
        }
        "flood" => {
            note("shell", &std::process::id().to_string());
            wait_for("go");
            loop {
                print(&b"All work and no play makes a very long build log.\r\n".repeat(100));
            }
        }
        // Prints what fills the memory of a terminal.
        "fill" => {
            note("shell", &std::process::id().to_string());
            let (first, again): (&[u8], Vec<u8>) = match arguments[2].as_str() {
                "title" => (b"\x1b]0;", vec![b'x'; 1 << 16]),
                "titles" => {
                    (b"", [b"\x1b]0;", vec![b'y'; 1 << 17].as_slice(), b"\x07\x1b[22t"].concat())
                }
                _ => (b"a", "\u{301}".repeat(1 << 15).into_bytes()),
            };
            print(first);
            loop {
                print(&again);
            }
        }
        "eat" => {
            let mut much = vec![0_u8; 600 << 20];
            for at in (0..much.len()).step_by(4096) {
                much[at] = 1;
            }
            note("ate", &much.iter().step_by(4096).map(|b| u64::from(*b)).sum::<u64>().to_string());
            sleep(Duration::from_secs(60));
        }
        // Ignores that the terminal is gone, and so does what it starts.
        "stubborn" => {
            system::ignore_the_end();
            note("shell", &std::process::id().to_string());
            if cfg!(windows) {
                #[expect(clippy::zombie_processes, reason = "the test looks how it ends")]
                Command::new(me).args(["shell", "child", &arguments[1]]).spawn().unwrap();
            }
            sleep(Duration::from_secs(60));
        }
        "child" => {
            system::ignore_the_end();
            note("child", &std::process::id().to_string());
            sleep(Duration::from_secs(60));
        }
        "leave" => print(b"last words"),
        other => panic!("unknown: {other}"),
    }
}

#[cfg(unix)]
mod system {
    use super::*;

    /// Keys come as they are, and are not printed.
    pub fn raw() {
        // SAFETY: it fills in the settings, which are then changed and set.
        unsafe {
            let mut settings = std::mem::zeroed();
            libc::tcgetattr(0, &mut settings);
            libc::cfmakeraw(&mut settings);
            libc::tcsetattr(0, libc::TCSANOW, &settings);
        }
    }

    pub fn print(out: &mut std::io::Stdout, bytes: &[u8]) -> std::io::Result<()> {
        out.write_all(bytes)?;
        out.flush()
    }

    pub fn ignore_the_end() {
        // SAFETY: it only ignores the sign.
        unsafe { libc::signal(libc::SIGHUP, libc::SIG_IGN) };
    }

    pub fn what_we_got() -> String {
        let open: Vec<_> = std::fs::read_dir("/proc/self/fd")
            .unwrap()
            .flatten()
            .filter_map(|entry| std::fs::read_link(entry.path()).ok())
            .map(|to| to.display().to_string())
            .filter(|to| !to.starts_with("/dev/pts/") && !to.ends_with("/fd"))
            .collect();
        format!("{}open: {open:?}", variables())
    }
}

#[cfg(windows)]
mod system {
    use super::*;
    use windows_sys::Win32::Foundation::{GENERIC_READ, GENERIC_WRITE, GetLastError, HANDLE};
    use windows_sys::Win32::System::Console::*;
    use windows_sys::Win32::System::LibraryLoader::LoadLibraryW;
    use windows_sys::Win32::System::Threading::SetEvent;
    use windows_sys::core::BOOL;
    use windows_sys::w;

    pub fn raw() {
        // SAFETY: they only change settings of the console that we are in.
        unsafe {
            SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), ENABLE_VIRTUAL_TERMINAL_INPUT);
            let modes = ENABLE_PROCESSED_OUTPUT
                | ENABLE_WRAP_AT_EOL_OUTPUT
                | ENABLE_VIRTUAL_TERMINAL_PROCESSING;
            SetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), modes);
            SetConsoleOutputCP(65001);
        }
    }

    pub fn print(out: &mut std::io::Stdout, bytes: &[u8]) -> std::io::Result<()> {
        out.flush()?;
        let mut written = 0;
        // SAFETY: it reads the bytes, and writes how many it took.
        let is_done = unsafe {
            WriteFile(
                GetStdHandle(STD_OUTPUT_HANDLE),
                bytes.as_ptr(),
                bytes.len() as u32,
                &mut written,
                std::ptr::null_mut(),
            )
        };
        if is_done == 0 { Err(std::io::Error::last_os_error()) } else { Ok(()) }
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn WriteFile(
            file: HANDLE,
            bytes: *const u8,
            count: u32,
            written: *mut u32,
            overlapped: *mut std::ffi::c_void,
        ) -> BOOL;
    }

    /// The older way to have the whole screen, without any sequence.
    pub fn on_another_screen(run: impl Fn(&mut dyn FnMut(&[u8]))) {
        // SAFETY: only this thread uses the two screens.
        unsafe {
            let old = GetStdHandle(STD_OUTPUT_HANDLE);
            let access = GENERIC_READ | GENERIC_WRITE;
            let new = CreateConsoleScreenBuffer(
                access,
                3,
                std::ptr::null(),
                CONSOLE_TEXTMODE_BUFFER,
                std::ptr::null(),
            );
            SetConsoleMode(new, ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
            SetConsoleActiveScreenBuffer(new);
            SetStdHandle(STD_OUTPUT_HANDLE, new);
            run(&mut |bytes| print(&mut std::io::stdout(), bytes).unwrap());
            SetConsoleActiveScreenBuffer(old);
            SetStdHandle(STD_OUTPUT_HANDLE, old);
        }
    }

    pub fn ignore_the_end() {
        unsafe extern "system" fn stay(_: u32) -> BOOL {
            sleep(Duration::from_secs(60));
            1
        }
        // SAFETY: the function above fits.
        unsafe { SetConsoleCtrlHandler(Some(stay), 1) };
    }

    pub fn what_we_got() -> String {
        // The test made an event that others can get, and named its number.
        let event: usize = std::env::var("TEST_EVENT").unwrap().parse().unwrap();
        // SAFETY: at worst, the number is no handle here.
        let has_it = unsafe { SetEvent(event as HANDLE) } != 0;
        let _ = unsafe { GetLastError() };
        // It could be another handle with this number, so the test looks at the event.
        format!("{}open: [] {}", variables(), if has_it { "tried" } else { "none" })
    }

    /// What the library would do without our care. The test looks whether it worked.
    pub fn load_conpty() {
        // SAFETY: the test put a harmless library there.
        let library = unsafe { LoadLibraryW(w!("conpty.dll")) };
        println!("{}", if library.is_null() { "none" } else { "loaded" });
        sleep(Duration::from_secs(60));
    }
}

fn variables() -> String {
    std::env::vars()
        .filter(|(name, _)| name.to_uppercase().starts_with("NULL9_"))
        .map(|(name, _)| format!("variable: {name}\n"))
        .collect()
}
