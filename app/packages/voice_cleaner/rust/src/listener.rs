//! Notices what is wrong with an open microphone, before noise is taken out, because that
//! hides it. Only three counts ever leave it, never a sound.

use std::f32::consts::TAU;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::SeqCst};
use std::sync::{Mutex, PoisonError};

/// Below about -67 dB there is nothing to hear.
const SILENT: f32 = 15.0;
/// Everything quieter than this, -26 dB, says nothing about cut off tops.
const LOUD: f32 = 1600.0;

/// The low tones are enough, so it goes on with 8000 samples a second, 10 ms at a time.
const SLOW: usize = 80;
/// The most that 10 ms can have, at 48000 samples a second.
const MOST: usize = 480;
/// 30 ms, for two waves of the lowest voice.
const SPAN: usize = 3 * SLOW;
/// Pitches from 400 down to 70 Hz.
const WAVES: std::ops::RangeInclusive<usize> = 20..=114;

/// What was heard so far, in pieces of 20 ms. The counts only go up.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Heard {
    /// Pieces that were about as loud as the loudest of the last seconds.
    pub loud: u32,
    /// How many of those had their tops cut off.
    pub flat: u32,
    /// Pieces that sounded like a voice, and not like typing or a fan.
    pub voiced: u32,
}

struct Ear {
    /// The last 30 ms, with only the low tones.
    slow: [f32; SPAN],
    has_half: bool,
    /// Follows the loudest moment, and forgets it within some seconds.
    loudest: f32,
}

impl Ear {
    const DEAF: Self = Self { slow: [0.0; SPAN], has_half: false, loudest: 0.0 };
}

pub struct Listener {
    listens: AtomicBool,
    ear: Mutex<Ear>,
    loud: AtomicU32,
    flat: AtomicU32,
    voiced: AtomicU32,
}

impl Listener {
    pub const fn new() -> Self {
        Self {
            listens: AtomicBool::new(false),
            ear: Mutex::new(Ear::DEAF),
            loud: AtomicU32::new(0),
            flat: AtomicU32::new(0),
            voiced: AtomicU32::new(0),
        }
    }

    /// Starts or stops. It keeps no sound after it stopped.
    pub fn listen(&self, listens: bool) {
        self.listens.store(listens, SeqCst);
        if !listens {
            *self.ear.lock().unwrap_or_else(PoisonError::into_inner) = Ear::DEAF;
        }
    }

    pub fn heard(&self) -> Heard {
        Heard {
            loud: self.loud.load(SeqCst),
            flat: self.flat.load(SeqCst),
            voiced: self.voiced.load(SeqCst),
        }
    }

    /// Takes 10 ms, in WebRTC's scale of -32768 to 32767. The sound thread never waits: a
    /// piece that comes while it stops is left out.
    pub fn hear(&self, sound: &[f32]) {
        let Ok(mut ear) = self.ear.try_lock() else { return };
        // After the lock, or a piece could get in just after it stopped.
        if !self.listens.load(SeqCst) || sound.iter().any(|s| !s.is_finite()) {
            return;
        }
        let ear = &mut *ear;
        let step = sound.len() / SLOW;
        if step == 0 || step > MOST / SLOW || !sound.len().is_multiple_of(SLOW) {
            return;
        }
        ear.slow.copy_within(SLOW.., 0);
        for (to, from) in ear.slow[SPAN - SLOW..].iter_mut().zip(sound.chunks_exact(step)) {
            *to = from.iter().sum::<f32>() / step as f32;
        }
        ear.has_half = !ear.has_half;
        if ear.has_half {
            return;
        }
        if is_voice(&ear.slow) {
            self.voiced.fetch_add(1, SeqCst);
        }
        let piece = &ear.slow[SPAN - 2 * SLOW..];
        let peak = piece.iter().fold(0.0_f32, |most, s| most.max(s.abs()));
        ear.loudest = peak.max(ear.loudest * 0.995);
        if peak < LOUD || peak < ear.loudest / 2.0 {
            return;
        }
        self.loud.fetch_add(1, SeqCst);
        if is_flat(piece, peak) {
            self.flat.fetch_add(1, SeqCst);
        }
    }
}

/// Whether the tops are cut off. Such a sound is near its peak at least half of the time. So
/// is a whistle, but it has hardly more than one tone.
///
/// The edges of the tops would show it better, but they are gone once an echo was taken out.
fn is_flat(sound: &[f32], peak: f32) -> bool {
    let near = sound.iter().filter(|s| s.abs() > 0.6 * peak).count();
    near * 2 >= sound.len() && !is_one_tone(sound)
}

/// Whether nearly all of the energy is in one tone. Even in a voice that was cut off to a
/// square, the deepest tone has only 81%.
fn is_one_tone(sound: &[f32]) -> bool {
    let turn = TAU / sound.len() as f32;
    let mut tones = [0.0_f32; SLOW];
    for (tone, energy) in tones.iter_mut().enumerate() {
        // Goertzel's way to find how much there is of one tone.
        let twice = 2.0 * (turn * tone as f32).cos();
        let (mut last, mut before) = (0.0_f32, 0.0_f32);
        for (i, s) in sound.iter().enumerate() {
            let soft = 0.5 - 0.5 * (turn * i as f32).cos();
            (last, before) = (s * soft + twice * last - before, last);
        }
        *energy = (last * last + before * before - twice * last * before).max(0.0);
    }
    let all: f32 = tones.iter().sum();
    // One tone reaches into the two beside it.
    let strongest = tones.windows(3).map(|some| some.iter().sum()).fold(0.0_f32, f32::max);
    strongest >= 0.85 * all
}

