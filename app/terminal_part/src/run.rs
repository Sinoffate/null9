//! Runs the shell, does what the app says, and gives it pictures.

use std::collections::VecDeque;
use std::fs::File;
use std::io::{self, BufReader, ErrorKind, Read, Write};
use std::sync::Arc;
use std::sync::mpsc::{self, Receiver, TryRecvError};
use std::thread;
use std::time::{Duration, Instant};

use alacritty_terminal::event::{OnResize, WindowSize};
use alacritty_terminal::tty::{self, ChildEvent, EventedPty, EventedReadWrite, Pty, Shell};
use polling::{Event, Events, PollMode, Poller};

use crate::process::{self, Guard, LAST_WORDS};
use crate::protocol::{self, Answer, Command, End, Side, Size, Why};
use crate::screen::Screen;
use crate::{keys, protocol::Command::Start as StartShell};

/// How much is read before the app gets another turn.
const AT_ONCE: usize = 64 * 1024;
/// How much typed and pasted text waits for a program that doesn't read it. What is typed
/// after that is lost.
const MOST_WAITING: usize = 8 * 1024 * 1024;
/// How much may wait before answers of the terminal are left out. A program that asks and
/// asks, and never reads, would otherwise leave no room for a Ctrl+C.
const MOST_ANSWERS: usize = 64 * 1024;
/// How long to read what was printed before the shell ended, or before the call may look.
const LAST_OUTPUT: Duration = Duration::from_millis(500);
/// Windows draws what programs print on a screen of its own first, about 60 times a second. So
/// only after this long without anything new is there no more to come.
const QUIET: Duration = Duration::from_millis(if cfg!(windows) { 100 } else { 0 });

pub struct Options {
    /// Another program than the person's shell, for tests: its path, and what comes after.
    pub shell: Option<(String, Vec<String>)>,
    /// Always, but in tests, which often run as one.
    pub refuses_administrators: bool,
}

/// Runs until the shell ends or the app closes the pipe.
pub fn run(options: &Options) -> ! {
    process::start_clean();
    let Ok((from_app, mut to_app)) = process::take_pipes() else {
        process::end();
    };
    let end = match start(options, from_app, &mut to_app) {
        Ok(terminal) => terminal.run(to_app),
        Err(end) => end,
    };
    let _ = Answer::Ended(end).write(&mut to_app);
    process::end();
}

/// Starts the shell once the app says so. The order matters: the shell must not get what
/// comes after it, and must be watched from the start.
fn start(options: &Options, from_app: File, to_app: &mut File) -> Result<Terminal, End> {
    if options.refuses_administrators && process::is_administrator() {
        return Err(End::Administrator);
    }
    let mut from_app = BufReader::new(from_app);
    let size = match protocol::read(&mut from_app) {
        Ok(Some(StartShell(size))) => size,
        Ok(None) => process::end(),
        _ => return Err(End::Command),
    };
    let (pty, guard) = start_shell(options, size).map_err(|_| End::NoShell)?;
    let Ok(poller) = Poller::new().map(Arc::new) else {
        guard.close(pty);
    };

    // From here on there is more than one thread.
    let (tell, commands) = mpsc::channel();
    let wake = poller.clone();
    thread::spawn(move || {
        loop {
            let command = protocol::read(&mut from_app).transpose();
            let is_last = !matches!(command, Some(Ok(_)));
            let _ = tell.send(command);
            let _ = wake.notify();
            if is_last {
                // It may be waiting for something that never comes.
                thread::sleep(LAST_WORDS);
                process::end();
            }
        }
    });
    if Answer::Started.write(to_app).is_err() {
        guard.close(pty);
    }
    Ok(Terminal {
        screen: Screen::new(size),
        pty,
        guard,
        poller,
        commands,
        to_shell: VecDeque::new(),
        window_waits: None,
        call_waits: None,
    })
}

