//! Whatever goes wrong, no dot of the picture that came in may come out.

use std::cell::Cell;
use std::rc::Rc;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use background_effect::effect::{Effect, Instead, Picture, Turn};
use background_effect::guard::{Change, Guard, State, Time};
use background_effect::model::Kind;
use tract_tflite::internal::{TractResult, bail};

const SIZE: (usize, usize) = (64, 36);
/// What one picture of a usual camera takes.
const EACH: Duration = Duration::from_millis(33);
const SLOW: Duration = Duration::from_millis(40);

fn clear() -> Vec<u8> {
    vec![200; Picture::length(SIZE.0, SIZE.1)]
}

/// A clock that only the tests move.
#[derive(Clone)]
struct Clock(Arc<Mutex<Time>>);

impl Clock {
    fn new() -> Self {
        Self(Arc::new(Mutex::new(Time { now: Instant::now(), worked: Duration::ZERO })))
    }

    fn time(&self) -> Time {
        *self.0.lock().unwrap()
    }

    fn now(&self) -> Instant {
        self.time().now
    }

    fn wait(&self, time: Duration) {
        self.0.lock().unwrap().now += time;
    }

    fn work(&self, time: Duration) {
        self.wait(time);
        self.0.lock().unwrap().worked += time;
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Breaks {
    Never,
    Error,
    Panic,
}

/// Changes every dot to 1, after some time.
struct Fake {
    clock: Clock,
    takes: Rc<Cell<Duration>>,
    waits: Rc<Cell<Duration>>,
    breaks: Rc<Cell<Breaks>>,
    ran: Rc<Cell<u32>>,
}

impl Change for Fake {
    fn change(
        &mut self,
        picture: &Picture,
        _: Turn,
        _: Instead,
        changed: &mut [u8],
    ) -> TractResult<()> {
        self.ran.set(self.ran.get() + 1);
        self.clock.work(self.takes.get());
        self.clock.wait(self.waits.get());
        changed.fill(picture.planes[0].dots[0]);
        match self.breaks.get() {
            Breaks::Never => changed.fill(1),
            Breaks::Error => bail!("broken on purpose"),
            Breaks::Panic => panic!("broken on purpose"),
        }
        Ok(())
    }
}

/// A guard with a camera in front of it.
struct Call {
    guard: Guard<Fake>,
    clock: Clock,
    takes: Rc<Cell<Duration>>,
    waits: Rc<Cell<Duration>>,
    breaks: Rc<Cell<Breaks>>,
    ran: Rc<Cell<u32>>,
}

impl Call {
    fn new(takes: u64) -> Self {
        let clock = Clock::new();
        let now = clock.clone();
        Self {
            guard: Guard::new(Box::new(move || now.time())),
            clock,
            takes: Rc::new(Cell::new(Duration::from_millis(takes))),
            waits: Rc::default(),
            breaks: Rc::new(Cell::new(Breaks::Never)),
            ran: Rc::default(),
        }
    }

    fn started(takes: u64) -> Self {
        let mut call = Self::new(takes);
        call.start();
        call
    }

    fn start(&mut self) {
        self.guard.start(Ok(Fake {
            clock: self.clock.clone(),
            takes: self.takes.clone(),
            waits: self.waits.clone(),
            breaks: self.breaks.clone(),
            ran: self.ran.clone(),
        }));
    }

    /// The next picture of the camera. Says whether one came out.
    fn picture(&mut self) -> bool {
        let clear = clear();
        // As bad as it can start: with the clear picture in the place for the answer.
        let mut out = clear.clone();
        let picture = Picture::packed(SIZE.0, SIZE.1, &clear);
        let before = self.clock.now();
        let is_changed = self.guard.picture(&picture, Turn::None, Instead::Blur, &mut out);
        // A camera doesn't wait, and a picture that took long is not the reason for another.
        let used = self.clock.now() - before;
        self.clock.wait(EACH.saturating_sub(used));
        if is_changed {
            assert_eq!(out, vec![1; clear.len()]);
        }
        is_changed
    }

    /// How many of the pictures of this time came out.
    fn watch(&mut self, seconds: u64) -> usize {
        let end = self.clock.now() + Duration::from_secs(seconds);
        let mut shown = 0;
        while self.clock.now() < end {
            shown += usize::from(self.picture());
        }
        shown
    }
}

#[test]
fn gives_nothing_until_the_effect_runs() {
    let mut call = Call::new(5);
    assert_eq!(call.watch(3), 0);
    assert_eq!(call.guard.state(), State::Starting);
    call.start();
    assert!(call.picture());
    assert_eq!(call.guard.state(), State::Runs);
}

#[test]
fn gives_nothing_when_the_effect_does_not_load() {
    let mut call = Call::new(5);
    call.guard.start((|| bail!("no model"))());
    assert_eq!(call.watch(600), 0);
    assert_eq!(call.guard.state(), State::Stopped);
}

#[test]
fn gives_nothing_after_an_error_or_a_panic_until_it_is_started_again() {
    for breaks in [Breaks::Error, Breaks::Panic] {
        let mut call = Call::started(5);
        assert!(call.watch(1) > 25);
        call.breaks.set(breaks);
        assert!(!call.picture());
        // It doesn't try by itself, even if it would work.
        call.breaks.set(Breaks::Never);
        assert_eq!(call.watch(600), 0);
        assert_eq!(call.guard.state(), State::Stopped);
        call.guard.restart();
        assert_eq!(call.watch(1), 0);
        assert_eq!(call.guard.state(), State::Starting);
        call.start();
        assert!(call.picture());
    }
}

#[test]
fn rests_when_it_is_too_slow_and_comes_back_by_itself() {
    let mut call = Call::started(5);
    call.watch(5);
    call.takes.set(SLOW);
    call.watch(5);
    assert_eq!(call.guard.state(), State::TooSlow);
    // The rest costs nothing.
    let before = call.ran.get();
    assert_eq!(call.watch(5), 0);
    assert_eq!(call.ran.get(), before);
    call.takes.set(Duration::from_millis(5));
    assert!(call.watch(10) > 60);
    assert_eq!(call.guard.state(), State::Runs);
}

#[test]
fn shows_nothing_while_it_tries_again() {
    let mut call = Call::started(5);
    call.takes.set(SLOW);
    call.watch(3);
    assert_eq!(call.guard.state(), State::TooSlow);
    let before = call.ran.get();
    // It rests for about 10 seconds, tries, and then rests twice as long.
    assert_eq!(call.watch(12), 0);
    let tried = call.ran.get();
    assert!((25..60).contains(&(tried - before)), "{}", tried - before);
    assert_eq!(call.watch(15), 0);
    assert_eq!(call.ran.get(), tried);
    assert_eq!(call.guard.state(), State::TooSlow);
}

#[test]
fn gives_up_the_third_time() {
    let mut call = Call::started(40);
    call.watch(60);
    assert_eq!(call.guard.state(), State::Stopped);
    call.takes.set(Duration::from_millis(5));
    assert_eq!(call.watch(600), 0);
    // Also when the computer was fast enough in between.
    let mut call = Call::started(5);
    for _ in 0..3 {
        call.takes.set(SLOW);
        call.watch(5);
        call.takes.set(Duration::from_millis(5));
        call.watch(60);
    }
    assert_eq!(call.guard.state(), State::Stopped);
}

#[test]
fn forgets_old_trouble_after_some_good_minutes() {
    let mut call = Call::started(5);
    for _ in 0..5 {
        call.takes.set(SLOW);
        call.watch(5);
        assert_eq!(call.guard.state(), State::TooSlow);
        call.takes.set(Duration::from_millis(5));
        call.watch(330);
        assert_eq!(call.guard.state(), State::Runs);
    }
}

#[test]
fn one_slow_picture_changes_nothing() {
    let mut call = Call::started(5);
    call.watch(3);
    call.takes.set(Duration::from_millis(300));
    assert!(call.picture());
    call.takes.set(Duration::from_millis(5));
    assert!(call.watch(1) >= 30);
}

#[test]
fn shows_every_second_picture_while_the_computer_is_busy() {
    let busy: [fn(&Call); 2] = [
        |call| call.takes.set(Duration::from_millis(22)),
        // Other programs have the processor for some of the time.
        |call| call.waits.set(Duration::from_millis(3)),
    ];
    for busy in busy {
        let mut call = Call::started(9);
        let all = call.watch(10);
        assert!((295..=305).contains(&all), "{all}");
        busy(&call);
        call.watch(5);
        let half = call.watch(10);
        assert!((148..=153).contains(&half), "{half}");
        assert_eq!(call.guard.state(), State::Runs);
        // And all of them again, some seconds after it has calmed down.
        call.takes.set(Duration::from_millis(9));
        call.waits.set(Duration::ZERO);
        call.watch(12);
        assert!(call.watch(10) >= 295);
    }
}

#[test]
fn leaves_a_camera_with_few_pictures_alone() {
    let mut call = Call::started(25);
    call.watch(5);
    let mut shown = 0;
    for _ in 0..30 {
        call.clock.wait(Duration::from_millis(34));
        shown += usize::from(call.picture());
    }
    assert_eq!(shown, 30);
}

#[test]
fn gives_nothing_for_a_picture_that_makes_no_sense() {
    let clock = Clock::new();
    let mut guard = Guard::new(Box::new(move || clock.time()));
    guard.start(Ok(Effect::load(Kind::Wide).unwrap()));
    let clear = clear();
    let mut picture = Picture::packed(SIZE.0, SIZE.1, &clear);
    picture.planes[2].dots = &clear[..5];
    let mut out = clear.clone();
    assert!(!guard.picture(&picture, Turn::None, Instead::Blur, &mut out));
    assert_eq!(guard.state(), State::Stopped);
}
