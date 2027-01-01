use std::mem;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering::SeqCst};
use std::sync::{Mutex, MutexGuard, PoisonError};

use crate::voice::{Effect, Voice};

/// 10 ms at each rate that WebRTC uses for a voice.
const PIECES: [usize; 3] = [160, 320, 480];
const LONGEST_PIECE: usize = 480;
/// A new effect hears the voice for this long before anyone hears the effect, because it has to
/// know what came before. The next piece fades over.
const PIECES_BEFORE: u32 = 4;
/// A second.
const MOST_MISFITS: u32 = 100;
const TEST_SECONDS: usize = 5;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Status {
    Off = 0,
    /// Nobody hears it yet. It stays like this until sound comes in.
    Starting = 1,
    On = 2,
    /// Only silence comes out until the next choice.
    Failed = 3,
}

/// The app says what it wants, and the sound thread does it. Neither waits for the other.
///
/// While an effect is wanted, the person's own voice never comes out once the effect was heard,
/// whatever goes wrong: silence takes its place.
pub struct Engine {
    /// The choice, and how many there were before it, see [`pack`].
    wanted: AtomicU64,
    /// The last choice that failed, and the last one that is heard.
    failed: AtomicU64,
    heard: AtomicU64,
    tests: AtomicBool,
    work: Mutex<Work>,
}

struct Work {
    choice: u64,
    now: Source,
    /// What is still heard while `now` gets ready.
    before: Option<Source>,
    /// Pieces since the choice.
    pieces: u32,
    length: usize,
    misfits: u32,
    test: Vec<i16>,
}

enum Source {
    Own,
    Silence,
    Changed(Voice),
}

impl Source {
    fn change(&mut self, sound: &mut [f32]) {
        match self {
            Self::Own => {}
            Self::Silence => sound.fill(0.0),
            Self::Changed(voice) => voice.change(sound),
        }
    }
}

impl Engine {
    pub const fn new() -> Self {
        Self {
            wanted: AtomicU64::new(0),
            failed: AtomicU64::new(u64::MAX),
            heard: AtomicU64::new(0),
            tests: AtomicBool::new(false),
            work: Mutex::new(Work {
                choice: 0,
                now: Source::Own,
                before: None,
                pieces: 0,
                length: LONGEST_PIECE,
                misfits: 0,
                test: Vec::new(),
            }),
        }
    }

    pub fn choose(&self, effect: Option<Effect>) {
        let last = self.wanted.load(SeqCst);
        self.wanted.store(pack((last >> 16) + 1, effect), SeqCst);
    }

    pub fn status(&self) -> Status {
        let wanted = self.wanted.load(SeqCst);
        if effect_in(wanted).is_none() {
            Status::Off
        } else if self.failed.load(SeqCst) == wanted {
            Status::Failed
        } else if self.heard.load(SeqCst) == wanted {
            Status::On
        } else {
            Status::Starting
        }
    }

    pub fn start_test(&self) {
        // First, so that not one more piece gets out.
        self.tests.store(true, SeqCst);
        // Here, because the sound thread should not ask for so much memory.
        let test = Vec::with_capacity(TEST_SECONDS * LONGEST_PIECE * 100);
        let old = mem::replace(&mut self.lock().test, test);
        drop(old);
    }

    pub fn tested(&self) -> (usize, usize) {
        let work = self.lock();
        (work.test.len(), work.length * 100)
    }

    pub fn end_test(&self, sound: &mut [i16]) -> usize {
        let mut test = mem::take(&mut self.lock().test);
        self.tests.store(false, SeqCst);
        let length = test.len().min(sound.len());
        sound[..length].copy_from_slice(&test[..length]);
        test.fill(0);
        length
    }

    pub fn process(&self, sound: &mut [f32]) {
        let tests = self.tests.load(SeqCst);
        let wanted = self.wanted.load(SeqCst);
        let effect = effect_in(wanted);
        // Only for a moment, while a test starts or ends.
        let is_done = match self.work.try_lock() {
            Ok(mut work) => self.work_on(&mut work, sound, wanted, tests),
            Err(_) => false,
        };
        // Here, so that nothing that goes wrong above lets a sound through.
        if tests || (effect.is_some() && !is_done) {
            sound.fill(0.0);
        }
    }

