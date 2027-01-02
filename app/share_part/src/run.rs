//! Runs one share: does what the app says, and ends when it should.

use std::fs::File;
use std::io::{Read, Write};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::VideoBuffer;
use tokio::runtime::Runtime;
use tokio::sync::oneshot;
use tokio::task::JoinHandle;
use tokio::time::timeout;
use zeroize::{Zeroize, Zeroizing};

use crate::apps::{Apps, List};
use crate::area::Scope;
use crate::capture::{self, Picture, Source};
use crate::cover::{self, Cover};
use crate::obs::receiver::{self, News};
use crate::previews::{Previews, Small, SmallCover};
use crate::process;
use crate::protocol::{
    Command, Covering, Format, LONGEST_LINE, Message, Password, Reader, Report, Settings, Stream,
    Token, Why,
};
use crate::recorder::Recorder;
use crate::share::{Ended, Share};

/// How long the app may say nothing. It says that it is still there every second.
const SILENCE: Duration = Duration::from_secs(4);

/// How long the media server may take to say goodbye. Nothing is sent any more by then.
const GOODBYE: Duration = Duration::from_secs(1);

/// Talks to the app until the share ends, and then ends the process.
pub fn run(source: impl Source) -> ! {
    let Ok((from_app, to_app)) = process::take_pipes() else { process::end() };
    let Ok(runtime) = Runtime::new() else { process::end() };
    let (previews, pictures) = Previews::new();
    let session = Arc::new(Session {
        to_app: Mutex::new(to_app),
        writes_since: Mutex::new(None),
        previews,
        apps: List::default(),
        runtime,
        share: OnceLock::new(),
        connection: Mutex::new(None),
    });
    let shows = session.clone();
    thread::spawn(move || {
        for small in pictures {
            shows.preview(&small);
        }
    });
    let watches = session.clone();
    thread::spawn(move || watches.end_if_nobody_reads());
    let why = session.follow(from_app, source);
    session.finish(why);
}

struct Session {
    to_app: Mutex<File>,
    /// When we began to write what the app has not taken in yet.
    writes_since: Mutex<Option<Instant>>,
    previews: Previews,
    apps: List,
    runtime: Runtime,
    share: OnceLock<Share>,
    /// There is only ever one. Dropping the sender closes it.
    connection: Mutex<Option<(oneshot::Sender<()>, JoinHandle<()>)>>,
}

impl Session {
    fn tell(&self, report: &Report) {
        self.write(report, &[]);
    }

    /// Shows the app what is captured.
    fn preview(&self, small: &Small) {
        if self.previews.is_on() {
            let (width, height) = (small.width, small.height);
            self.write(&Report::Preview { width, height }, &small.pixels);
        }
    }

    fn write(&self, report: &Report, pixels: &[u8]) {
        let mut line = serde_json::to_vec(report).unwrap_or_default();
        line.push(b'\n');
        let mut to_app = lock(&self.to_app);
        *lock(&self.writes_since) = Some(Instant::now());
        let is_written = to_app.write_all(&line).and_then(|()| to_app.write_all(pixels)).is_ok();
        *lock(&self.writes_since) = None;
        if !is_written || matches!(report, Report::Ended { .. }) {
            // The app has gone, or this was the last thing to say.
            process::end();
        }
    }

    /// Ends the share if the app reads nothing for as long as it may say nothing. A preview does
    /// not fit in the pipe, so a frozen app leaves us waiting in the middle of one. Then
    /// [`Session::follow`] can't confirm anything, and no longer notices the silence.
    fn end_if_nobody_reads(self: &Arc<Self>) -> ! {
        while lock(&self.writes_since).is_none_or(|since| since.elapsed() < SILENCE) {
            thread::sleep(SILENCE / 16);
        }
        let session = self.clone();
        thread::spawn(move || session.finish(None));
        // Something else could be ending the share already, and wait to say why.
        thread::sleep(GOODBYE * 2);
        process::end();
    }