fn start_shell(options: &Options, size: Size) -> io::Result<(Pty, Guard)> {
    let mut guard = Guard::new()?;
    let shell = match &options.shell {
        Some((program, arguments)) => Some(Shell::new(program.clone(), arguments.clone())),
        None => process::usual_shell(),
    };
    let options = tty::Options {
        shell,
        working_directory: process::home(),
        env: process::shell_environment(),
        #[cfg(windows)]
        escape_args: true,
        ..tty::Options::default()
    };
    let pty = tty::new(&options, window_size(size), 0)?;
    // Without these two, it must not go on.
    if guard.watch(&pty).and_then(|()| process::limit_memory()).is_err() {
        guard.close(pty);
    }
    Ok((pty, guard))
}

fn window_size(size: Size) -> WindowSize {
    // The size in pixels is made up. Nobody gets it but programs that ask the system.
    WindowSize {
        num_lines: size.rows.into(),
        num_cols: size.columns,
        cell_width: 8,
        cell_height: 16,
    }
}

struct Terminal {
    screen: Screen,
    pty: Pty,
    guard: Guard,
    poller: Arc<Poller>,
    commands: Receiver<Option<io::Result<Command>>>,
    to_shell: VecDeque<u8>,
    /// Whether the app waits for a picture, and if it must have every row.
    window_waits: Option<bool>,
    call_waits: Option<bool>,
}

/// Why the loop is over.
enum Over {
    End(End),
    AppIsGone,
}

impl Terminal {
    fn run(mut self, mut to_app: File) -> ! {
        match self.work(&mut to_app) {
            Over::End(end) => {
                let _ = Answer::Ended(end).write(&mut to_app);
            }
            Over::AppIsGone => {}
        }
        self.guard.close(self.pty);
    }

    fn work(&mut self, to_app: &mut File) -> Over {
        let mut interest = Event::readable(0);
        // SAFETY: the terminal lives longer than the loop below, the only place that waits.
        if unsafe { self.pty.register(&self.poller, interest, PollMode::Level) }.is_err() {
            return Over::End(End::NoShell);
        }
        let mut events = Events::new();
        let mut buffer = vec![0; AT_ONCE];
        let mut has_more = false;
        loop {
            let until = self.screen.waits_until();
            let time = if has_more {
                Some(Duration::ZERO)
            } else {
                until.map(|until| until.saturating_duration_since(Instant::now()))
            };
            events.clear();
            if let Err(error) = self.poller.wait(&mut events, time)
                && error.kind() != ErrorKind::Interrupted
            {
                return Over::AppIsGone;
            }

            loop {
                match self.commands.try_recv() {
                    Ok(Some(Ok(command))) => match self.obey(command, to_app) {
                        Ok(true) => {}
                        Ok(false) => return Over::End(End::Command),
                        Err(_) => return Over::AppIsGone,
                    },
                    Ok(Some(Err(_))) => return Over::End(End::Command),
                    Ok(None) | Err(TryRecvError::Disconnected) => return Over::AppIsGone,
                    Err(TryRecvError::Empty) => break,
                }
            }

            let has_ended = matches!(self.pty.next_child_event(), Some(ChildEvent::Exited(_)));
            if has_ended {
                self.read_the_rest(&mut buffer);
            } else {
                has_more = self.read(&mut buffer) == buffer.len();
            }
            let is_time = until.is_some_and(|until| until <= Instant::now());
            if is_time || has_ended {
                self.screen.end_wait();
            }
            if has_ended {
                // The app gets the last words without asking.
                self.window_waits.get_or_insert(false);
                self.call_waits.get_or_insert(false);
            }
            if self.tell_if_hidden(to_app).and_then(|()| self.give_pictures(to_app)).is_err() {
                return Over::AppIsGone;
            }
            if has_ended {
                return Over::End(End::Shell);
            }

            let answers = self.screen.take_answers();
            if self.to_shell.len() + answers.len() <= MOST_ANSWERS {
                self.add_input(answers);
            }
            self.write();
            if interest.writable == self.to_shell.is_empty() {
                interest.writable = !self.to_shell.is_empty();
                if self.pty.reregister(&self.poller, interest, PollMode::Level).is_err() {
                    return Over::End(End::NoShell);
                }
            }
        }
    }

