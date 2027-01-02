//! The guard for two threads: the camera's, which brings the pictures, and the app's, which
//! chooses and looks how it goes. The app never waits for a picture.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::slice;
use std::sync::atomic::{AtomicU8, AtomicU32, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use tract_tflite::internal::{TractResult, format_err};

use crate::effect::{Instead, Picture, Plane, Turn, from_rgb};
use crate::guard::{Change, Guard, State, Time};

/// What the person wants behind them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Choice {
    AsItIs,
    Change(Instead),
}

impl From<u32> for Choice {
    /// 0 is the room as it is, 1 the blur, and 0x02RRGGBB a color.
    fn from(number: u32) -> Self {
        match number.to_be_bytes() {
            [0, 0, 0, 0] => Self::AsItIs,
            [2, color @ ..] => {
                let parts = from_rgb(color.map(|part| f32::from(part) / 255.0));
                Self::Change(Instead::Color(parts.map(|part| part.round() as u8)))
            }
            _ => Self::Change(Instead::Blur),
        }
    }
}

/// What came out for one picture.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum Out {
    Nothing = -1,
    Changed = 0,
    /// The person chose to show the picture that came in.
    AsItIs = 1,
}

type Load<C> = Box<dyn Fn() -> TractResult<C> + Send + Sync>;

pub struct Background<C> {
    load: Load<C>,
    choice: Mutex<Choice>,
    /// Only the camera's thread holds this for longer than a moment.
    guard: Mutex<Guard<C>>,
    start: Mutex<Start<C>>,
    state: AtomicU8,
    seen: AtomicU32,
}

struct Start<C> {
    was_asked: bool,
    is_loading: bool,
    /// What the guard doesn't know yet.
    restarts: bool,
    loaded: Option<TractResult<C>>,
}

/// Whatever a panic left behind is whole, because nothing here stops halfway.
fn lock<T>(one: &Mutex<T>) -> MutexGuard<'_, T> {
    one.lock().unwrap_or_else(PoisonError::into_inner)
}

impl<C: Change + Send + 'static> Background<C> {
    /// `load` runs on a thread of its own, once the effect is needed.
    pub fn new(
        choice: Choice,
        load: impl Fn() -> TractResult<C> + Send + Sync + 'static,
    ) -> Arc<Self> {
        let background = Arc::new(Self {
            load: Box::new(load),
            choice: Mutex::new(choice),
            guard: Mutex::new(Guard::new(Box::new(time))),
            start: Mutex::new(Start {
                was_asked: false,
                is_loading: false,
                restarts: false,
                loaded: None,
            }),
            state: AtomicU8::new(State::Starting as u8),
            seen: AtomicU32::new(0),
        });
        if choice != Choice::AsItIs {
            background.start();
        }
        background
    }

    /// Counts from the next picture on.
    pub fn choose(self: &Arc<Self>, choice: Choice) {
        *lock(&self.choice) = choice;
        if choice == Choice::AsItIs {
            return;
        }
        let was_asked = lock(&self.start).was_asked;
        if !was_asked || self.own_state() == State::Stopped {
            self.start();
        }
    }

    /// Starts the effect once more, after it has stopped or while it rests.
    pub fn again(self: &Arc<Self>) {
        if *lock(&self.choice) != Choice::AsItIs {
            self.start();
        }
    }

    fn start(self: &Arc<Self>) {
        let mut start = lock(&self.start);
        if start.is_loading {
            return;
        }
        start.was_asked = true;
        start.is_loading = true;
        start.restarts = true;
        start.loaded = None;
        drop(start);
        self.state.store(State::Starting as u8, Ordering::Relaxed);
        let background = Arc::clone(self);
        let thread = thread::Builder::new().name("background".into()).spawn(move || {
            let loaded = catch_unwind(AssertUnwindSafe(|| (background.load)()))
                .unwrap_or_else(|_| Err(format_err!("the effect can't be loaded")));
            background.finish(loaded);
        });
        if let Err(error) = thread {
            self.finish(Err(error.into()));
        }
    }

    fn finish(&self, loaded: TractResult<C>) {
        let mut start = lock(&self.start);
        start.is_loading = false;
        start.loaded = Some(loaded);
    }

    pub fn state(&self) -> State {
        if *lock(&self.choice) == Choice::AsItIs { State::Runs } else { self.own_state() }
    }

    fn own_state(&self) -> State {
        [State::Runs, State::Starting, State::TooSlow, State::Stopped]
            [usize::from(self.state.load(Ordering::Relaxed))]
    }

    /// How many pictures the camera has given, whatever became of them.
    pub fn seen(&self) -> u32 {
        self.seen.load(Ordering::Relaxed)
    }

    /// Writes what others may see to `out`, if it says [`Out::Changed`]. Otherwise nothing may
    /// use `out`.
    pub fn picture(&self, picture: &Picture, out: &mut [u8]) -> Out {
        self.seen.fetch_add(1, Ordering::Relaxed);
        let mut guard = lock(&self.guard);
        {
            let mut start = lock(&self.start);
            if std::mem::take(&mut start.restarts) {
                guard.restart();
            }
            if let Some(loaded) = start.loaded.take() {
                guard.start(loaded);
            }
        }
        let choice = *lock(&self.choice);
        let Choice::Change(instead) = choice else { return Out::AsItIs };
        step_back();
        let is_changed = guard.picture(picture, Turn::None, instead, out);
        if !lock(&self.start).restarts {
            self.state.store(guard.state() as u8, Ordering::Relaxed);
        }
        if is_changed { Out::Changed } else { Out::Nothing }
    }

    /// The same for a picture as WebRTC has it. Gives a number of [`Out`].
    ///
    /// # Safety
    ///
    /// Each of the three `parts` must have `stride` bytes for each of its lines, and `out` must
    /// have room for `length` bytes that nothing else uses.
    pub unsafe fn picture_at(
        &self,
        parts: *const Part,
        width: i32,
        height: i32,
        out: *mut u8,
        length: usize,
    ) -> i32 {
        let (Ok(width), Ok(height)) = (usize::try_from(width), usize::try_from(height)) else {
            return Out::Nothing as i32;
        };
        if length != Picture::length(width, height) || length == 0 {
            return Out::Nothing as i32;
        }
        // SAFETY: the caller promises three.
        let parts: [Part; 3] = unsafe { *parts.cast() };
        let sizes = Picture::sizes(width, height);
        let is_narrow = |(part, (width, _)): (&Part, (usize, usize))| {
            usize::try_from(part.stride).is_ok_and(|stride| stride < width) || part.stride < 0
        };
        if parts.iter().zip(sizes).any(is_narrow) {
            return Out::Nothing as i32;
        }
        let planes = std::array::from_fn(|at| {
            let (part, (width, height)) = (parts[at], sizes[at]);
            let stride = part.stride as usize;
            // SAFETY: the caller promises these lines. The last one may end with the picture.
            let dots = unsafe { slice::from_raw_parts(part.dots, stride * (height - 1) + width) };
            Plane { dots, stride }
        });
        // SAFETY: the caller promises these, too.
        let out = unsafe { slice::from_raw_parts_mut(out, length) };
        self.picture(&Picture { width, height, planes }, out) as i32
    }
}