    /// Does what the app says. Returns why the share must end, or nothing if the app has
    /// gone.
    ///
    /// The commands about keys are done right here, so that a slow connection never keeps an
    /// old key in use, and the app's confirmation means what it says.
    fn follow(self: &Arc<Self>, from_app: File, source: impl Source) -> Option<Why> {
        let mut lines = Lines::new(from_app);
        let mut reader = Reader::default();
        let mut source = Some(source);
        // Set while we may still be told where to wait for OBS.
        let mut may_open = false;
        let mut may_zoom = false;
        let mut may_have_apps = false;
        loop {
            let message = match lines.next(SILENCE)? {
                Ok(line) => reader.read(&line),
                Err(TooLong) => return Some(Why::NotUnderstood),
            };
            let Ok(Message { n, command }) = message else { return Some(Why::NotUnderstood) };
            // The turn that began with this message, if it covers the share.
            let mut covers = None;
            match (command, self.share.get()) {
                (Command::Alive, _) => {}
                (Command::Stop, share) => {
                    if let Some(share) = share {
                        share.use_slot(None);
                    }
                    self.tell(&Report::Done { n });
                    return Some(Why::Stopped);
                }
                (Command::Encoders, None) => {
                    let (work, newer): (Vec<_>, Vec<_>) = capture::encoders()
                        .into_iter()
                        .partition(|(_, format)| *format == Format::H264);
                    let work = work.into_iter().map(|(encoder, _)| encoder).collect::<Vec<_>>();
                    let zooms = capture::zooms(&work);
                    self.tell(&Report::Encoders { work, newer, zooms });
                    self.tell(&Report::Done { n });
                    return Some(Why::Stopped);
                }
                (Command::Start(settings), None) => {
                    may_zoom = settings.may_zoom;
                    may_have_apps = settings.may_have_apps();
                    self.start(settings, source.take()?);
                }
                (Command::Receive(Stream { name, limits }), None) => {
                    // The password comes next, and no desktop looks at us here.
                    process::hide_memory();
                    let _ = self.share.set(Share::of_stream(name, limits, self.reporter()));
                    may_open = true;
                }
                (Command::Open { port, password }, Some(_)) if may_open => {
                    may_open = false;
                    self.open(port, password);
                }
                (Command::Hold(is_held), Some(share)) => {
                    if !share.hold(is_held) {
                        return Some(Why::NotUnderstood);
                    }
                }
                (Command::Format(format), Some(share)) if !share.is_stream() => {
                    share.encode_as(format);
                }
                (Command::Preview(size), Some(share)) if !share.is_stream() => {
                    self.previews.turn(size);
                }
                (Command::Measure(is_on), Some(share)) => share.measure(is_on),
                (Command::Zoom(is_wanted), Some(share)) if !share.is_stream() => {
                    share.zoom(is_wanted && may_zoom);
                }
                (Command::Area(area), Some(share)) if share.has_picture() => {
                    if !share.place(area) {
                        return Some(Why::NotUnderstood);
                    }
                }
                (Command::Look(is_wanted), Some(share)) if share.is_in_part() => {
                    self.previews.look(is_wanted);
                }
                (Command::Apps(apps), Some(_)) if may_have_apps => self.apps.set(apps),
                (Command::CheckAgain, Some(_)) if may_have_apps => self.apps.try_again(),
                (Command::Cover(None), Some(share)) if !share.is_stream() => share.uncover(),
                (Command::Cover(Some(covering)), Some(share)) if !share.is_stream() => {
                    let Covering { color, picture, keeps_sound } = covering;
                    // Before the pixels, which can take a moment.
                    share.hide(keeps_sound);
                    let picture = match picture.map(|size| (size.width, size.height)) {
                        Some(size) => Some((size, lines.take(cover::bytes_of(size), SILENCE)?)),
                        None => None,
                    };
                    covers = Some(share.show_cover(Cover::new(color, picture)));
                }
                (Command::Connect { address, token, track, sound }, Some(share))
                    if share.has_picture() && (sound.is_none() || share.has_sound()) =>
                {
                    self.connect(address, token, track, sound);
                }
                (Command::Key { slot, key, sound }, Some(share)) if share.has_picture() => {
                    if !share.set_keys(slot, &key, sound.as_ref()) {
                        return Some(Why::NotEncrypted);
                    }
                }
                (Command::Forget { slot }, Some(share)) => {
                    if !share.forget(slot) {
                        return Some(Why::NotEncrypted);
                    }
                }
                (Command::Use { slot }, Some(share)) => share.use_slot(slot),
                (Command::Limit(limits), Some(share)) => share.limit(limits),
                // Out of order.
                _ => return Some(Why::NotUnderstood),
            }
            self.tell(&Report::Done { n });
            if let Some(turn) = covers {
                let session = self.clone();
                self.runtime.spawn(async move {
                    if let Some(share) = session.share.get() {
                        share.confirm_cover(turn).await;
                    }
                });
            }
        }
    }

    fn reporter(self: &Arc<Self>) -> Box<dyn Fn(Report) + Send + Sync> {
        let session = self.clone();
        Box::new(move |report| session.tell(&report))
    }