    /// Returns false if `sound` still holds the person's own voice against their will.
    fn work_on(&self, work: &mut Work, sound: &mut [f32], wanted: u64, tests: bool) -> bool {
        let effect = effect_in(wanted);
        if self.failed.load(SeqCst) == wanted {
            return false;
        }
        if !PIECES.contains(&sound.len()) {
            work.misfits += 1;
            if work.misfits >= MOST_MISFITS && effect.is_some() {
                self.fail(work, wanted);
            }
            return false;
        }
        work.misfits = 0;
        // A panic must not reach WebRTC, which is not written in Rust.
        let result = catch_unwind(AssertUnwindSafe(|| work.change(sound, wanted)));
        let is_fine = matches!(result, Ok(true));
        if !is_fine {
            self.fail(work, wanted);
            return false;
        }
        if work.before.is_none() {
            self.heard.store(wanted, SeqCst);
            // Only once the new effect is all there is to hear.
            let most = (TEST_SECONDS * sound.len() * 100).min(work.test.capacity());
            if tests && work.test.len() + sound.len() <= most {
                work.test.extend(sound.iter().map(|x| *x as i16));
            }
        }
        true
    }

    fn fail(&self, work: &mut Work, wanted: u64) {
        work.choice = wanted;
        work.before = None;
        // Someone who turned an effect off gets their own voice back in any case.
        let turned_off = effect_in(wanted).is_none();
        work.now = if turned_off { Source::Own } else { Source::Silence };
        if !turned_off {
            self.failed.store(wanted, SeqCst);
        }
    }