    /// Returns false if the command makes no sense now.
    fn obey(&mut self, command: Command, to_app: &mut File) -> io::Result<bool> {
        match command {
            StartShell(_) => return Ok(false),
            Command::Size(size) => {
                self.screen.resize(size);
                // If the system refuses, the library ends the process, and so the terminal.
                self.pty.on_resize(window_size(size));
                self.tell_if_hidden(to_app)?;
            }
            Command::Key(key) => self.add_input(keys::key(key, self.screen.mode())),
            Command::Text(text) => self.add_input(keys::text(&text)),
            Command::Paste(text) => self.add_input(keys::paste(&text, self.screen.mode())),
            Command::Picture { side, whole } => {
                let waits = match side {
                    Side::Window => &mut self.window_waits,
                    Side::Call => &mut self.call_waits,
                };
                *waits = Some(whole || *waits == Some(true));
            }
            Command::Look => {
                self.read_the_rest(&mut vec![0; AT_ONCE]);
                Answer::Look(self.screen.look()).write(to_app)?;
            }
            Command::Show(start) => {
                self.call_waits = None;
                self.screen.hide();
                // What is on its way was printed before this, and must not count as new.
                self.read_the_rest(&mut vec![0; AT_ONCE]);
                if !self.screen.show(start) {
                    Answer::Hidden(Why::Changed).write(to_app)?;
                }
            }
            Command::Hide => {
                self.call_waits = None;
                self.screen.hide();
                Answer::Hidden(Why::Asked).write(to_app)?;
            }
            Command::Busy => {
                Answer::Busy(self.guard.is_busy(&self.pty)).write(to_app)?;
            }
        }
        Ok(true)
    }

    fn tell_if_hidden(&mut self, to_app: &mut File) -> io::Result<()> {
        if self.screen.was_hidden() {
            self.call_waits = None;
            Answer::Hidden(Why::OldText).write(to_app)?;
        }
        Ok(())
    }

    fn give_pictures(&mut self, to_app: &mut File) -> io::Result<()> {
        for side in [Side::Window, Side::Call] {
            let waits = match side {
                Side::Window => &mut self.window_waits,
                Side::Call => &mut self.call_waits,
            };
            if let Some(is_whole) = *waits
                && let Some(picture) = self.screen.picture(side, is_whole)
            {
                *waits = None;
                Answer::Picture(side, picture).write(to_app)?;
            }
        }
        Ok(())
    }

    /// Reads what there is, up to one buffer. Returns how much it was.
    fn read(&mut self, buffer: &mut [u8]) -> usize {
        let mut count = 0;
        while count < buffer.len() {
            match self.pty.reader().read(&mut buffer[count..]) {
                Ok(0) => break,
                Ok(more) => count += more,
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                Err(error) => {
                    if error.kind() != ErrorKind::WouldBlock && count == 0 {
                        // Nobody has the terminal open, but the shell has not ended yet.
                        // The system reports this again and again.
                        thread::sleep(Duration::from_millis(10));
                    }
                    break;
                }
            }
        }
        self.screen.print(&buffer[..count]);
        count
    }

    /// Reads all that was printed up to now. Programs may go on printing, so this has an end.
    fn read_the_rest(&mut self, buffer: &mut [u8]) {
        let start = Instant::now();
        let mut last = start;
        while start.elapsed() < LAST_OUTPUT {
            if self.read(buffer) > 0 {
                last = Instant::now();
            } else if last.elapsed() >= QUIET {
                break;
            } else {
                thread::sleep(Duration::from_millis(5));
            }
        }
    }

    fn add_input(&mut self, bytes: Vec<u8>) {
        if self.to_shell.len() + bytes.len() <= MOST_WAITING {
            self.to_shell.extend(bytes);
        }
    }

    fn write(&mut self) {
        while !self.to_shell.is_empty() {
            match self.pty.writer().write(self.to_shell.as_slices().0) {
                Ok(0) | Err(_) => break,
                Ok(count) => drop(self.to_shell.drain(..count)),
            }
        }
    }
}
