//! Whatever goes wrong, no dot of the picture that came in may come out.

use std::thread::sleep;
use std::time::Duration;

use blur::broken::{Broken, How};
use blur::effect::{Effect, Instead, Picture, Turn};
use blur::guard::{COVER, Change, Guard, Shown, cover};
use blur::model::Kind;
use tract_tflite::internal::{TractResult, bail};

const SIZE: (usize, usize) = (64, 36);
const LIMIT: Duration = Duration::from_millis(33);

/// Every part of it is a color that the cover doesn't have.
fn clear() -> Vec<u8> {
    vec![200; Picture::length(SIZE.0, SIZE.1)]
}

fn show<C: Change>(guard: &mut Guard<C>) -> (Shown, Vec<u8>) {
    let clear = clear();
    // As bad as it can start: with the clear picture in the place for the answer.
    let mut out = clear.clone();
    let picture = Picture::packed(SIZE.0, SIZE.1, &clear);
    let shown = guard.picture(&picture, Turn::None, Instead::Blur, &mut out);
    (shown, out)
}

fn covered() -> Vec<u8> {
    let mut all = clear();
    cover(SIZE.0, SIZE.1, &mut all);
    assert!(!all.contains(&200) && all.contains(&COVER[0]));
    all
}

fn broken(how: How, after: u32) -> Broken {
    Broken { effect: Effect::load(Kind::Wide).unwrap(), how, after }
}

/// Changes every dot to 1, after some time.
struct Fake(Duration);

impl Change for Fake {
    fn change(&mut self, _: &Picture, _: Turn, _: Instead, changed: &mut [u8]) -> TractResult<()> {
        sleep(self.0);
        changed.fill(1);
        Ok(())
    }
}

#[test]
fn covers_until_the_effect_runs() {
    let mut guard = Guard::new(LIMIT);
    for _ in 0..3 {
        assert_eq!(show(&mut guard), (Shown::NotYet, covered()));
    }
    guard.start(Ok(Fake(Duration::ZERO)));
    assert_eq!(show(&mut guard), (Shown::Person, vec![1; clear().len()]));
}

#[test]
fn covers_when_the_effect_does_not_load() {
    let mut guard: Guard<Fake> = Guard::new(LIMIT);
    guard.start((|| bail!("no model"))());
    assert_eq!(show(&mut guard), (Shown::Failed, covered()));
}

#[test]
fn covers_for_good_after_an_error_or_a_panic() {
    for how in [How::Error, How::Panic] {
        let mut guard = Guard::new(Duration::from_secs(9));
        guard.start(Ok(broken(how, 2)));
        for _ in 0..2 {
            let (shown, out) = show(&mut guard);
            assert_eq!(shown, Shown::Person, "{how:?}");
            assert_ne!(out, clear(), "{how:?}");
        }
        for _ in 0..3 {
            assert_eq!(show(&mut guard), (Shown::Failed, covered()), "{how:?}");
        }
        // Starting the same guard again changes nothing. The app has to make a new one.
        guard.start(Ok(broken(How::Not, 0)));
        assert_eq!(show(&mut guard), (Shown::Failed, covered()), "{how:?}");
    }
}

#[test]
fn covers_when_it_is_too_slow() {
    let mut guard = Guard::new(Duration::from_millis(2));
    guard.start(Ok(Fake(Duration::from_millis(4))));
    for _ in 0..29 {
        assert_eq!(show(&mut guard).0, Shown::Person);
    }
    for _ in 0..3 {
        assert_eq!(show(&mut guard), (Shown::TooSlow, covered()));
    }
}

#[test]
fn covers_a_picture_that_makes_no_sense() {
    let mut guard = Guard::new(LIMIT);
    guard.start(Ok(Effect::load(Kind::Wide).unwrap()));
    let clear = clear();
    let mut picture = Picture::packed(SIZE.0, SIZE.1, &clear);
    picture.planes[2].dots = &clear[..5];
    let mut out = clear.clone();
    let shown = guard.picture(&picture, Turn::None, Instead::Blur, &mut out);
    assert_eq!((shown, out), (Shown::Failed, covered()));
}