    fn lock(&self) -> MutexGuard<'_, Work> {
        self.work.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl Work {
    /// Returns false if nonsense came out, and leaves `sound` as it was then.
    fn change(&mut self, sound: &mut [f32], wanted: u64) -> bool {
        let length = sound.len();
        if length != self.length {
            // Every filter is made for one rate. A new rate means another microphone, so
            // there is nothing to go on from.
            self.length = length;
            self.test.clear();
            self.choice = wanted;
            self.now = source(wanted, length);
            self.before = None;
        } else if wanted != self.choice {
            self.choice = wanted;
            let last = mem::replace(&mut self.now, source(wanted, length));
            // If the last one wasn't heard yet, the one before it still is.
            self.before.get_or_insert(last);
            self.pieces = 0;
        }

        let mut new = [0.0; LONGEST_PIECE];
        let new = &mut new[..length];
        new.copy_from_slice(sound);
        self.now.change(new);
        if let Some(before) = &mut self.before {
            let mut old = [0.0; LONGEST_PIECE];
            let old = &mut old[..length];
            old.copy_from_slice(sound);
            before.change(old);
            let fades = self.pieces == PIECES_BEFORE;
            for (i, (new, old)) in new.iter_mut().zip(old).enumerate() {
                let part = if fades { (i + 1) as f32 / length as f32 } else { 0.0 };
                *new = *new * part + *old * (1.0 - part);
            }
            self.pieces += 1;
            if fades {
                self.before = None;
            }
        }
        if new.iter().any(|x| !x.is_finite()) {
            return false;
        }
        sound.copy_from_slice(new);
        true
    }
}

fn source(wanted: u64, length: usize) -> Source {
    match effect_in(wanted) {
        Some(effect) => Source::Changed(Voice::new(effect, length * 100)),
        None => Source::Own,
    }
}

pub fn effect_from(kind: i32, half_steps: i32) -> Option<Effect> {
    match kind {
        1 => Some(Effect::Pitch(half_steps.clamp(-12, 12) as f32)),
        2 => Some(Effect::Radio),
        3 => Some(Effect::HumRobot),
        4 => Some(Effect::BuzzRobot),
        _ => None,
    }
}

/// The number of the choice, then 8 bits for the kind and 8 for the half steps.
fn pack(number: u64, effect: Option<Effect>) -> u64 {
    let (kind, half_steps) = match effect {
        None => (0, 0),
        Some(Effect::Pitch(half_steps)) => (1, half_steps as i8),
        Some(Effect::Radio) => (2, 0),
        Some(Effect::HumRobot) => (3, 0),
        Some(Effect::BuzzRobot) => (4, 0),
    };
    number << 16 | kind << 8 | u64::from(half_steps as u8)
}

fn effect_in(wanted: u64) -> Option<Effect> {
    effect_from((wanted >> 8 & 0xff) as i32, i32::from(wanted as u8 as i8))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL: [Option<Effect>; 5] = [
        None,
        Some(Effect::Pitch(-7.0)),
        Some(Effect::Radio),
        Some(Effect::HumRobot),
        Some(Effect::BuzzRobot),
    ];

    /// A steady tone, so that a jump in it is a click.
    struct Tone(usize);

    impl Tone {
        fn piece(&mut self, length: usize) -> Vec<f32> {
            (0..length)
                .map(|_| {
                    self.0 += 1;
                    let turn = self.0 as f32 * 200.0 / (length * 100) as f32;
                    8000.0 * (turn.fract() * std::f32::consts::TAU).sin()
                })
                .collect()
        }

        fn through(&mut self, engine: &Engine, pieces: usize) -> Vec<f32> {
            (0..pieces).flat_map(|_| self.once(engine, LONGEST_PIECE)).collect()
        }

        fn once(&mut self, engine: &Engine, length: usize) -> Vec<f32> {
            let mut piece = self.piece(length);
            engine.process(&mut piece);
            piece
        }
    }

    fn loudest(sound: &[f32]) -> f32 {
        sound.iter().fold(0.0, |most, x| x.abs().max(most))
    }

    fn largest_step(sound: &[f32]) -> f32 {
        sound.windows(2).fold(0.0, |most, pair| (pair[1] - pair[0]).abs().max(most))
    }

    fn silent(sound: &[f32]) -> bool {
        sound.iter().all(|x| *x == 0.0)
    }

    #[test]
    fn leaves_everything_alone_without_an_effect() {
        let engine = Engine::new();
        assert_eq!(engine.status(), Status::Off);
        for length in [160, 480, 441, 7] {
            let sound = Tone(0).piece(length);
            assert_eq!(Tone(0).once(&engine, length), sound);
        }
    }

    #[test]
    fn keeps_every_choice_in_one_number() {
        for effect in ALL {
            assert_eq!(effect_in(pack(70_000, effect)), effect);
        }
        for half_steps in -12..=12 {
            let effect = effect_from(1, half_steps);
            assert_eq!(effect, Some(Effect::Pitch(half_steps as f32)));
            assert_eq!(effect_in(pack(1, effect)), effect);
        }
        assert_eq!(effect_from(1, 100), Some(Effect::Pitch(12.0)));
        assert_eq!(effect_from(9, 0), None);
    }

    #[test]
    fn changes_between_effects_without_a_click() {
        for from in ALL {
            for to in ALL {
                let engine = Engine::new();
                let mut tone = Tone(0);
                engine.choose(from);
                let mut all = tone.through(&engine, 30);
                let before = largest_step(&all[20 * LONGEST_PIECE..]);
                engine.choose(to);
                all.extend(tone.through(&engine, 30));
                let after = largest_step(&all[40 * LONGEST_PIECE..]);
                let between = largest_step(&all[20 * LONGEST_PIECE..]);
                let most = before.max(after) * 1.3 + 100.0;
                assert!(between < most, "{from:?} to {to:?}: {between}, not {most}");
            }
        }
    }

    #[test]
    fn is_on_after_50_ms_and_off_again() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.choose(Some(Effect::HumRobot));
        assert_eq!(engine.status(), Status::Starting);
        tone.through(&engine, 4);
        assert_eq!(engine.status(), Status::Starting);
        tone.through(&engine, 1);
        assert_eq!(engine.status(), Status::On);
        engine.choose(None);
        assert_eq!(engine.status(), Status::Off);
        tone.through(&engine, 5);
        let mut same = Tone(tone.0);
        assert_eq!(tone.through(&engine, 1), same.piece(LONGEST_PIECE));
    }

