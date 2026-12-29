//! One recording at a time, with a thread that writes it.

use std::{
    io::ErrorKind,
    path::Path,
    sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError},
    thread,
    time::{Duration, Instant},
};

use crate::{
    RATE,
    file::Recording,
    mixer::{Mixer, convert},
};

const WRITE_EVERY: Duration = Duration::from_millis(100);
/// How many times it writes before it makes sure that a power cut takes nothing of that.
const SAVE_EVERY: u32 = 100;

/// The clock goes on while a computer sleeps, and the writer looks at it every
/// [`WRITE_EVERY`]. A longer gap than this is left out of the file.
const LONGEST_GAP: Duration = Duration::from_secs(5);

/// How a recording is doing. The numbers are the same as `RecorderProblem` in Dart, from 2.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
#[repr(i32)]
pub enum Status {
    #[default]
    Off = 0,
    On = 1,
    DiskFull = 2,
    /// The folder is gone, or can't be written to.
    Failed = 3,
    AlreadyThere = 4,
}

impl Status {
    fn of(problem: &std::io::Error) -> Self {
        match problem.kind() {
            ErrorKind::StorageFull | ErrorKind::QuotaExceeded => Self::DiskFull,
            ErrorKind::AlreadyExists => Self::AlreadyThere,
            _ => Self::Failed,
        }
    }
}

#[derive(Default)]
struct State {
    status: Status,
    /// While there is one.
    started: Option<Instant>,
    /// When somebody last asked for the time.
    last_look: Option<Instant>,
    mixer: Mixer,
    /// The samples in the file.
    written: u64,
    is_stopping: bool,
    /// Whether the file was closed as it should be.
    is_closed: bool,
    /// Whether the thread still has the file.
    is_writing: bool,
}

impl State {
    /// Where the file is at the time `at`, in samples. The time asleep does not count.
    fn position(&mut self, at: Instant) -> u64 {
        let Some(started) = &mut self.started else { return 0 };
        let gap = self.last_look.map_or(Duration::ZERO, |last| at.duration_since(last));
        if gap > LONGEST_GAP {
            *started += gap;
        }
        self.last_look = Some(self.last_look.map_or(at, |last| last.max(at)));
        (at.duration_since(*started).as_micros() * u128::from(RATE) / 1_000_000) as u64
    }
}

#[derive(Default)]
struct Shared {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
pub struct Recorder(Arc<Shared>);

impl Shared {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl Recorder {
    /// Starts a new file. Nothing is in it until a source gets a volume.
    pub fn start(&self, path: &Path) -> Status {
        self.stop();
        let file = match Recording::create(path) {
            Ok(file) => file,
            Err(problem) => return Status::of(&problem),
        };
        *self.0.state() = State {
            status: Status::On,
            started: Some(Instant::now()),
            is_writing: true,
            ..State::default()
        };
        self.run(move |shared| write(shared, file))
    }

    /// Gives `work` a thread. Whatever happens to it, [`Self::stop`] does not wait forever.
    fn run(&self, work: impl FnOnce(&Shared) + Send + 'static) -> Status {
        let end = End(Arc::clone(&self.0));
        let thread = thread::Builder::new().spawn(move || {
            let end = end;
            work(&end.0);
        });
        // Without a thread, `end` is gone by now and has said so.
        if thread.is_ok() { Status::On } else { Status::Failed }
    }

    /// Closes the file. It is complete when this returns.
    pub fn stop(&self) {
        let mut state = self.0.state();
        state.is_stopping = true;
        self.0.changed.notify_all();
        while state.is_writing {
            state = self.0.changed.wait(state).unwrap_or_else(PoisonError::into_inner);
        }
        // Keeps the status, which may say why it ended before.
        state.started = None;
        if state.status == Status::On {
            state.status = Status::Off;
        }
    }

    pub fn set_volume(&self, source: u64, volume: f32) {
        let mut state = self.0.state();
        if state.status == Status::On {
            state.mixer.set_volume(source, volume);
        }
    }

    /// Any thread may hand over sound at any time.
    pub fn take(&self, source: u64, samples: &[i16], channels: usize, rate: u32) {
        let piece = convert(samples, channels, rate);
        let mut state = self.0.state();
        if state.status == Status::On && !state.is_stopping {
            let now = state.position(Instant::now());
            state.mixer.add(source, &piece, now);
        }
    }

