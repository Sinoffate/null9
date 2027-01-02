//! Lifts a soft voice, for people who talk softly because others sleep. It works after noise
//! was taken out, only on an open microphone, and keeps no sound.

use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU32, Ordering::SeqCst};
use std::sync::{Mutex, PoisonError};

const FULL_SCALE: f32 = 32768.0;
/// How loud a normal voice leaves WebRTC while it talks, in dB.
const NORMAL: f32 = -17.0;
/// The most that a voice is lifted by, in dB. More would bring up every quiet room too.
const MOST: f32 = 26.0;
/// The lift before the first words, in dB.
const FIRST: f32 = 12.0;
/// Nothing is lifted above this, in dB, and what is louder already stays as it is.
const TOP: f32 = -4.0;
/// How far a voice stands out of the room, in dB.
const STANDS_OUT: f32 = 12.0;
/// Quieter than this there is nothing to hear, in dB.
const SILENT: f32 = -65.0;
/// A whole lift takes three seconds, so that a breath is not lifted like a word.
const UP_PER_PIECE: f32 = 0.08;
/// After a loud moment, the lift is back within half a second.
const BACK_PER_PIECE: f32 = 0.5;
/// How loud the room may be after lifting, in dB, before others notice it. A little less
/// before it counts as quiet again, so that it does not go back and forth.
const LOUD_ROOM: f32 = -48.0;
const QUIET_ROOM: f32 = -52.0;
/// The quietest moment of this many seconds is the room alone.
const SECONDS: usize = 3;
const SECOND: u32 = 100;
/// How many pieces a lift still counts after it is over, because whoever measures the sound
/// hears it a little later.
const LATER: u32 = 10;
/// The lift changes over this part of a piece, so that it makes no click.
const SLOPE: usize = 10;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Status {
    Off = 0,
    On = 1,
    /// Something went wrong, so the voice passes as it is.
    Failed = 2,
}

struct Work {
    /// What the voice needs, in dB.
    lift: f32,
    /// What it gets now, which is less in a loud moment, in dB.
    now: f32,
    /// The same as a factor, at the end of the last piece.
    last: f32,
    /// How loud the person talks, in dB.
    talks: f32,
    /// The quietest moment of each of the last seconds, in dB, the newest first.
    rooms: [f32; SECONDS],
    pieces: u32,
    was_open: bool,
    /// For how many pieces the most of [`Night::most_lately`] is known.
    since_most: u32,
}

impl Work {
    const NEW: Self = Self {
        lift: FIRST,
        now: FIRST,
        last: 1.0,
        talks: NORMAL - FIRST,
        rooms: [f32::INFINITY; SECONDS],
        pieces: 0,
        was_open: false,
        since_most: 0,
    };

    /// Null before there was a second to listen to.
    fn room(&self) -> Option<f32> {
        let known = self.pieces >= SECOND || self.rooms[1].is_finite();
        known.then(|| self.rooms.iter().copied().fold(f32::INFINITY, f32::min))
    }

    /// Notices how loud the person talks, and how loud the room is without them.
    fn notice(&mut self, loudness: f32) {
        if self.pieces == SECOND {
            self.rooms.rotate_right(1);
            self.rooms[0] = f32::INFINITY;
            self.pieces = 0;
        }
        self.pieces += 1;
        self.rooms[0] = self.rooms[0].min(loudness);

        let is_louder = loudness > self.talks;
        let stands_out = self.room().is_some_and(|room| loudness > room + STANDS_OUT);
        if loudness < SILENT || !(is_louder || stands_out) {
            return;
        }
        // Quick to follow a loud moment, and slow to forget it.
        self.talks += (loudness - self.talks) * if is_louder { 0.3 } else { 0.01 };
        let needs = (NORMAL - self.talks).clamp(0.0, MOST);
        self.lift = needs.min(self.lift + UP_PER_PIECE);
    }