/// Whether the sound repeats itself as often as a voice does.
fn is_voice(sound: &[f32; SPAN]) -> bool {
    let energy = |part: &[f32]| part.iter().map(|s| s * s).sum::<f32>();
    if energy(sound) < SILENT * SILENT * SPAN as f32 {
        return false;
    }
    WAVES.into_iter().any(|wave| {
        let (now, later) = (&sound[..SPAN - wave], &sound[wave..]);
        let same: f32 = now.iter().zip(later).map(|(a, b)| a * b).sum();
        same > 0.7 * (energy(now) * energy(later)).sqrt()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: usize = 48000;

    /// A second of something like a sung vowel, as loud as `peak`.
    fn vowel(peak: f32) -> Vec<f32> {
        let sound: Vec<f32> = (0..RATE)
            .map(|i| {
                let time = i as f32 / RATE as f32;
                (1..20).map(|n| (TAU * 140.0 * n as f32 * time).cos() / n as f32).sum()
            })
            .collect();
        let most = sound.iter().fold(0.0_f32, |most, s| most.max(s.abs()));
        sound.iter().map(|s| s / most * peak).collect()
    }

    fn clipped(sound: Vec<f32>) -> Vec<f32> {
        sound.into_iter().map(|s| s.clamp(-20000.0, 20000.0)).collect()
    }

    fn play(listener: &Listener, sound: &[f32]) {
        for piece in sound.as_chunks::<{ RATE / 100 }>().0 {
            listener.hear(piece);
        }
    }

    fn after(sound: &[f32]) -> Heard {
        let listener = Listener::new();
        listener.listen(true);
        play(&listener, sound);
        listener.heard()
    }

    #[test]
    fn a_clean_voice_is_loud_and_not_flat() {
        let heard = after(&vowel(15000.0));
        assert!(heard.loud > 45, "{heard:?}");
        assert!(heard.voiced > 45, "{heard:?}");
        assert_eq!(heard.flat, 0);
    }

    #[test]
    fn a_microphone_that_is_set_too_loud_cuts_the_tops_off() {
        let heard = after(&clipped(vowel(100_000.0)));
        assert!(heard.flat > heard.loud / 2, "{heard:?}");
    }

    #[test]
    fn it_does_not_matter_how_loud_the_cut_off_sound_is_by_now() {
        let quieter: Vec<f32> = clipped(vowel(100_000.0)).iter().map(|s| s / 4.0).collect();
        let heard = after(&quieter);
        assert!(heard.flat > heard.loud / 2, "{heard:?}");
    }

    /// Taking an echo out rounds off everything that a microphone cut off sharply.
    #[test]
    fn cut_off_tops_show_without_the_high_tones() {
        let sharp = clipped(vowel(100_000.0));
        let round: Vec<f32> =
            sharp.windows(12).map(|some| some.iter().sum::<f32>() / 12.0).collect();
        let heard = after(&round);
        assert!(heard.flat > heard.loud / 2, "{heard:?}");
    }

    #[test]
    fn whistling_is_not_cut_off() {
        let whistle: Vec<f32> =
            (0..RATE).map(|i| (TAU * 1200.0 * i as f32 / RATE as f32).sin() * 20000.0).collect();
        let heard = after(&whistle);
        assert!(heard.loud > 45, "{heard:?}");
        assert_eq!(heard.flat, 0);
    }

    #[test]
    fn typing_is_no_voice() {
        let mut seed = 1_u32;
        let typing: Vec<f32> = (0..RATE)
            .map(|i| {
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                let hiss = (seed >> 16) as f32 / 65535.0 * 2.0 - 1.0;
                // Seven keys a second, each for about 10 ms.
                let since = (i % (RATE / 7)) as f32 / 480.0;
                hiss * 8000.0 * (-since).exp()
            })
            .collect();
        assert!(after(&typing).voiced <= 2);
    }

    #[test]
    fn hears_a_quiet_voice_at_every_rate_of_a_microphone() {
        for step in [1, 3, 6] {
            let sound: Vec<f32> = vowel(150.0).into_iter().step_by(step).collect();
            let listener = Listener::new();
            listener.listen(true);
            for piece in sound.chunks_exact(RATE / 100 / step) {
                listener.hear(piece);
            }
            assert!(listener.heard().voiced > 45, "every {step}: {:?}", listener.heard());
        }
    }

    #[test]
    fn silence_and_odd_pieces_count_for_nothing() {
        assert_eq!(after(&vec![0.0; RATE]), Heard::default());
        let listener = Listener::new();
        listener.listen(true);
        for length in [0, 1, 79, 441, 5000] {
            listener.hear(&vec![9000.0; length]);
        }
        listener.hear(&[f32::NAN; 480]);
        listener.hear(&[f32::NAN; 480]);
        assert_eq!(listener.heard(), Heard::default());
    }

    #[test]
    fn hears_nothing_unless_told_to() {
        let listener = Listener::new();
        play(&listener, &vowel(15000.0));
        assert_eq!(listener.heard(), Heard::default());
        listener.listen(true);
        play(&listener, &vowel(15000.0));
        let heard = listener.heard();
        listener.listen(false);
        play(&listener, &clipped(vowel(100_000.0)));
        assert_eq!(listener.heard(), heard, "the counts stay, and stand still");
    }

    #[test]
    fn keeps_no_sound_after_it_stopped() {
        let listener = Listener::new();
        listener.listen(true);
        listener.hear(&vowel(15000.0)[..480]);
        listener.listen(false);
        let ear = listener.ear.lock().unwrap();
        assert!(ear.slow.iter().all(|s| *s == 0.0));
        assert_eq!((ear.has_half, ear.loudest), (false, 0.0));
    }
}
