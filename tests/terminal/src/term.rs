//! A shell in alacritty_terminal, and what it wants from us.
use alacritty_terminal::{
    Term,
    event::{Event, EventListener, WindowSize},
    event_loop::{EventLoop, EventLoopSender},
    sync::FairMutex,
    term::{Config, Osc52, test::TermSize},
    tty,
};
use std::sync::{Arc, Mutex};

#[derive(Clone, Default)]
pub struct Events(pub Arc<Mutex<Vec<String>>>, pub Arc<Mutex<Option<EventLoopSender>>>);

impl EventListener for Events {
    fn send_event(&self, event: Event) {
        let text = match &event {
            Event::MouseCursorDirty | Event::Wakeup | Event::CursorBlinkingChange => return,
            Event::PtyWrite(text) => {
                // Only what the design allows: attributes, status, cursor position, size, mode reports.
                if let Some(sender) = &*self.1.lock().unwrap() {
                    let _ = sender.send(alacritty_terminal::event_loop::Msg::Input(
                        text.clone().into_bytes().into(),
                    ));
                }
                format!("PtyWrite({:?})", text)
            }
            Event::ColorRequest(i, f) => format!(
                "ColorRequest({i}) would write {:?}",
                f(alacritty_terminal::vte::ansi::Rgb { r: 1, g: 2, b: 3 })
            ),
            Event::TextAreaSizeRequest(f) => format!("TextAreaSizeRequest would write {:?}", f(size(80, 24))),
            Event::ClipboardLoad(t, f) => format!("ClipboardLoad({t:?}) would write {:?}", f("SECRET")),
            other => format!("{other:?}"),
        };
        let mut events = self.0.lock().unwrap();
        if events.len() < 10_000 {
            events.push(text.chars().take(160).collect());
        }
    }
}

pub fn size(cols: u16, rows: u16) -> WindowSize {
    WindowSize { num_lines: rows, num_cols: cols, cell_width: 8, cell_height: 16 }
}

pub fn config(osc52: Osc52, history: usize) -> Config {
    Config { scrolling_history: history, osc52, ..Config::default() }
}

pub struct Shell {
    pub term: Arc<FairMutex<Term<Events>>>,
    pub events: Events,
    pub to: EventLoopSender,
    pub done: Option<std::thread::JoinHandle<()>>,
    pub pid: u32,
}

pub fn start(shell: Option<(&str, &[&str])>, cols: u16, rows: u16, history: usize) -> std::io::Result<Shell> {
    let options = tty::Options {
        shell: shell.map(|(p, a)| tty::Shell::new(p.into(), a.iter().map(|a| a.to_string()).collect())),
        drain_on_exit: true,
        ..Default::default()
    };
    let pty = tty::new(&options, size(cols, rows), 0)?;
    #[cfg(unix)]
    let pid = pty.child().id();
    #[cfg(windows)]
    let pid = pty.child_watcher().pid().map(|p| p.get()).unwrap_or(0);
    let events = Events::default();
    let term = Arc::new(FairMutex::new(Term::new(
        config(Osc52::Disabled, history),
        &TermSize::new(cols.into(), rows.into()),
        events.clone(),
    )));
    let event_loop = EventLoop::new(term.clone(), events.clone(), pty, true, false)?;
    let to = event_loop.channel();
    *events.1.lock().unwrap() = Some(event_loop.channel());
    let thread = event_loop.spawn();
    // Dropping the loop drops the terminal, which waits for the shell.
    let done = Some(std::thread::spawn(move || drop(thread.join())));
    Ok(Shell { term, events, to, done, pid })
}
