use crate::pitch::Pitch;
use crate::radio::Radio;
use crate::robot::{Buzz, Hum};

const FULL_SCALE: f32 = 32768.0;
/// Four times full scale. Anything larger is broken, and would ring on in the filters.
const MOST: f32 = 4.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Effect {
    /// Higher (above 0) or lower (below 0), by up to 12 half steps.
    Pitch(f32),
    Radio,
    /// A robot that keeps the melody of the voice.
    HumRobot,
    /// A robot that talks at one pitch.
    BuzzRobot,
}

pub struct Voice(Kind);

enum Kind {
    Pitch(Pitch),
    Radio(Radio),
    Hum(Hum),
    Buzz(Box<Buzz>),
}

impl Voice {
    /// For sound with `rate` samples per second.
    pub fn new(effect: Effect, rate: usize) -> Self {
        Self(match effect {
            Effect::Pitch(half_steps) => {
                let steps = if half_steps.is_nan() { 0.0 } else { half_steps.clamp(-12.0, 12.0) };
                Kind::Pitch(Pitch::new(rate, (steps / 12.0).exp2()))
            }
            Effect::Radio => Kind::Radio(Radio::new(rate)),
            Effect::HumRobot => Kind::Hum(Hum::new(rate)),
            Effect::BuzzRobot => Kind::Buzz(Box::new(Buzz::new(rate))),
        })
    }

    /// Changes mono sound in place, in WebRTC's scale of -32768 to 32767.
    pub fn change(&mut self, sound: &mut [f32]) {
        for sample in sound {
            // One broken number would stay in the filters for good.
            let x =
                if sample.is_finite() { (*sample / FULL_SCALE).clamp(-MOST, MOST) } else { 0.0 };
            let y = match &mut self.0 {
                Kind::Pitch(pitch) => pitch.next(x),
                Kind::Radio(radio) => radio.next(x),
                Kind::Hum(hum) => hum.next(x),
                Kind::Buzz(buzz) => buzz.next(x),
            };
            *sample = (y * FULL_SCALE).clamp(-FULL_SCALE, FULL_SCALE - 1.0);
        }
    }

    /// How many samples ago the voice said what comes out now, for effects that wait on
    /// purpose. The filters of the others add a little that this does not count.
    pub fn behind(&self) -> f32 {
        match &self.0 {
            Kind::Pitch(pitch) => pitch.behind(),
            _ => 0.0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::filter;

    const RATE: usize = 48000;
    const PIECE: usize = RATE / 100;

    const ALL: [Effect; 8] = [
        Effect::Pitch(4.0),
        Effect::Pitch(7.0),
        Effect::Pitch(12.0),
        Effect::Pitch(-4.0),
        Effect::Pitch(-12.0),
        Effect::Radio,
        Effect::HumRobot,
        Effect::BuzzRobot,
    ];

    /// Sharp pulses with a ring to them, roughly as a throat makes them.
    fn voice(hz: f32, seconds: f32) -> Vec<f32> {
        let mut throat = [filter::Filter::band_pass(RATE, 600.0, 2.0); 1];
        let mut turn = 0.0;
        (0..(seconds * RATE as f32) as usize)
            .map(|_| {
                turn += hz / RATE as f32;
                let pulse = if turn >= 1.0 { 20.0 } else { 0.0 };
                turn = turn.fract();
                throat[0].next(pulse) * 8000.0
            })
            .collect()
    }

    fn changed(effect: Effect, mut sound: Vec<f32>) -> Vec<f32> {
        let mut voice = Voice::new(effect, RATE);
        sound.chunks_mut(PIECE).for_each(|piece| voice.change(piece));
        sound
    }

    fn level(sound: &[f32]) -> f32 {
        (sound.iter().map(|x| x * x).sum::<f32>() / sound.len() as f32).sqrt()
    }

    /// The pitch between 60 and 700 Hz at which the sound repeats best.
    fn pitch_of(sound: &[f32]) -> f32 {
        let compared = 9600;
        let alike = |lag: usize| -> f32 {
            let (a, b) = (&sound[..compared], &sound[lag..lag + compared]);
            let both: f32 = a.iter().zip(b).map(|(a, b)| a * b).sum();
            both / (level(a) * level(b) * compared as f32)
        };
        let values: Vec<f32> = (RATE / 700..RATE / 60).map(alike).collect();
        let best = values.iter().copied().fold(0.0, f32::max);
        let mut i = values.iter().position(|value| *value > best * 0.95).unwrap();
        while values[i + 1] > values[i] {
            i += 1;
        }
        RATE as f32 / (RATE / 700 + i) as f32
    }

    #[test]
    fn moves_the_pitch_by_as_much_as_asked() {
        for hz in [90.0, 130.0, 220.0, 300.0] {
            for half_steps in [-5.0, -4.0, 4.0, 7.0] {
                let out = changed(Effect::Pitch(half_steps), voice(hz, 1.0));
                let wanted = hz * (half_steps / 12.0_f32).exp2();
                let found = pitch_of(&out[RATE / 2..]);
                assert!((found / wanted - 1.0).abs() < 0.03, "{hz} {half_steps}: {found}");
            }
        }
    }

    #[test]
    fn is_never_far_behind_nor_ahead() {
        // The pitch moves, and there is noise and silence, so nothing fits for long.
        let mut seed = 1_u32;
        let mut sound: Vec<f32> = (8..40).flat_map(|i| voice(i as f32 * 10.0, 0.1)).collect();
        sound.extend((0..RATE).map(|_| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) as f32 / 10.0 - 3276.0
        }));
        sound.extend([0.0; RATE / 2]);
        for tenths in -120..=120 {
            let mut voice = Voice::new(Effect::Pitch(tenths as f32 / 10.0), RATE);
            for sample in &sound {
                voice.change(&mut [*sample]);
                let behind = voice.behind();
                assert!((2.0..=20.0 * 48.0).contains(&behind), "{tenths}: {behind}");
            }
        }
    }