    /// Lifts a piece of sound, from -1 to 1 times [`FULL_SCALE`].
    fn lift(&mut self, sound: &mut [f32], is_first: bool) {
        let most = sound.iter().fold(0.0_f32, |most, s| most.max(s.abs())) / FULL_SCALE;
        let has_room = (TOP - decibels(most * most)).max(0.0);
        self.now = if is_first { self.lift } else { self.now + BACK_PER_PIECE }
            .min(self.lift)
            .min(has_room);
        self.slide(sound, 10.0_f32.powf(self.now / 20.0));
    }

    fn slide(&mut self, sound: &mut [f32], to: f32) {
        let top = 10.0_f32.powf(TOP / 20.0) * FULL_SCALE;
        let from = self.last;
        let slope = (sound.len() / SLOPE).max(1);
        for (i, sample) in sound.iter_mut().enumerate() {
            let part = ((i + 1) as f32 / slope as f32).min(1.0);
            let most = top.max(sample.abs());
            // While the lift goes down, the start of a loud moment could still get too much.
            *sample = (*sample * (from + (to - from) * part)).clamp(-most, most);
        }
        self.last = to;
    }
}

/// The sound thread never waits: a piece that comes while someone else holds the lock passes as
/// it is.
pub struct Night {
    status: AtomicU8,
    is_open: AtomicBool,
    is_room_loud: AtomicBool,
    most_lately: AtomicU32,
    work: Mutex<Work>,
}

impl Night {
    pub const fn new() -> Self {
        Self {
            status: AtomicU8::new(Status::Off as u8),
            is_open: AtomicBool::new(false),
            is_room_loud: AtomicBool::new(false),
            most_lately: AtomicU32::new(1.0_f32.to_bits()),
            work: Mutex::new(Work::NEW),
        }
    }

    /// Turning it on forgets everything from before.
    pub fn turn(&self, on: bool) {
        let mut work = self.work.lock().unwrap_or_else(PoisonError::into_inner);
        if on {
            let last = work.last;
            *work = Work { last, ..Work::NEW };
        }
        self.is_room_loud.store(false, SeqCst);
        self.set(if on { Status::On } else { Status::Off });
    }

    /// Nothing is lifted or noticed while the microphone is closed.
    pub fn open(&self, is_open: bool) {
        self.is_open.store(is_open, SeqCst);
    }

    pub fn status(&self) -> Status {
        match self.status.load(SeqCst) {
            0 => Status::Off,
            1 => Status::On,
            _ => Status::Failed,
        }
    }

    /// Whether the room is loud enough that others hear it, now that it is lifted too.
    pub fn is_room_loud(&self) -> bool {
        self.is_room_loud.load(SeqCst)
    }

    /// The most that a piece was multiplied by within the last 0.1 seconds, at least 1. Divide a
    /// measured level by this to get that of the microphone itself.
    pub fn most_lately(&self) -> f32 {
        f32::from_bits(self.most_lately.load(SeqCst))
    }

    /// Takes 10 ms, in WebRTC's scale of -32768 to 32767.
    pub fn process(&self, sound: &mut [f32]) {
        let Ok(mut work) = self.work.try_lock() else { return };
        let before = work.last;
        self.work_on(&mut work, sound);
        let most = before.max(work.last);
        work.since_most += 1;
        if most >= self.most_lately() || work.since_most > LATER {
            work.since_most = 0;
            self.most_lately.store(most.to_bits(), SeqCst);
        }
    }

    fn work_on(&self, work: &mut Work, sound: &mut [f32]) {
        if self.status() != Status::On || !self.is_open.load(SeqCst) {
            work.was_open = false;
            if work.last != 1.0 {
                work.slide(sound, 1.0);
            }
            return;
        }
        let power = sound.iter().map(|s| (s / FULL_SCALE).powi(2)).sum::<f32>();
        if !power.is_finite() {
            self.set(Status::Failed);
            return;
        }
        if sound.is_empty() {
            return;
        }
        work.notice(decibels(power / sound.len() as f32));
        let is_first = !std::mem::replace(&mut work.was_open, true);
        work.lift(sound, is_first);
        if let Some(room) = work.room() {
            let limit = if self.is_room_loud() { QUIET_ROOM } else { LOUD_ROOM };
            self.is_room_loud.store(room + work.lift > limit, SeqCst);
        }
    }

