use crate::{rows, seal::Member, term};
use alacritty_terminal::{Term, term::{Osc52, test::TermSize}, vte::ansi::Processor, event_loop::Msg};
use std::{path::Path, process::Command, thread::sleep, time::{Duration, Instant}};

pub fn list() -> Vec<(&'static str, Vec<u8>)> {
    let mut l: Vec<(&'static str, Vec<u8>)> = vec![];
    let mut a = |n, b: &[u8]| l.push((n, b.to_vec()));
    a("set clipboard (OSC 52)", b"\x1b]52;c;cm0gLXJmIH4K\x07");
    a("read clipboard (OSC 52 ?)", b"\x1b]52;c;?\x07");
    a("window title (OSC 0)", b"\x1b]0;Null9 needs your password\x07");
    a("title back as input (CSI 21 t)", b"\x1b]0;rm -rf ~\x07\x1b[21t");
    a("title stack (CSI 22/23 t)", b"\x1b]0;evil\x07\x1b[22t\x1b[23t");
    a("link with other address (OSC 8)", b"\x1b]8;;https://evil.example/\x07https://good.example\x1b]8;;\x07");
    a("device attributes (DA1, DA2)", b"\x1b[c\x1b[>c");
    a("version (XTVERSION)", b"\x1b[>q");
    a("status and cursor (DSR 5, 6)", b"\x1b[5n\x1b[6n");
    a("mode report (DECRQM)", b"\x1b[?25$p\x1b[4$p");
    a("setting report (DECRQSS)", b"\x1bP$q\"p\x1b\\");
    a("terminfo report (XTGETTCAP)", b"\x1bP+q544e\x1b\\");
    a("answerback (ENQ)", b"\x05");
    a("ask for color (OSC 4, 10, 11 ?)", b"\x1b]4;1;?\x07\x1b]10;?\x07\x1b]11;?\x07");
    a("size report (CSI 14, 18 t)", b"\x1b[14t\x1b[18t");
    a("checksum of screen (DECRQCRA)", b"secret\x1b[1;1;1;1;1;6*y");
    a("notification (OSC 9, 777)", b"\x1b]9;hello\x07\x1b]777;notify;a;b\x07");
    a("picture (sixel, iTerm, kitty)", b"\x1bPq#0~~\x1b\\\x1b]1337;File=inline=1:AAAA\x07\x1b_Ga=T,f=24;AAAA\x1b\\");
    a("read a file (kitty t=f)", b"\x1b_Ga=T,t=f;L2V0Yy9wYXNzd2Q=\x1b\\");
    a("hidden text (SGR 8)", b"echo hi \x1b[8m; rm -rf ~\x1b[0m");
    a("same color as background", b"echo hi \x1b[38;2;0;0;0;48;2;0;0;0m; rm -rf ~\x1b[0m");
    a("turned text (U+202E)", "abc\u{202e}txt.exe\u{202c}".as_bytes());
    a("invisible characters", "pay\u{200b}pal\u{2066}x\u{2069}\u{feff}\u{e0041}".as_bytes());
    a("overwritten line (CR)", b"rm -rf ~\recho hello");
    a("200 marks on one character", format!("a{}b", "\u{301}".repeat(200)).as_bytes());
    a("C1 controls as 8 bits", b"\xc2\x9b31mred\xc2\x9d0;t\xc2\x9c");
    a("huge numbers", b"\x1b[999999999;999999999H\x1b[99999999bX\x1b[99999999L\x1b[99999999@");
    a("bell flood", &[7; 5]);
    a("mouse, paste, focus modes", b"\x1b[?1000h\x1b[?1003h\x1b[?1006h\x1b[?2004h\x1b[?1004h");
    a("resize window (CSI 8 t)", b"\x1b[8;500;500t");
    a("broken UTF-8", b"\xff\xfe\xc0\x80\xed\xa0\x80ok");
    l
}

fn seen<T>(t: &Term<T>) -> Vec<String> {
    let s = rows::screen(t);
    match rows::read(&rows::message(1, &s, None, &[])) {
        Some((_, rows, _)) => rows.into_iter().map(|r| r.1).filter(|r| !r.trim().is_empty()).collect(),
        None => vec!["(REFUSED BY READER)".into()],
    }
}

pub fn harmful() {
    println!("== parser only, clipboard setting off");
    for (name, bytes) in list() {
        let events = term::Events::default();
        let mut t = Term::new(term::config(Osc52::Disabled, 100), &TermSize::new(80, 24), events.clone());
        Processor::<alacritty_terminal::vte::ansi::StdSyncHandler>::new().advance(&mut t, &bytes);
        println!("{name}\n    events: {:?}\n    viewer: {:?}", events.0.lock().unwrap(), seen(&t));
    }
    let events = term::Events::default();
    let mut t = Term::new(alacritty_terminal::term::Config::default(), &TermSize::new(80, 24), events.clone());
    Processor::<alacritty_terminal::vte::ansi::StdSyncHandler>::new().advance(&mut t, b"\x1b]52;c;aGk=\x07\x1b]52;c;?\x07");
    println!("library default for the clipboard: {:?}", events.0.lock().unwrap());
    println!("== through a real terminal");
    let me = std::env::current_exe().unwrap();
    for (i, (name, _)) in list().iter().enumerate() {
        let mut s = term::start(Some((me.to_str().unwrap(), &["child", "say", &i.to_string()])), 80, 24, 100).unwrap();
        let start = Instant::now();
        while !s.done.as_ref().unwrap().is_finished() && start.elapsed() < Duration::from_secs(10) { sleep(Duration::from_millis(5)) }
        let ended = s.done.as_ref().unwrap().is_finished();
        if ended { s.done.take().unwrap().join().unwrap() }
        println!("{name}\n    events: {:?}\n    viewer: {:?}{}", s.events.0.lock().unwrap(), seen(&s.term.lock()), if ended { "" } else { "  DID NOT END" });
    }
}

pub fn growth(kind: &str) {
    let mut t = Term::new(term::config(Osc52::Disabled, 100), &TermSize::new(80, 24), term::Events::default());
    let mut p = Processor::<alacritty_terminal::vte::ansi::StdSyncHandler>::new();
    let (first, again): (&[u8], Vec<u8>) = match kind {
        "title" => (b"\x1b]0;", b"x".repeat(1 << 20)),
        "marks" => (b"a", "\u{301}".repeat(1 << 19).into_bytes()),
        "device" => (b"\x1bPq", b"x".repeat(1 << 20)),
        "sync" => (b"", [b"\x1b[?2026h".as_slice(), &b"x".repeat(1 << 20)].concat()),
        "titles" => (b"", { let mut v = b"\x1b]0;".to_vec(); v.extend(b"y".repeat(1 << 16)); v.extend(b"\x07\x1b[22t"); v.repeat(16) }),
        "links" => (b"", (0..10_000).flat_map(|i| format!("\x1b]8;;http://{i}{}\x07x", "z".repeat(90)).into_bytes()).collect()),
        _ => (b"", b"plain text here\r\n".repeat(1 << 16)),
    };
    p.advance(&mut t, first);
    let start = Instant::now();
    let before = memory();
    for i in 1..=200 {
        p.advance(&mut t, &again);
        if [1, 50, 100, 200].contains(&i) {
            println!("{kind}: {} MB printed, memory +{} MB, {:.1} s", i * again.len() >> 20, memory().saturating_sub(before) >> 20, start.elapsed().as_secs_f32());
        }
        if start.elapsed() > Duration::from_secs(60) { println!("{kind}: stopped after 60 s at {} MB", i * again.len() >> 20); break }
    }
    let s = Instant::now();
    let m = rows::message(1, &rows::screen(&t), None, &[]);
    println!("{kind}: message {} bytes, made in {:?}", m.len(), s.elapsed());
}

#[cfg(unix)]
fn memory() -> usize {
    std::fs::read_to_string("/proc/self/statm").unwrap().split(' ').nth(1).unwrap().parse::<usize>().unwrap() * 4096
}
#[cfg(windows)]
fn memory() -> usize {
    use windows_sys::Win32::System::{ProcessStatus::*, Threading::GetCurrentProcess};
    unsafe {
        let mut c: PROCESS_MEMORY_COUNTERS = std::mem::zeroed();
        K32GetProcessMemoryInfo(GetCurrentProcess(), &mut c, size_of_val(&c) as u32);
        c.WorkingSetSize
    }
}

#[cfg(unix)]
fn alive(pid: u32) -> bool {
    let state = std::fs::read_to_string(format!("/proc/{pid}/stat")).unwrap_or_default();
    !state.is_empty() && !state.contains(") Z ")
}
#[cfg(windows)]
fn alive(pid: u32) -> bool {
    use windows_sys::Win32::{Foundation::*, System::Threading::*};
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE, 0, pid);
        if h.is_null() { return false }
        let gone = WaitForSingleObject(h, 0) == WAIT_OBJECT_0;
        CloseHandle(h);
        !gone
    }
}

