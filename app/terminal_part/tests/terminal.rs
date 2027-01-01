//! The whole program, as the app starts it, with a shell that does what the test wants.

use std::io::{BufReader, Read, Write};
#[cfg(windows)]
use std::path::Path;
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, channel};
use std::thread::sleep;
use std::time::{Duration, Instant};

use null9_terminal::picture::{self, Cell, Picture};

mod harmful;
mod system;

const START: &str = r#"{"start":{"columns":80,"rows":24}}"#;
/// Long enough for a busy machine.
const SOON: Duration = Duration::from_secs(20);

const STARTED: u8 = 0;
const WINDOW: u8 = 1;
const CALL: u8 = 2;
const HIDDEN: u8 = 3;
const BUSY: u8 = 4;
const ENDED: u8 = 5;
const LOOK: u8 = 6;

struct App {
    program: Child,
    to: Option<ChildStdin>,
    answers: Receiver<(u8, Vec<u8>)>,
    folder: PathBuf,
}

/// A folder of its own for each test, to talk with the shell.
fn folder() -> PathBuf {
    static COUNT: AtomicU32 = AtomicU32::new(0);
    let name =
        format!("null9-terminal-{}-{}", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed));
    // With a space, as in many a Windows account.
    let folder = std::env::temp_dir().join(name).join("a b");
    std::fs::create_dir_all(&folder).unwrap();
    folder
}

fn made_up_shell() -> PathBuf {
    let mut path = std::env::current_exe().unwrap();
    while path.file_name().is_some_and(|name| name != "debug" && name != "release") {
        path.pop();
    }
    path.join("examples").join(format!("made_up_shell{}", std::env::consts::EXE_SUFFIX))
}

impl App {
    fn new(what: &str, more: &[&str]) -> App {
        App::with(what, more, |_| {})
    }

    fn with(what: &str, more: &[&str], change: impl Fn(&mut Command)) -> App {
        let folder = folder();
        let mut command = Command::new(made_up_shell());
        command.args(["run", what]).arg(&folder).args(more);
        change(&mut command);
        App::start(command, folder)
    }

    fn start(mut command: Command, folder: PathBuf) -> App {
        let mut program =
            command.stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().expect("it starts");
        let mut from = BufReader::new(program.stdout.take().unwrap());
        let (send, answers) = channel();
        std::thread::spawn(move || {
            let mut head = [0; 5];
            while from.read_exact(&mut head).is_ok() {
                let length = u32::from_le_bytes(head[1..].try_into().unwrap()) as usize;
                assert!(length <= picture::LONGEST);
                let mut body = vec![0; length];
                if from.read_exact(&mut body).is_err() || send.send((head[0], body)).is_err() {
                    break;
                }
            }
        });
        let to = program.stdin.take();
        let mut app = App { program, to, answers, folder };
        app.say(START);
        app
    }

    fn say(&mut self, line: &str) {
        writeln!(self.to.as_mut().unwrap(), "{line}").unwrap();
    }

    /// The next answer, or `None` once the program has ended.
    fn next(&self) -> Option<(u8, Vec<u8>)> {
        match self.answers.recv_timeout(SOON) {
            Ok(answer) => Some(answer),
            Err(RecvTimeoutError::Disconnected) => None,
            Err(RecvTimeoutError::Timeout) => panic!("no answer in time"),
        }
    }

    fn expect(&self, kind: u8) -> Vec<u8> {
        let (found, body) = self.next().expect("the program goes on");
        assert_eq!(found, kind, "it begins with {:?}", body.first());
        body
    }