/// One part of a picture, as WebRTC gives it.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Part {
    dots: *const u8,
    stride: i32,
}

fn time() -> Time {
    Time { now: Instant::now(), worked: worked() }
}

/// How long this thread has worked so far.
#[cfg(unix)]
fn worked() -> Duration {
    #[repr(C)]
    #[derive(Default)]
    struct Spec {
        seconds: i64,
        nanos: i64,
    }
    unsafe extern "C" {
        fn clock_gettime(clock: i32, time: *mut Spec) -> i32;
    }
    /// `CLOCK_THREAD_CPUTIME_ID` of Linux.
    const THIS_THREAD: i32 = 3;
    let mut time = Spec::default();
    // SAFETY: it only writes the two numbers.
    unsafe { clock_gettime(THIS_THREAD, &raw mut time) };
    Duration::new(time.seconds as u64, time.nanos as u32)
}

/// How long this thread has worked so far. Windows counts in steps of up to 16 ms, which the
/// average over many pictures evens out.
#[cfg(windows)]
fn worked() -> Duration {
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetCurrentThread() -> isize;
        fn GetThreadTimes(
            thread: isize,
            created: *mut u64,
            ended: *mut u64,
            system: *mut u64,
            own: *mut u64,
        ) -> i32;
    }
    let [mut created, mut ended, mut system, mut own] = [0; 4];
    // SAFETY: it only writes the four numbers, and the thread is always right.
    unsafe {
        GetThreadTimes(
            GetCurrentThread(),
            &raw mut created,
            &raw mut ended,
            &raw mut system,
            &raw mut own,
        )
    };
    Duration::from_nanos((system + own) * 100)
}

/// Lets everything else on the computer go first, from now on and for this thread only. A game
/// counts for more than the picture of a camera.
fn step_back() {
    use std::cell::Cell;
    thread_local!(static IS_DONE: Cell<bool> = const { Cell::new(false) });
    if IS_DONE.replace(true) {
        return;
    }
    #[cfg(unix)]
    {
        unsafe extern "C" {
            fn nice(step: i32) -> i32;
        }
        // SAFETY: it only takes a number, and on Linux it changes this thread alone.
        unsafe { nice(10) };
    }
    #[cfg(windows)]
    {
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetCurrentThread() -> isize;
            fn SetThreadPriority(thread: isize, priority: i32) -> i32;
        }
        // SAFETY: the first gives a name for this thread that is always right. -2 is "lowest".
        unsafe { SetThreadPriority(GetCurrentThread(), -2) };
    }
}