    #[test]
    fn many_choices_at_once_end_with_the_last() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        for effect in ALL.iter().cycle().take(23) {
            engine.choose(*effect);
            tone.through(&engine, 2);
        }
        engine.choose(Some(Effect::Radio));
        let sound = tone.through(&engine, 30);
        assert_eq!(engine.status(), Status::On);
        assert!(loudest(&sound[25 * LONGEST_PIECE..]) < 3000.0, "a radio drops a low tone");
    }

    #[test]
    fn a_failed_effect_is_silent_until_the_next_choice() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.choose(Some(Effect::HumRobot));
        tone.through(&engine, 10);
        engine.fail(&mut engine.lock(), engine.wanted.load(SeqCst));
        assert_eq!(engine.status(), Status::Failed);
        assert!(silent(&tone.through(&engine, 200)));
        assert!(silent(&tone.once(&engine, 160)), "also with another microphone");
        engine.choose(Some(Effect::HumRobot));
        let sound = tone.through(&engine, 10);
        assert!(silent(&sound[..4 * LONGEST_PIECE]), "not the own voice in between");
        assert!(loudest(&sound) > 1000.0);
        assert_eq!(engine.status(), Status::On);
        engine.fail(&mut engine.lock(), engine.wanted.load(SeqCst));
        engine.choose(None);
        assert!(loudest(&tone.through(&engine, 10)) > 7000.0);
    }

    #[test]
    fn an_unknown_rate_is_silent_and_then_a_failure() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.choose(Some(Effect::Radio));
        for _ in 0..99 {
            assert!(silent(&tone.once(&engine, 441)));
        }
        assert_eq!(engine.status(), Status::Starting);
        tone.once(&engine, 441);
        assert_eq!(engine.status(), Status::Failed);
    }

    #[test]
    fn another_microphone_never_lets_the_own_voice_through() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.choose(Some(Effect::Pitch(12.0)));
        tone.through(&engine, 10);
        for length in [160, 320, 480] {
            let own = Tone(tone.0).piece(length);
            assert_ne!(tone.once(&engine, length), own);
            assert_eq!(engine.status(), Status::On);
        }
    }

    #[test]
    fn is_silent_while_something_else_holds_the_lock() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.choose(Some(Effect::Radio));
        let work = engine.lock();
        assert!(silent(&tone.through(&engine, 1)));
        drop(work);
        engine.choose(None);
        let work = engine.lock();
        assert!(!silent(&tone.through(&engine, 1)), "nothing to hide");
        drop(work);
    }

    #[test]
    fn a_test_keeps_five_seconds_and_lets_nothing_out() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.choose(Some(Effect::HumRobot));
        engine.start_test();
        assert!(silent(&tone.through(&engine, 700)));
        assert_eq!(engine.tested(), (5 * 48000, 48000));
        let mut kept = vec![0; 6 * 48000];
        assert_eq!(engine.end_test(&mut kept), 5 * 48000);
        assert!(kept[..480].iter().any(|x| x.abs() > 1000), "from the first piece on");
        assert_eq!(engine.tested().0, 0);
        assert!(loudest(&tone.through(&engine, 1)) > 1000.0, "goes on after it");
    }

    #[test]
    fn a_test_is_silent_whatever_goes_wrong() {
        for effect in [None, Some(Effect::Radio)] {
            let engine = Engine::new();
            let mut tone = Tone(0);
            engine.choose(effect);
            engine.start_test();
            assert!(silent(&tone.once(&engine, 441)));
            let work = engine.lock();
            assert!(silent(&tone.through(&engine, 1)));
            drop(work);
            engine.fail(&mut engine.lock(), engine.wanted.load(SeqCst));
            assert!(silent(&tone.through(&engine, 1)));
            assert_eq!(engine.end_test(&mut []), 0);
        }
    }

    #[test]
    fn a_test_without_an_effect_keeps_the_own_voice() {
        let engine = Engine::new();
        let mut tone = Tone(0);
        engine.start_test();
        for _ in 0..600 {
            assert!(silent(&tone.once(&engine, 160)));
        }
        assert_eq!(engine.tested(), (5 * 16000, 16000));
        engine.end_test(&mut []);
    }
}
