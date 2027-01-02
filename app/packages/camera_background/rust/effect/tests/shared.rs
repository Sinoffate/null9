//! The guard as the app uses it: from two threads, and with an effect that loads by itself.

use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::thread::sleep;
use std::time::{Duration, Instant};

use background_effect::effect::{Instead, Picture, Turn};
use background_effect::guard::{Change, State};
use background_effect::shared::{Background, Choice, Out};
use tract_tflite::internal::{TractResult, bail};

const SIZE: (usize, usize) = (64, 36);

/// Changes every dot to the first part of the color, or to 1.
struct Fake;

impl Change for Fake {
    fn change(
        &mut self,
        _: &Picture,
        _: Turn,
        instead: Instead,
        changed: &mut [u8],
    ) -> TractResult<()> {
        changed.fill(match instead {
            Instead::Blur => 1,
            Instead::Color([bright, ..]) => bright,
        });
        Ok(())
    }
}

fn load() -> TractResult<Fake> {
    sleep(Duration::from_millis(50));
    Ok(Fake)
}

fn show<C: Change + Send + 'static>(background: &Background<C>) -> (Out, u8) {
    let clear = vec![200; Picture::length(SIZE.0, SIZE.1)];
    let mut out = clear.clone();
    let shown = background.picture(&Picture::packed(SIZE.0, SIZE.1, &clear), &mut out);
    (shown, out[0])
}

/// Gives pictures until one of them comes out.
fn until_shown<C: Change + Send + 'static>(background: &Background<C>) -> u8 {
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(10) {
        match show(background) {
            (Out::Changed, dot) => return dot,
            (Out::AsItIs, _) => panic!("a clear picture"),
            (Out::Nothing, _) => sleep(Duration::from_millis(5)),
        }
    }
    panic!("nothing in 10 seconds");
}

#[test]
fn reads_what_the_app_chose() {
    assert_eq!(Choice::from(0), Choice::AsItIs);
    assert_eq!(Choice::from(1), Choice::Change(Instead::Blur));
    assert_eq!(Choice::from(0x0200_0000), Choice::Change(Instead::Color([16, 128, 128])));
    assert_eq!(Choice::from(0x02ff_ffff), Choice::Change(Instead::Color([235, 128, 128])));
    // Whatever else comes, it is no clear picture.
    assert_eq!(Choice::from(0x0300_0000), Choice::Change(Instead::Blur));
}

#[test]
fn leaves_the_picture_alone_only_when_that_was_chosen() {
    let background = Background::new(Choice::AsItIs, load);
    assert_eq!(show(&background), (Out::AsItIs, 200));
    assert_eq!(background.state(), State::Runs);

    background.choose(Choice::Change(Instead::Blur));
    assert_eq!(background.state(), State::Starting);
    assert_eq!(show(&background).0, Out::Nothing);
    assert_eq!(until_shown(&background), 1);
    assert_eq!(background.state(), State::Runs);

    // It is loaded by now.
    background.choose(Choice::from(0x02ff_ffff));
    assert_eq!(show(&background), (Out::Changed, 235));
    background.choose(Choice::AsItIs);
    assert_eq!(show(&background), (Out::AsItIs, 200));
    background.choose(Choice::Change(Instead::Blur));
    assert_eq!(show(&background), (Out::Changed, 1));
}

#[test]
fn counts_every_picture_of_the_camera() {
    let background = Background::new(Choice::Change(Instead::Blur), || -> TractResult<Fake> {
        bail!("no model")
    });
    for _ in 0..7 {
        show(&background);
    }
    assert_eq!(background.seen(), 7);
}

#[test]
fn starts_again_only_when_asked() {
    static LOADED: AtomicU32 = AtomicU32::new(0);
    let background = Background::new(Choice::Change(Instead::Blur), || {
        if LOADED.fetch_add(1, Ordering::Relaxed) == 0 { bail!("no model") } else { Ok(Fake) }
    });
    let start = Instant::now();
    while background.state() != State::Stopped {
        assert!(start.elapsed() < Duration::from_secs(10));
        assert_eq!(show(&background).0, Out::Nothing);
        sleep(Duration::from_millis(5));
    }
    sleep(Duration::from_millis(50));
    assert_eq!(show(&background).0, Out::Nothing);
    assert_eq!(LOADED.load(Ordering::Relaxed), 1);
    background.again();
    assert_eq!(background.state(), State::Starting);
    assert_eq!(until_shown(&background), 1);
}

#[test]
fn another_choice_starts_it_again_too() {
    static LOADED: AtomicU32 = AtomicU32::new(0);
    let background = Background::new(Choice::Change(Instead::Blur), || {
        if LOADED.fetch_add(1, Ordering::Relaxed) == 0 { bail!("no model") } else { Ok(Fake) }
    });
    while background.state() != State::Stopped {
        show(&background);
        sleep(Duration::from_millis(5));
    }
    background.choose(Choice::from(0x0200_0000));
    assert_eq!(until_shown(&background), 16);
}

#[test]
fn may_go_away_while_it_loads() {
    let background = Background::new(Choice::Change(Instead::Blur), load);
    let weak = Arc::downgrade(&background);
    drop(background);
    sleep(Duration::from_millis(300));
    assert!(weak.upgrade().is_none());
}
