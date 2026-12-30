#[cfg(windows)]
fn main() {
    use extension_trial::{
        launch::{self, windows::TRY},
        wire::{Request, Task},
    };
    use std::{
        path::Path,
        sync::atomic::Ordering,
        time::{Duration, Instant},
    };
    let example = std::env::current_exe().unwrap();
    let program = example.parent().unwrap().parent().unwrap().join("break-out.exe");
    let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let address = port.local_addr().unwrap().to_string();
    let me = std::process::id().to_string();
    for (name, bits) in [
        ("all", 0),
        ("no lpac", 1),
        ("profile stays", 2),
        ("no win32k", 256),
        ("no acg", 512),
        ("no strict handles", 1024),
        ("loose", 1 + 2 + 256 + 512 + 1024),
    ] {
        for wait in [0, 4] {
            TRY.store(bits + wait, Ordering::Relaxed);
            for (what, with) in [
                ("nothing", ""),
                ("read", "Cargo.toml"),
                ("list", "C:\\Windows\\System32"),
                ("connect", &address),
                ("connect", "github.com:443"),
                ("start", "C:\\Windows\\System32\\whoami.exe"),
                ("look", &me),
                ("code", ""),
                ("memory", ""),
                ("environment", "PATH"),
            ] {
                if wait != 0 && what != "nothing" {
                    continue;
                }
                let request = Request { task: Task::Run, add_on: Vec::new(), given: [None, None] };
                let start = Instant::now();
                let end = launch::talk(
                    Path::new(&program),
                    &["locked", what, with],
                    request,
                    Duration::from_secs(4),
                );
                println!(
                    "{name} wait={wait} {what} {with}: {:?} {:?}",
                    end.map(|e| e.0),
                    start.elapsed()
                );
            }
        }
    }
}

#[cfg(not(windows))]
fn main() {}