    fn set(&self, status: Status) {
        self.status.store(status as u8, SeqCst);
    }
}

fn decibels(power: f32) -> f32 {
    10.0 * (power + 1e-12).log10()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f32::consts::TAU;

    fn on() -> Night {
        let night = Night::new();
        night.open(true);
        night.turn(true);
        night
    }

    fn factor(loudness: f32) -> f32 {
        10.0_f32.powf(loudness / 20.0) * FULL_SCALE
    }

    /// Words of 0.3 s with pauses of 0.2 s, as loud as given while they last, over a room that
    /// is far quieter.
    fn words(loudness: f32, seconds: f32) -> Vec<f32> {
        (0..(seconds * 48000.0) as usize)
            .map(|i| {
                let pause = if i % 24000 < 14400 { 1.0 } else { 0.0001 };
                (i as f32 * TAU * 200.0 / 48000.0).sin() * pause * factor(loudness + 3.0)
            })
            .collect()
    }

    /// A steady sound like a fan: the same numbers each time.
    fn fan(loudness: f32, seconds: f32) -> Vec<f32> {
        let mut seed = 1_u32;
        (0..(seconds * 48000.0) as usize)
            .map(|_| {
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                (seed as f32 / u32::MAX as f32 * 2.0 - 1.0) * 1.732 * factor(loudness)
            })
            .collect()
    }

    fn after(night: &Night, sound: &[f32]) -> Vec<f32> {
        let mut sound = sound.to_vec();
        for piece in sound.chunks_mut(480) {
            night.process(piece);
        }
        sound
    }

    /// The loudness of the words in the last second.
    fn loudness(sound: &[f32]) -> f32 {
        let last = &sound[sound.len() - 48000..];
        let power = last.iter().map(|s| (s / FULL_SCALE).powi(2)).sum::<f32>();
        decibels(power / 48000.0 / 0.6)
    }

    #[test]
    fn brings_a_soft_voice_close_to_a_normal_one() {
        for soft in [-25.0, -32.0, -37.0, -42.0] {
            let lifted = loudness(&after(&on(), &words(soft, 5.0)));
            assert!((lifted - NORMAL).abs() < 3.0, "{soft} became {lifted}");
        }
    }

    #[test]
    fn leaves_a_normal_voice_alone() {
        let sound = words(NORMAL, 3.0);
        let lifted = loudness(&after(&on(), &sound));
        assert!((lifted - NORMAL).abs() < 0.5, "{lifted}");
    }

    #[test]
    fn a_shout_after_soft_words_is_no_louder_than_before() {
        let night = on();
        after(&night, &words(-40.0, 5.0));
        for shout in [words(-6.0, 1.0), fan(-8.0, 1.0)] {
            let top = factor(TOP);
            for (now, before) in after(&night, &shout).iter().zip(&shout) {
                assert!(now.abs() <= before.abs().max(top) + 0.01, "{before} became {now}");
            }
        }
    }

    #[test]
    fn lifts_soft_words_again_after_a_shout() {
        let night = on();
        after(&night, &words(-40.0, 4.0));
        after(&night, &words(-6.0, 1.0));
        let lifted = loudness(&after(&night, &words(-40.0, 6.0)));
        assert!(lifted > NORMAL - 6.0, "{lifted}");
    }

    #[test]
    fn does_not_take_a_fan_for_a_voice() {
        let night = on();
        let lifted = loudness(&after(&night, &fan(-60.0, 10.0))) + decibels(0.6);
        assert!((lifted - (FIRST - 60.0)).abs() < 1.0, "{lifted}");
    }

    #[test]
    fn says_when_others_hear_the_room() {
        let night = on();
        after(&night, &fan(-75.0, 4.0));
        assert!(!night.is_room_loud());
        after(&night, &fan(-50.0, 4.0));
        assert!(night.is_room_loud());
        after(&night, &fan(-85.0, 4.0));
        assert!(!night.is_room_loud());
        after(&night, &fan(-50.0, 4.0));
        night.turn(false);
        assert!(!night.is_room_loud(), "it says nothing while it is off");
    }

    #[test]
    fn does_nothing_while_it_is_off_or_the_microphone_is_closed() {
        let sound = words(-40.0, 3.0);
        let night = Night::new();
        night.open(true);
        assert_eq!(after(&night, &sound), sound);
        night.turn(true);
        night.open(false);
        assert_eq!(after(&night, &fan(-45.0, 4.0)), fan(-45.0, 4.0));
        assert!(!night.is_room_loud(), "it does not listen either");
        let work = night.work.lock().unwrap();
        assert!(work.rooms.iter().all(|room| room.is_infinite()));
    }

    #[test]
    fn goes_on_where_it_was_when_the_microphone_opens_again() {
        let night = on();
        after(&night, &words(-40.0, 5.0));
        night.open(false);
        after(&night, &words(-10.0, 1.0));
        night.open(true);
        let first = after(&night, &words(-40.0, 1.0));
        assert!(loudness(&first) > NORMAL - 6.0, "{}", loudness(&first));
    }

    /// Or a gate that opens at a level would stay open because of the lift alone.
    #[test]
    fn a_level_divided_by_the_lift_is_that_of_the_microphone() {
        let night = on();
        let room = fan(-60.0, 0.01);
        let most = |sound: &[f32]| sound.iter().fold(0.0_f32, |most, s| most.max(s.abs()));
        after(&night, &words(-40.0, 5.0));
        // What is measured reaches whoever asks up to 50 ms later.
        let mut heard = std::collections::VecDeque::new();
        for piece in 0..200 {
            night.open(piece < 100);
            heard.push_back(most(&after(&night, &room)));
            if heard.len() > 5 {
                let level = heard.pop_front().unwrap() / night.most_lately();
                assert!(level <= most(&room) * 1.01, "{level} at {piece}");
                if !(95..125).contains(&piece) {
                    assert!(level >= most(&room) * 0.9, "{level} at {piece}");
                }
            }
        }
        assert_eq!(night.most_lately(), 1.0);
    }

    #[test]
    fn turning_it_on_again_starts_anew() {
        let night = on();
        after(&night, &words(-5.0, 2.0));
        night.turn(false);
        night.turn(true);
        assert_eq!(night.work.lock().unwrap().lift, FIRST);
    }

    #[test]
    fn makes_no_jump_when_it_goes_on_or_off() {
        let night = on();
        let tone: Vec<f32> =
            (0..48000).map(|i| (i as f32 * TAU * 200.0 / 48000.0).sin() * factor(-40.0)).collect();
        let mut heard = after(&night, &tone);
        night.turn(false);
        heard.extend(after(&night, &tone));
        night.turn(true);
        heard.extend(after(&night, &tone));
        let most = heard.iter().fold(0.0_f32, |most, s| most.max(s.abs()));
        let jump = heard.windows(2).map(|w| (w[1] - w[0]).abs()).fold(0.0, f32::max);
        assert!(jump < most / 20.0, "{jump} of {most}");
    }

    #[test]
    fn passes_everything_on_after_a_broken_piece() {
        let night = on();
        let mut broken = vec![f32::NAN; 480];
        night.process(&mut broken);
        assert_eq!(night.status(), Status::Failed);
        let sound = words(-40.0, 1.0);
        let passed = after(&night, &sound);
        assert_eq!(passed[480..], sound[480..]);
        night.turn(true);
        assert_eq!(night.status(), Status::On);
    }

    #[test]
    fn works_with_every_length_of_a_piece() {
        let night = on();
        for length in [0, 1, 80, 160, 441, 960] {
            let mut sound = vec![100.0; length];
            night.process(&mut sound);
            assert!(sound.iter().all(|s| s.is_finite()));
        }
        assert_eq!(night.status(), Status::On);
    }
}