    #[test]
    fn silence_stays_silence() {
        for effect in ALL {
            assert!(changed(effect, vec![0.0; RATE]).iter().all(|x| *x == 0.0), "{effect:?}");
            // Also soon after a word, or the app would go on sending.
            let mut sound = voice(150.0, 1.0);
            sound.extend(vec![0.0; RATE]);
            let out = changed(effect, sound);
            assert!(level(&out[RATE + RATE / 5..]) < 1.0, "{effect:?}");
        }
    }

    #[test]
    fn stays_within_the_scale_whatever_comes_in() {
        for effect in ALL {
            let mut sound: Vec<f32> =
                (0..RATE).map(|i| if i / 100 % 2 == 0 { 32767.0 } else { -32768.0 }).collect();
            sound[1000] = f32::NAN;
            sound[2000] = f32::INFINITY;
            sound[3000] = f32::MAX;
            let out = changed(effect, sound);
            assert!(out.iter().all(|x| (-32768.0..=32767.0).contains(x)), "{effect:?}");
            assert!(level(&out[RATE / 2..]) > 100.0, "{effect:?} goes on afterwards");
        }
    }

    #[test]
    fn one_broken_sample_does_not_ring_on() {
        for effect in ALL {
            let mut sound = vec![0.0; RATE];
            sound[1000] = f32::MAX;
            let out = changed(effect, sound);
            assert!(level(&out[RATE / 2..]) < 1.0, "{effect:?}");
        }
    }

    #[test]
    fn an_amount_that_is_no_number_changes_nothing() {
        let sound = voice(150.0, 0.5);
        let out = changed(Effect::Pitch(f32::NAN), sound.clone());
        assert!((level(&out) / level(&sound) - 1.0).abs() < 0.05);
    }

    #[test]
    fn works_at_the_rates_of_headsets() {
        for rate in [16000, 32000] {
            let sound: Vec<f32> = voice(150.0, 1.0).into_iter().step_by(48000 / rate).collect();
            // The ear hears the same voice, only with fewer samples.
            for effect in ALL {
                let mut out = sound.clone();
                let mut voice = Voice::new(effect, rate);
                out.chunks_mut(rate / 100).for_each(|piece| {
                    voice.change(piece);
                    assert!(voice.behind() < rate as f32 * 0.02, "{rate} {effect:?}");
                });
                let louder = level(&out[rate / 2..]) / level(&sound[rate / 2..]);
                assert!((0.2..5.0).contains(&louder), "{rate} {effect:?}: {louder}");
            }
        }
    }
}