    fn picture(&mut self, side: &str, whole: bool) -> Picture {
        self.say(&format!(r#"{{"picture":{{"for":"{side}","whole":{whole}}}}}"#));
        let body = self.expect(if side == "call" { CALL } else { WINDOW });
        picture::read(&body).expect("a picture that the app would take")
    }

    /// What the person would be shown before the call sees anything.
    fn look(&mut self) -> Picture {
        self.say(r#""look""#);
        picture::read(&self.expect(LOOK)).expect("a picture that the app would take")
    }

    fn agree_to(&mut self, picture: &Picture) {
        self.say(&format!(r#"{{"show":{{"looked_at":{}}}}}"#, picture.number));
    }

    /// The person agrees to what is there.
    fn agree(&mut self) {
        let picture = self.look();
        self.agree_to(&picture);
    }

    fn tell(&self, name: &str) {
        std::fs::write(self.folder.join(name), "").unwrap();
    }

    /// Takes whole pictures until one has this text.
    fn wait_for_text(&mut self, side: &str, wanted: &str) -> String {
        let start = Instant::now();
        loop {
            let seen = text(&self.picture(side, true));
            if seen.contains(wanted) {
                return seen;
            }
            assert!(start.elapsed() < SOON, "no {wanted:?} in {seen:?}");
            sleep(Duration::from_millis(20));
        }
    }

    /// What the shell noted under this name.
    fn note(&self, name: &str) -> String {
        let start = Instant::now();
        loop {
            if let Ok(text) = std::fs::read_to_string(self.folder.join(name)) {
                return text;
            }
            assert!(start.elapsed() < SOON, "the shell noted no {name:?}");
            sleep(Duration::from_millis(20));
        }
    }

    fn process(&self, name: &str) -> system::Process {
        system::Process::new(self.note(name).parse().unwrap())
    }

    fn wait_for_end(&mut self) {
        let start = Instant::now();
        while self.program.try_wait().unwrap().is_none() {
            assert!(start.elapsed() < Duration::from_secs(60), "the program goes on");
            sleep(Duration::from_millis(20));
        }
    }
}

impl Drop for App {
    fn drop(&mut self) {
        let _ = self.program.kill();
        let _ = self.program.wait();
        let _ = std::fs::remove_dir_all(self.folder.parent().unwrap());
    }
}

fn text(picture: &Picture) -> String {
    let rows = picture.lines.iter().chain(picture.rows.iter().map(|(_, row)| row));
    rows.map(|row| row.iter().map(Cell::text).collect::<String>()).collect::<Vec<_>>().join("\n")
}

/// The shell ends within the 2 seconds that it has, and some time for a busy machine.
fn assert_ends(process: &system::Process) {
    let start = Instant::now();
    while process.is_alive() {
        assert!(start.elapsed() < Duration::from_secs(6), "it is still there");
        sleep(Duration::from_millis(20));
    }
}

#[test]
fn the_usual_shell_answers() {
    let mut command = Command::new(made_up_shell());
    command.arg("usual");
    let mut app = App::start(command, folder());
    app.expect(STARTED);
    // PowerShell takes a while. What is typed meanwhile waits for it.
    app.say(r#"{"text":"echo tri''al-works"}"#);
    app.say(r#"{"key":{"name":"enter"}}"#);
    let expected = if cfg!(windows) { "tri''al-works" } else { "trial-works" };
    app.wait_for_text("window", expected);
    app.say(r#"{"text":"exit"}"#);
    app.say(r#"{"key":{"name":"enter"}}"#);
    app.expect(WINDOW);
    assert_eq!(app.expect(ENDED), [0]);
    app.wait_for_end();
}

#[test]
fn the_real_program_refuses_administrators() {
    let program = env!("CARGO_BIN_EXE_null9-terminal");
    let app = App::start(Command::new(program), folder());
    if system::is_administrator() {
        assert_eq!(app.expect(ENDED), [1]);
        assert_eq!(app.next(), None);
    } else {
        app.expect(STARTED);
    }
}

#[test]
fn last_words_arrive_before_the_end() {
    let app = App::new("leave", &[]);
    app.expect(STARTED);
    // Nobody asked for a picture.
    let last = picture::read(&app.expect(WINDOW)).unwrap();
    assert!(text(&last).contains("last words"), "{last:?}");
    assert_eq!(app.expect(ENDED), [0]);
    assert_eq!(app.next(), None);
}

#[test]
fn a_wrong_command_ends_it() {
    for wrong in ["{}", START, r#"{"size":{"columns":5,"rows":5}}"#] {
        let mut app = App::new("stubborn", &[]);
        app.expect(STARTED);
        let shell = app.process("shell");
        app.say(wrong);
        assert_eq!(app.expect(ENDED), [3]);
        app.wait_for_end();
        assert_ends(&shell);
    }
}

#[test]
fn the_call_sees_nothing_before_it_is_shown_or_after_it_is_hidden() {
    let mut app = App::new("say", &["SECRET"]);
    app.expect(STARTED);
    app.wait_for_text("window", "SECRET");
    app.say(r#"{"picture":{"for":"call","whole":true}}"#);
    // The window still gets its own, and no picture for the call came before it.
    app.picture("window", true);
    app.say(r#"{"show":"empty"}"#);
    assert!(!text(&app.picture("call", false)).contains("SECRET"));
    app.say(r#"{"picture":{"for":"call"}}"#);
    app.say(r#""hide""#);
    assert_eq!(app.expect(HIDDEN), [0]);
    app.say(r#"{"picture":{"for":"call","whole":true}}"#);
    app.picture("window", true);
}

#[test]
fn what_was_printed_during_a_pause_never_goes_out_later() {
    let mut app = App::new("secret", &[]);
    app.expect(STARTED);
    app.agree();
    app.picture("call", true);
    app.say(r#""hide""#);
    app.expect(HIDDEN);
    app.tell("go");
    app.note("done");
    // Some of it may still be on its way to the program.
    app.say(r#"{"show":"empty"}"#);
    for _ in 0..10 {
        assert!(!text(&app.picture("call", true)).contains("SECRET"));
        sleep(Duration::from_millis(20));
    }
}

/// A secret from a pause is under a program with the whole screen, and comes back when that
/// ends. The person agreed only to the program.
#[test]
fn a_secret_under_a_program_is_not_shown_when_that_ends() {
    let kinds: &[&str] = if cfg!(windows) { &["new", "old"] } else { &["new"] };
    for kind in kinds {
        for speed in ["slow", "fast"] {
            for empty in [false, true] {
                let mut app = App::new("under", &[kind, speed]);
                app.expect(STARTED);
                app.agree();
                app.picture("call", true);
                app.say(r#""hide""#);
                app.expect(HIDDEN);
                app.tell("go");
                app.note("runs");
                app.wait_for_text("window", "EDITOR");
                if empty {
                    app.say(r#"{"show":"empty"}"#);
                } else {
                    let look = app.look();
                    assert!(text(&look).contains("EDITOR") && !text(&look).contains("SECRET"));
                    app.agree_to(&look);
                }
                assert_eq!(text(&app.picture("call", true)).contains("EDITOR"), !empty);
                app.tell("end");
                let what = format!("{kind}, {speed}, {empty}");
                let start = Instant::now();
                loop {
                    app.say(r#"{"picture":{"for":"call","whole":true}}"#);
                    let (found, body) = app.next().unwrap();
                    if found == HIDDEN {
                        assert_eq!(body, [1], "{what}");
                        break;
                    }
                    let seen = text(&picture::read(&body).unwrap());
                    assert!(!seen.contains("SEC"), "{what}: {seen}");
                    assert!(start.elapsed() < SOON, "{what}: nobody was asked, {seen}");
                    sleep(Duration::from_millis(5));
                }
                // The person is asked with all that would be seen now.
                app.wait_for_text("window", "after");
                let look = app.look();
                assert!(text(&look).contains("SECRET"), "{what}");
                app.agree_to(&look);
                assert!(text(&app.picture("call", true)).contains("SECRET"), "{what}");
            }
        }
    }
}

#[test]
fn what_changed_while_the_person_looked_is_not_shown() {
    let mut app = App::new("secret", &[]);
    app.expect(STARTED);
    let look = app.look();
    app.tell("go");
    app.note("done");
    app.agree_to(&look);
    assert_eq!(app.expect(HIDDEN), [2]);
    app.say(r#"{"picture":{"for":"call","whole":true}}"#);
    app.picture("window", true);
}

/// Windows answers these itself.
#[cfg(unix)]
#[test]
fn a_program_that_never_reads_answers_can_still_be_stopped() {
    let mut app = App::new("ask", &[]);
    app.expect(STARTED);
    app.note("asked");
    app.say(r#"{"key":{"name":{"char":"c"},"ctrl":true}}"#);
    app.note("ctrl_c");
}

#[test]
fn a_flood_never_holds_up_the_app() {
    let mut app = App::new("flood", &[]);
    app.expect(STARTED);
    app.agree();
    // Only then has it looked whether all is still the same.
    app.picture("call", true);
    app.tell("go");
    app.wait_for_text("call", "All work");
    let mut longest = Duration::ZERO;
    for _ in 0..50 {
        let start = Instant::now();
        app.picture("call", false);
        longest = longest.max(start.elapsed());
        sleep(Duration::from_millis(20));
    }
    assert!(longest < Duration::from_secs(2), "{longest:?}");
    app.say(r#"{"size":{"columns":300,"rows":100}}"#);
    let picture = app.picture("window", true);
    assert_eq!((picture.columns, picture.height), (300, 100));
    let shell = app.process("shell");
    drop(app.to.take());
    app.wait_for_end();
    assert_ends(&shell);
}

#[test]
fn harmful_output_types_nothing_and_shows_only_rows() {
    let mut running = vec![];
    for (which, harm) in harmful::ALL.iter().enumerate() {
        let app = App::new("harm", &[&which.to_string()]);
        app.expect(STARTED);
        running.push((harm, app));
        if running.len() == 4 || which + 1 == harmful::ALL.len() {
            for ((name, _, expected), mut app) in running.drain(..) {
                let input = app.note("input");
                if cfg!(windows) {
                    // Windows answers most of it itself, in its own way.
                    assert!(!input.contains("HARM"), "{name}: {input}");
                } else {
                    assert_eq!(input, format!("{expected:?}"), "{name}");
                }
                // Windows Server 2022 itself shows nothing more after the huge numbers. The
                // program must go on then too, and give a picture.
                let is_lost = cfg!(windows) && *name == "huge numbers";
                let seen = app.wait_for_text("window", if is_lost { "" } else { "END" });
                assert!(!seen.contains("HARM"), "{name}: {seen}");
            }
        }
    }
}

#[test]
fn the_shell_gets_nothing_of_the_app() {
    let given = system::Given::new();
    let app = App::with("look", &[], |command| {
        command.env("NULL9_TOKEN", "x").env("Null9_other", "x").env("TEST_KEPT", "x");
        given.to(command);
    });
    app.expect(STARTED);
    let seen = app.note("seen");
    assert!(seen.starts_with("open: []"), "{seen}");
    assert!(!given.was_used());
}

#[test]
fn a_shell_that_goes_on_is_ended_when_the_app_closes_the_pipe() {
    let mut app = App::new("stubborn", &[]);
    app.expect(STARTED);
    let shell = app.process("shell");
    let child = cfg!(windows).then(|| app.process("child"));
    drop(app.to.take());
    app.wait_for_end();
    assert_ends(&shell);
    child.iter().for_each(assert_ends);
}

#[test]
fn a_shell_that_goes_on_is_ended_when_the_program_is_killed() {
    let mut app = App::new("stubborn", &[]);
    app.expect(STARTED);
    let shell = app.process("shell");
    let child = cfg!(windows).then(|| app.process("child"));
    assert!(shell.is_alive());
    app.program.kill().unwrap();
    app.wait_for_end();
    assert_ends(&shell);
    child.iter().for_each(assert_ends);
}

/// When the app is killed, the system closes its end of the pipes. This one never reads
/// either, so the program can't get rid of its answers.
#[test]
fn a_program_that_can_say_nothing_ends_too() {
    let folder = folder();
    let mut command = Command::new(made_up_shell());
    command.args(["run", "flood"]).arg(&folder);
    let mut program = command.stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
    let mut to = program.stdin.take().unwrap();
    writeln!(to, "{START}").unwrap();
    std::fs::write(folder.join("go"), "").unwrap();
    for _ in 0..200 {
        writeln!(to, r#"{{"picture":{{"for":"window","whole":true}}}}"#).unwrap();
        sleep(Duration::from_millis(5));
    }
    drop(to);
    let mut app = App { program, to: None, answers: channel().1, folder };
    let shell = app.process("shell");
    app.wait_for_end();
    assert_ends(&shell);
}

/// Someone may end all programs of this name, in the normal way.
#[cfg(unix)]
#[test]
fn whoever_ends_it_by_name_ends_the_shell_too() {
    let mut app = App::new("stubborn", &[]);
    app.expect(STARTED);
    let shell = app.process("shell");
    let id = app.program.id();
    let children = std::fs::read_to_string(format!("/proc/{id}/task/{id}/children")).unwrap();
    let children: Vec<u32> = children.split_whitespace().map(|id| id.parse().unwrap()).collect();
    let name = |id| std::fs::read_to_string(format!("/proc/{id}/comm")).unwrap();
    let start = Instant::now();
    let guard = loop {
        if let Some(guard) = children.iter().find(|id| name(**id) == "null9-shell-end\n") {
            break *guard;
        }
        assert!(start.elapsed() < SOON, "no second process");
        sleep(Duration::from_millis(20));
    };
    for id in [guard, id] {
        // SAFETY: both are ours.
        assert_eq!(unsafe { libc::kill(id as i32, libc::SIGTERM) }, 0);
    }
    app.wait_for_end();
    assert_ends(&shell);
}

/// Windows then looks for all of its libraries in its own folder only, from the first one on.
#[cfg(windows)]
#[test]
fn the_finished_file_says_where_libraries_come_from() {
    let file = std::fs::read(env!("CARGO_BIN_EXE_null9-terminal")).unwrap();
    let short = |at: usize| u16::from_le_bytes(file[at..at + 2].try_into().unwrap()) as usize;
    let long = |at: usize| u32::from_le_bytes(file[at..at + 4].try_into().unwrap()) as usize;
    let head = long(0x3c);
    assert_eq!(&file[head..head + 4], b"PE\0\0");
    let optional = head + 24;
    assert_eq!(short(optional), 0x20b, "a program with 64 bits");
    // The settings for loading are the 11th entry of the directory.
    let settings = long(optional + 112 + 10 * 8);
    let sections = optional + short(head + 20);
    let place = (0..short(head + 6))
        .map(|n| sections + n * 40)
        .find(|at| (long(at + 12)..long(at + 12) + long(at + 8)).contains(&settings))
        .map(|at| settings - long(at + 12) + long(at + 20))
        .expect("it has these settings");
    assert_eq!(short(place + 0x4e), 0x800);
}

fn ends_only_the_program(what: &str) {
    let mut app = App::new("fill", &[what]);
    app.expect(STARTED);
    let shell = app.process("shell");
    let program = system::Process::new(app.program.id());
    let mut most = 0;
    let start = Instant::now();
    while app.program.try_wait().unwrap().is_none() {
        most = most.max(program.memory());
        assert!(start.elapsed() < Duration::from_secs(60), "{most} bytes, and no end");
        sleep(Duration::from_millis(5));
    }
    assert!(most < 300 << 20, "{most} bytes");
    assert_eq!(app.next(), None, "it can't say goodbye");
    assert_ends(&shell);
}

#[cfg(unix)]
#[test]
fn a_title_without_end_ends_only_the_program() {
    ends_only_the_program("title");
}

/// Windows waits for the end of a title itself, so nothing of it gets here.
#[cfg(windows)]
#[test]
fn a_title_without_end_never_reaches_the_program() {
    let mut app = App::new("fill", &["title"]);
    app.expect(STARTED);
    let shell = app.process("shell");
    let program = system::Process::new(app.program.id());
    for _ in 0..100 {
        assert!(program.memory() < 50 << 20);
        sleep(Duration::from_millis(100));
    }
    app.picture("window", true);
    drop(app.to.take());
    app.wait_for_end();
    assert_ends(&shell);
}

#[test]
fn many_saved_titles_end_only_the_program() {
    ends_only_the_program("titles");
}

#[test]
fn piled_up_marks_end_only_the_program() {
    ends_only_the_program("marks");
}

#[test]
fn a_program_in_the_shell_may_use_much_memory() {
    let app = App::new("eat", &[]);
    app.expect(STARTED);
    assert_eq!(app.note("ate"), (600 * 256).to_string());
}

#[test]
fn it_says_whether_something_runs() {
    let mut command = Command::new(made_up_shell());
    command.arg("usual");
    let mut app = App::start(command, folder());
    app.expect(STARTED);
    let mut is_busy = |wanted: u8| {
        let start = Instant::now();
        loop {
            app.say(r#""busy""#);
            if app.expect(BUSY) == [wanted] {
                break;
            }
            assert!(start.elapsed() < SOON, "it never said {wanted}");
            sleep(Duration::from_millis(50));
        }
        let line = if cfg!(windows) { "ping -n 30 127.0.0.1" } else { "sleep 30" };
        app.say(&format!(r#"{{"text":"{line}"}}"#));
        app.say(r#"{"key":{"name":"enter"}}"#);
    };
    is_busy(0);
    is_busy(1);
}

#[cfg(windows)]
#[test]
fn no_library_from_another_folder_is_loaded() {
    let place = |folder: &Path| {
        let library = folder.join("conpty.dll");
        std::fs::copy(r"C:\Windows\System32\version.dll", &library).unwrap();
        library
    };
    let path = |folder: &Path| format!("{};{}", folder.display(), std::env::var("PATH").unwrap());
    // Windows deletes no file that is loaded. First without our care, so that we know that
    // this test would notice.
    for by_path in [true, false] {
        let folder = folder();
        let library = place(&folder);
        let mut careless = Command::new(made_up_shell());
        careless.arg("careless").stdout(Stdio::piped());
        if by_path {
            careless.env("PATH", path(&folder));
        } else {
            careless.current_dir(&folder);
        }
        let mut careless = careless.spawn().unwrap();
        let mut said = [0; 6];
        careless.stdout.take().unwrap().read_exact(&mut said).unwrap();
        assert_eq!(&said, b"loaded");
        assert!(std::fs::remove_file(&library).is_err());
        careless.kill().unwrap();
        careless.wait().unwrap();
    }

    let (in_path, current) = (folder(), folder());
    let libraries = [place(&in_path), place(&current)];
    let app = App::with("say", &["hello"], |command| {
        command.env("PATH", path(&in_path)).current_dir(&current);
    });
    app.expect(STARTED);
    let mut app = app;
    app.wait_for_text("window", "hello");
    for library in libraries {
        std::fs::remove_file(library).expect("it is not loaded");
    }
}