    /// Waits for OBS, and gives its stream on.
    fn open(self: &Arc<Self>, port: u16, password: Password) {
        let session = self.clone();
        thread::spawn(move || {
            let hears = session.clone();
            let tell = Arc::new(move |news| match news {
                News::Picture { frame, size, follows, time } => {
                    let share = hears.share.get();
                    let why = share.and_then(|share| share.pass(&frame, size, follows, time));
                    if why.is_some() {
                        hears.finish(why);
                    }
                }
                News::Sound(samples) => {
                    if let Some(share) = hears.share.get() {
                        share.hear(&samples);
                    }
                }
                News::Problem(what) => hears.tell(&Report::Problem { what }),
            });
            let why = receiver::run(port, &password, tell);
            session.finish(Some(why));
        });
    }

    fn start(self: &Arc<Self>, settings: Settings, source: impl Source) {
        let with_sound = settings.sound_without.is_some();
        let share = Share::new(
            settings.name.clone(),
            settings.limits,
            settings.format,
            with_sound,
            if settings.in_part { Scope::Nothing } else { Scope::Whole },
            self.reporter(),
        );
        let _ = self.share.set(share);
        self.apps.set(settings.apps.clone());
        let session = self.clone();
        thread::spawn(move || {
            let share = || session.share.get().expect("it is set before this thread starts");
            let heard = session.clone();
            let hear = Box::new(move |samples: &[i16]| {
                if let Some(share) = heard.share.get() {
                    share.hear(samples);
                }
            });
            // Before the capture, because the first picture hides our memory. A sound server
            // may want to look at who asks.
            let _recorder = Recorder::start(&settings, hear).unwrap_or_else(|why| {
                share().leave_out_sound(why);
                None
            });
            let shown = session.clone();
            let mut small_cover = SmallCover::default();
            let show = Box::new(move |picture| {
                let share = shown.share.get().expect("it is set before this thread starts");
                let Some(mut picture) = picture else { return share.wanted() };
                if let Picture::Plain { picture, .. } = &mut picture
                    && let Some(most) = shown.previews.is_due(Instant::now())
                {
                    // The person sees what viewers see.
                    let small = if let Some(cover) = share.cover() {
                        small_cover.of(cover, (picture.width(), picture.height()), most)
                    } else {
                        small_cover = SmallCover::default();
                        Small::of(picture, most)
                    };
                    shown.previews.give(small);
                }
                share.show(picture)
            });
            let apps = Apps { list: &session.apps, tell: &|report| session.tell(&report) };
            let why = source.run(&settings, show, &session.previews, &apps);
            session.finish(Some(why));
        });
    }

    /// Connects to the media server, once any connection before this one is closed.
    fn connect(
        self: &Arc<Self>,
        address: String,
        token: Token,
        track: String,
        sound: Option<String>,
    ) {
        let mut connection = lock(&self.connection);
        let before = connection.take();
        let session = self.clone();
        let (close, closing) = oneshot::channel();
        let task = self.runtime.spawn(async move {
            if let Some((close, task)) = before {
                drop(close);
                let _ = task.await;
            }
            let Some(share) = session.share.get() else { return };
            match share.connect(address, token, &track, sound.as_deref(), closing).await {
                Ended::Closed => {}
                Ended::Lost => session.tell(&Report::Lost),
                Ended::Wrong(why) => session.tell(&Report::Ended { why }),
            }
        });
        *connection = Some((close, task));
    }

    /// Stops sending, leaves the call, tells the app why, and ends the process.
    fn finish(&self, why: Option<Why>) -> ! {
        if let Some(share) = self.share.get() {
            share.use_slot(None);
        }
        // Held to the end, so that a second reason to stop doesn't cut this short.
        let mut connection = lock(&self.connection);
        if let Some((close, task)) = connection.take() {
            drop(close);
            let _ = self.runtime.block_on(async { timeout(GOODBYE, task).await });
        }
        if let Some(why) = why {
            self.tell(&Report::Ended { why });
        }
        process::end();
    }
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

struct TooLong;

/// Reads lines, and gives up when the app closes the pipe or says nothing.
struct Lines {
    pipe: File,
    buffer: Zeroizing<Vec<u8>>,
}

impl Lines {
    fn new(pipe: File) -> Self {
        // It never grows, so it never leaves a copy of a key behind.
        Self { pipe, buffer: Zeroizing::new(Vec::with_capacity(LONGEST_LINE + 1)) }
    }