    pub fn status(&self) -> (Status, u64) {
        let state = self.0.state();
        (state.status, state.written)
    }
}

/// Says that the thread has let go of the file, also when a fault ended it.
struct End(Arc<Shared>);

impl Drop for End {
    fn drop(&mut self) {
        let mut state = self.0.state();
        // One that ended as it should was stopped, or has said what the problem is.
        if state.status == Status::On && !state.is_closed {
            state.status = Status::Failed;
        }
        state.mixer = Mixer::default();
        state.is_writing = false;
        self.0.changed.notify_all();
    }
}

/// Runs until the recording is stopped, or nothing more can be written.
fn write(shared: &Shared, mut file: Recording) {
    let mut turns = 0;
    let problem = loop {
        let mut state = shared.state();
        if !state.is_stopping {
            state = shared
                .changed
                .wait_timeout_while(state, WRITE_EVERY, |state| !state.is_stopping)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
        let is_last = state.is_stopping;
        let now = state.position(Instant::now());
        let sound = state.mixer.take(now);
        drop(state);
        turns += 1;
        let done = file
            .write(&sound)
            .and_then(|()| if turns % SAVE_EVERY == 0 { file.save() } else { Ok(()) });
        shared.state().written = file.samples();
        match done {
            Err(problem) => break Some(problem),
            Ok(()) if is_last => break None,
            Ok(()) => {}
        }
    };
    let closed = file.close(problem.is_some());
    let mut state = shared.state();
    if let Some(problem) = problem.or(closed.err()) {
        state.status = Status::of(&problem);
    }
    state.is_closed = true;
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::file::tests::Place;

    #[test]
    fn records_what_comes_in_between_start_and_stop() {
        let place = Place::new("recorder");
        let recorder = Recorder::default();
        recorder.take(1, &[5; 480], 1, RATE);
        assert_eq!(recorder.start(&place.0), Status::On);
        recorder.set_volume(1, 1.0);
        for _ in 0..50 {
            recorder.take(1, &[1000; 480], 1, RATE);
            recorder.take(2, &[7000; 480], 1, RATE);
            thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(recorder.status().0, Status::On);
        assert!(recorder.status().1 > 0);
        recorder.stop();
        assert_eq!(recorder.status().0, Status::Off);
        let (sound, length) = place.read();
        assert_eq!(sound.len(), length);
        assert!((24000..48000).contains(&length), "{length}");
        assert!(sound.iter().filter(|s| **s == 1000).count() > 15000);
        assert!(sound.iter().all(|s| (0..=1000).contains(s)));

        // It does not go on by itself, and leaves the first file alone.
        recorder.take(1, &[5; 480], 1, RATE);
        assert_eq!(recorder.start(&place.0), Status::AlreadyThere);
        assert_eq!(recorder.status().0, Status::Off);
        assert_eq!(recorder.start(Path::new("/nowhere/at/all.flac")), Status::Failed);
        recorder.stop();
        assert_eq!(place.read().1, length);
    }

    #[test]
    fn leaves_out_the_time_that_the_computer_slept() {
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        let mut state = State { started: Some(start), ..State::default() };
        assert_eq!(state.position(at(100)), 4800);
        // A slow disk is no sleep.
        assert_eq!(state.position(at(4100)), 4100 * 48);
        let night = 8 * 60 * 60 * 1000;
        assert_eq!(state.position(at(4100 + night)), 4100 * 48);
        assert_eq!(state.position(at(4200 + night)), 4200 * 48);
        // Two threads can look in another order than they asked for the time.
        assert_eq!(state.position(at(4190 + night)), 4190 * 48);
        assert_eq!(state.position(at(4300 + night)), 4300 * 48);
    }

    #[test]
    fn a_fault_while_writing_ends_the_recording() {
        let place = Place::new("fault");
        let recorder = Recorder::default();
        *recorder.0.state() = State {
            status: Status::On,
            started: Some(Instant::now()),
            is_writing: true,
            ..State::default()
        };
        // Also while it has the lock.
        recorder.run(|shared| {
            let _state = shared.state();
            panic!("a fault that this test makes");
        });
        while recorder.0.state().is_writing {
            thread::sleep(Duration::from_millis(1));
        }
        assert_eq!(recorder.status().0, Status::Failed);
        recorder.stop();
        assert_eq!(recorder.status().0, Status::Failed);
        assert_eq!(recorder.start(&place.0), Status::On);
        recorder.stop();
        assert_eq!(recorder.status().0, Status::Off);
    }
}