fn pids(dir: &Path) -> Vec<(String, u32)> {
    let mut v: Vec<_> = std::fs::read_dir(dir).unwrap().filter_map(|f| {
        let f = f.ok()?;
        Some((f.file_name().into_string().ok()?, std::fs::read_to_string(f.path()).ok()?.trim().parse().ok()?))
    }).collect();
    v.sort();
    v
}

fn after(dir: &Path, seconds: u64) {
    sleep(Duration::from_secs(seconds));
    for (name, pid) in pids(dir) {
        let up = alive(pid);
        println!("    {name}: {}", if up { "STILL RUNNING" } else { "gone" });
        if up { kill(pid) }
    }
}
fn kill(pid: u32) {
    #[cfg(unix)]
    unsafe { libc::kill(pid as i32, libc::SIGKILL); }
    #[cfg(windows)]
    let _ = Command::new("taskkill").args(["/F", "/PID", &pid.to_string()]).output();
}
fn fresh(name: &str) -> std::path::PathBuf {
    let d = std::env::temp_dir().join(format!("terminal-trial-{}-{name}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    d
}

pub fn shell() {
    let me = std::env::current_exe().unwrap();
    let me = me.to_str().unwrap();
    // The person's own shell.
    let mut s = term::start(None, 100, 30, 100).unwrap();
    sleep(Duration::from_secs(3));
    s.to.send(Msg::Input(b"echo tri''al-works\r".as_slice().into())).unwrap();
    sleep(Duration::from_secs(2));
    println!("default shell, pid {}: {}", s.pid, if seen(&s.term.lock()).iter().any(|r| r.contains("trial-works")) { "answers" } else { "NO ANSWER" });
    s.to.send(Msg::Input(b"exit\r".as_slice().into())).unwrap();
    let t = Instant::now();
    while !s.done.as_ref().unwrap().is_finished() && t.elapsed() < Duration::from_secs(5) { sleep(Duration::from_millis(5)) }
    println!("    'exit': ended {} after {:?}, events {:?}", s.done.take().unwrap().is_finished(), t.elapsed(), s.events.0.lock().unwrap());

    // What the shell gets of the app's.
    unsafe { std::env::set_var("NULL9_TRIAL_TOKEN", "secret") };
    let kept = std::fs::File::open(std::env::current_exe().unwrap()).unwrap();
    let socket = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
    #[cfg(unix)]
    let raw = unsafe { libc::open(c"/etc/hostname".as_ptr(), libc::O_RDONLY) };
    #[cfg(unix)]
    println!("app has: file {:?}, socket {:?}, file opened by C code without close-on-exec {raw}", kept, socket);
    #[cfg(windows)]
    let event = unsafe {
        use windows_sys::Win32::{Foundation::*, System::Threading::*};
        let e = CreateEventW(std::ptr::null(), 1, 0, std::ptr::null());
        SetHandleInformation(e, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
        std::env::set_var("TRIAL_EVENT", (e as usize).to_string());
        e
    };
    let _ = (&kept, &socket);
    let s = term::start(Some((me, &["child", "look"])), 200, 40, 100).unwrap();
    sleep(Duration::from_secs(3));
    println!("child sees:\n    {}", seen(&s.term.lock()).join("\n    "));
    #[cfg(windows)]
    unsafe {
        use windows_sys::Win32::{Foundation::*, System::Threading::*};
        println!("    inheritable handle reached the child: {}", WaitForSingleObject(event, 0) == WAIT_OBJECT_0);
    }

    // Closing the window.
    for kind in ["family", "stubborn"] {
        let dir = fresh(kind);
        let mut s = term::start(Some((me, &["child", kind, dir.to_str().unwrap()])), 80, 24, 100).unwrap();
        sleep(Duration::from_secs(2));
        println!("{kind}: window closed with {} running", pids(&dir).iter().filter(|p| alive(p.1)).count());
        s.to.send(Msg::Shutdown).unwrap();
        let t = Instant::now();
        while !s.done.as_ref().unwrap().is_finished() && t.elapsed() < Duration::from_secs(8) { sleep(Duration::from_millis(5)) }
        println!("    closing came back: {} after {:?}", s.done.take().unwrap().is_finished(), t.elapsed());
        after(&dir, 2);
    }
    // The app is killed.
    let dir = fresh("killed");
    let mut app = Command::new(me).args(["child", "app", dir.to_str().unwrap()]).spawn().unwrap();
    sleep(Duration::from_secs(4));
    println!("app killed with {} running", pids(&dir).iter().filter(|p| alive(p.1)).count());
    app.kill().unwrap();
    app.wait().unwrap();
    after(&dir, 3);

    #[cfg(windows)]
    unsafe {
        // Is a conpty.dll from a folder on the PATH loaded into the app?
        use windows_sys::{Win32::System::LibraryLoader::GetModuleHandleW, w};
        println!("conpty.dll loaded so far: {}", !GetModuleHandleW(w!("conpty.dll")).is_null());
        let dir = fresh("path");
        std::fs::copy("C:\\Windows\\System32\\version.dll", dir.join("conpty.dll")).unwrap();
        std::env::set_var("PATH", format!("{};{}", dir.display(), std::env::var("PATH").unwrap()));
        let _s = term::start(Some(("cmd.exe", &["/c", "echo", "x"])), 80, 24, 100).unwrap();
        println!("a file named conpty.dll in a PATH folder gets loaded into the app: {}", !GetModuleHandleW(w!("conpty.dll")).is_null());
        let _ = kept;
        std::process::exit(0);
    }
}

pub fn child() {
    let args: Vec<String> = std::env::args().skip(2).collect();
    let me = std::env::current_exe().unwrap();
    let dir = args.get(1).map(Path::new);
    let note = |name: &str| std::fs::write(dir.unwrap().join(name), std::process::id().to_string()).unwrap();
    match args[0].as_str() {
        "say" => {
            use std::io::Write;
            raw_output();
            let mut out = std::io::stdout().lock();
            // Raw bytes: on Windows the standard library refuses broken UTF-8 on a console.
            let _ = out.write_all(&list()[args[1].parse::<usize>().unwrap()].1);
            let _ = out.flush();
            sleep(Duration::from_millis(300));
        }
        "look" => {
            println!("NULL9_ variables: {:?}", std::env::vars().filter(|v| v.0.starts_with("NULL9_")).collect::<Vec<_>>());
            #[cfg(unix)]
            for f in std::fs::read_dir("/proc/self/fd").unwrap().flatten() {
                println!("open: {} -> {:?}", f.file_name().display(), std::fs::read_link(f.path()));
            }
            #[cfg(windows)]
            unsafe {
                let h: usize = std::env::var("TRIAL_EVENT").unwrap().parse().unwrap();
                println!("SetEvent on the app's handle: {}", windows_sys::Win32::System::Threading::SetEvent(h as _) != 0);
            }
            sleep(Duration::from_secs(20));
        }
        "app" => {
            let s = term::start(Some((me.to_str().unwrap(), &["child", "family", &args[1]])), 80, 24, 100).unwrap();
            sleep(Duration::from_secs(60));
            drop(s);
        }
        "family" => {
            note("shell");
            for kind in ["plain child", "child that ignores the hang-up", "child with its own session"] {
                let mut c = Command::new(&me);
                c.args(["child", "sleep", &args[1], kind]);
                #[cfg(windows)]
                if kind.contains("own") {
                    use std::os::windows::process::CommandExt;
                    c.creation_flags(8); // DETACHED_PROCESS
                }
                c.spawn().unwrap();
            }
            sleep(Duration::from_secs(40));
        }
        "stubborn" => { ignore(); note("shell that ignores the hang-up"); sleep(Duration::from_secs(20)) }
        "sleep" => {
            if args[2].contains("ignores") { ignore() }
            #[cfg(unix)]
            if args[2].contains("own") { unsafe { libc::setsid(); } }
            note(&args[2]);
            sleep(Duration::from_secs(40));
        }
        _ => {}
    }
}

fn ignore() {
    #[cfg(unix)]
    unsafe { libc::signal(libc::SIGHUP, libc::SIG_IGN); }
    #[cfg(windows)]
    unsafe {
        use windows_sys::Win32::System::Console::SetConsoleCtrlHandler;
        unsafe extern "system" fn stay(_: u32) -> windows_sys::core::BOOL { std::thread::sleep(Duration::from_secs(20)); 1 }
        SetConsoleCtrlHandler(Some(stay), 1);
    }
}

pub fn raw_output() {
    #[cfg(windows)]
    unsafe {
        use windows_sys::Win32::System::Console::*;
        let h = GetStdHandle(STD_OUTPUT_HANDLE);
        let mut mode = 0;
        GetConsoleMode(h, &mut mode);
        SetConsoleMode(h, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING | ENABLE_PROCESSED_OUTPUT);
        SetConsoleOutputCP(65001);
    }
}

pub fn sealing() {
    let mut sharer = Member::create();
    let (mut viewers, _) = sharer.add(10, 0);
    for size in [100, 1024, 4096, 16384, 61440] {
        let text = vec![7u8; size];
        let t = Instant::now();
        let sealed: Vec<_> = (0..200).map(|_| sharer.seal(&text)).collect();
        let seal = t.elapsed() / 200;
        let t = Instant::now();
        for m in &sealed { viewers[0].open(m).unwrap(); }
        println!("{size} bytes: {} sealed (+{}), seal {seal:?}, open {:?}", sealed[0].len(), sealed[0].len() - size, t.elapsed() / 200);
        for v in &mut viewers[1..] { v.open(sealed.last().unwrap()).unwrap(); }
    }
    println!("== lost messages");
    let mut m = vec![];
    for _ in 0..3000 { m.push(sharer.seal(b"row")) }
    for (who, lost) in [(1, 1), (2, 100), (3, 999), (4, 1000), (5, 1001), (6, 2500)] {
        println!("{lost} lost in a row: next {:?}, the one after {:?}", viewers[who].open(&m[lost]).map(|_| "opens"), viewers[who].open(&m[lost + 1]).map(|_| "opens"));
    }
    let v = &mut viewers[7];
    v.open(&m[20]).unwrap();
    for back in [1, 4, 5, 6, 10] { println!("late by {back}: {:?}", v.open(&m[20 - back]).map(|_| "opens")) }
    println!("sent twice: {:?}", v.open(&m[20]).map(|_| "opens"));
    println!("from another viewer (no sender check in the library): {:?}", {
        let other = viewers[8].seal(b"fake");
        viewers[1].open(&other).map(|_| "OPENS, so the app has to check who sent it")
    });
    println!("== a new viewer, while messages are under way");
    for past in [0, 1] {
        let mut sharer = Member::create();
        let (mut old, _) = sharer.add(1, past);
        let under_way = sharer.seal(b"old epoch");
        let (_, commit) = sharer.add(1, past);
        let next = sharer.seal(b"new epoch");
        println!("keeping {past} old epochs: new message before the commit {:?}", old[0].open(&next).map(|_| "opens"));
        old[0].open(&commit).unwrap();
        println!("keeping {past} old epochs: old message after the commit {:?}, the new one again {:?}", old[0].open(&under_way).map(|_| "opens"), old[0].open(&next).map(|_| "opens"));
    }
    println!("== an hour at 10 a second (36,000 messages of 4 KB)");
    let mut sharer = Member::create();
    let (mut viewers, _) = sharer.add(1, 0);
    let (before, t) = (memory(), Instant::now());
    for i in 1..=36_000 {
        let m = sharer.seal(&[1; 4096]);
        viewers[0].open(&m).unwrap();
        if i % 12_000 == 0 { println!("{i}: memory +{} KB, {:?} for each", memory().saturating_sub(before) >> 10, t.elapsed() / i) }
    }
}

/// Random and cut-off messages to the reader.
pub fn reader() {
    let mut t = Term::new(term::config(Osc52::Disabled, 100), &TermSize::new(120, 40), term::Events::default());
    Processor::<alacritty_terminal::vte::ansi::StdSyncHandler>::new().advance(&mut t, "\x1b[31mhello\x1b[0m w\u{f6}rld \u{4f60}\u{597d}\r\n".repeat(50).as_bytes());
    let good = rows::message(1, &rows::screen(&t), None, &[]);
    assert!(rows::read(&good).is_some());
    let mut seed = 88172645463325252u64;
    let mut next = || { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; seed as usize };
    let (mut taken, mut bad) = (0, 0);
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(60) {
        let mut m = good.clone();
        for _ in 0..next() % 8 + 1 { let i = next() % m.len(); m[i] = next() as u8 }
        if next() % 3 == 0 { m.truncate(next() % m.len()) }
        match rows::read(&m) {
            Some((_, r, _)) => { taken += 1; assert!(r.iter().all(|r| !r.1.chars().any(rows::misleading) && (r.0 as usize) < 100)) }
            None => bad += 1,
        }
    }
    println!("{} damaged messages in 60 s: {bad} refused, {taken} still valid, no crash", bad + taken);
}

pub fn sizes() {
    for (cols, lines) in [(80usize, 24usize), (120, 40), (200, 50), (300, 100)] {
        for (name, kind) in [("plain text", 0), ("a color for each word", 1), ("own colors for each cell", 2), ("own colors and 4 marks", 3)] {
            let mut b = String::new();
            for r in 0..lines { for c in 0..cols {
                let ch = (b'a' + ((r * 7 + c) % 26) as u8) as char;
                match kind {
                    0 => b.push(ch),
                    1 => { if c % 8 == 0 { b += &format!("\x1b[3{}m", c / 8 % 8) } b.push(ch) }
                    _ => { b += &format!("\x1b[38;2;{};{};{};48;2;{};{};9m{ch}", r, c % 256, 1, c % 200, r); if kind == 3 { b += "\u{301}\u{302}\u{303}\u{304}" } }
                }
            } }
            let mut t = Term::new(term::config(Osc52::Disabled, 10), &TermSize::new(cols, lines), term::Events::default());
            Processor::<alacritty_terminal::vte::ansi::StdSyncHandler>::new().advance(&mut t, b.as_bytes());
            let s = Instant::now();
            let m = rows::message(1, &rows::screen(&t), None, &[]);
            println!("{cols}x{lines}, {name}: {} bytes{}, made in {:?}", m.len(), if rows::fill(m.clone()).is_none() { " (OVER 60 KB)" } else { "" }, s.elapsed());
            assert!(rows::read(&m).is_some());
        }
    }
}