    /// The next bytes, which are no line, or nothing if the app has gone or is frozen.
    fn take(&mut self, count: usize, patience: Duration) -> Option<Vec<u8>> {
        let have = count.min(self.buffer.len());
        let mut bytes = Vec::with_capacity(count);
        bytes.extend_from_slice(&self.buffer[..have]);
        let rest = self.buffer.len() - have;
        self.buffer.copy_within(have.., 0);
        self.buffer[rest..].zeroize();
        self.buffer.truncate(rest);
        bytes.resize(count, 0);
        let deadline = Instant::now() + patience;
        let mut at = have;
        while at < count {
            let left = deadline.saturating_duration_since(Instant::now());
            if !process::wait_for_input(&self.pipe, left) {
                return None;
            }
            // An error means that the app has gone, too.
            match self.pipe.read(&mut bytes[at..]) {
                Ok(more) if more > 0 => at += more,
                _ => return None,
            }
        }
        Some(bytes)
    }

    /// The next line, or nothing if the app has gone or is frozen.
    fn next(&mut self, patience: Duration) -> Option<Result<Zeroizing<Vec<u8>>, TooLong>> {
        let deadline = Instant::now() + patience;
        loop {
            if let Some(end) = self.buffer.iter().position(|byte| *byte == b'\n') {
                let line = Zeroizing::new(self.buffer[..end].to_vec());
                let rest = self.buffer.len() - end - 1;
                self.buffer.copy_within(end + 1.., 0);
                self.buffer[rest..].zeroize();
                self.buffer.truncate(rest);
                return Some(Ok(line));
            }
            if self.buffer.len() > LONGEST_LINE {
                return Some(Err(TooLong));
            }
            let left = deadline.saturating_duration_since(Instant::now());
            if !process::wait_for_input(&self.pipe, left) {
                return None;
            }
            let have = self.buffer.len();
            self.buffer.resize(LONGEST_LINE + 1, 0);
            // An error means that the app has gone, too.
            let count = self.pipe.read(&mut self.buffer[have..]).unwrap_or(0);
            self.buffer.truncate(have + count);
            if count == 0 {
                return None;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(target_os = "linux")]
    type Owned = std::os::fd::OwnedFd;
    #[cfg(target_os = "windows")]
    type Owned = std::os::windows::io::OwnedHandle;

    fn pipe() -> (Lines, std::io::PipeWriter) {
        let (from, to) = std::io::pipe().unwrap();
        (Lines::new(Owned::from(from).into()), to)
    }

    const SHORT: Duration = Duration::from_millis(50);

    #[test]
    fn reads_lines_however_they_arrive() {
        let (mut lines, mut to) = pipe();
        let mut next = || lines.next(SHORT)?.ok().map(|line| line.to_vec());
        to.write_all(b"one\ntwo\nth").unwrap();
        assert_eq!(next().unwrap(), b"one");
        assert_eq!(next().unwrap(), b"two");
        to.write_all(b"ree\n").unwrap();
        assert_eq!(next().unwrap(), b"three");
    }

    #[test]
    fn takes_bytes_between_two_lines() {
        let (mut lines, mut to) = pipe();
        // More than fits in the pipe, and with ends of lines in it.
        let bytes: Vec<u8> = (0..300_000).map(|at| (at % 251) as u8).collect();
        let all = [b"one\n", &bytes[..], b"two\nthree\n"].concat();
        let writing = thread::spawn(move || {
            to.write_all(&all).unwrap();
            to
        });
        let patience = Duration::from_secs(5);
        let next = |lines: &mut Lines| lines.next(patience)?.ok().map(|line| line.to_vec());
        assert_eq!(next(&mut lines).unwrap(), b"one");
        assert!(lines.take(bytes.len(), patience).unwrap() == bytes);
        assert_eq!(next(&mut lines).unwrap(), b"two");
        assert_eq!(lines.take(2, patience).unwrap(), b"th");
        assert_eq!(next(&mut lines).unwrap(), b"ree");
        let mut to = writing.join().unwrap();
        to.write_all(b"half").unwrap();
        assert!(lines.take(5, SHORT).is_none());
    }

    #[test]
    fn gives_up_on_silence_and_on_half_a_line() {
        let (mut lines, mut to) = pipe();
        assert!(lines.next(SHORT).is_none());
        to.write_all(b"half").unwrap();
        assert!(lines.next(SHORT).is_none());
    }

    #[test]
    fn gives_up_when_the_pipe_closes() {
        let (mut lines, to) = pipe();
        drop(to);
        let start = Instant::now();
        assert!(lines.next(Duration::from_secs(5)).is_none());
        assert!(start.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn refuses_an_endless_line() {
        let (mut lines, mut to) = pipe();
        // Not every system takes all of it before we read.
        let writing = thread::spawn(move || to.write_all(&[b'a'; LONGEST_LINE + 1]));
        assert!(matches!(lines.next(Duration::from_secs(5)), Some(Err(TooLong))));
        writing.join().unwrap().unwrap();
    }
}
