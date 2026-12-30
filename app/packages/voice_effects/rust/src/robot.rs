use std::array;
use std::f32::consts::TAU;

use crate::filter::{Filter, Level};

const HUM_HZ: f32 = 50.0;
const BUZZ_HZ: f32 = 110.0;
const BANDS: usize = 16;
const LOWEST: f32 = 120.0;
const HIGHEST: f32 = 6000.0;

/// Multiplies the voice with a low hum, like robots in old television series.
pub struct Hum {
    step: f32,
    turn: f32,
}

impl Hum {
    pub fn new(rate: usize) -> Self {
        Self { step: HUM_HZ / rate as f32, turn: 0.0 }
    }

    pub fn next(&mut self, x: f32) -> f32 {
        self.turn = (self.turn + self.step).fract();
        x * (self.turn * TAU).sin() * std::f32::consts::SQRT_2
    }
}

/// A buzz that always has the same pitch, made as loud as the voice in each of its bands: a
/// vocoder. The melody of the voice is gone, and the words stay.
pub struct Buzz {
    step: f32,
    turn: f32,
    bands: [Band; BANDS],
    hiss: [Filter; 2],
}

struct Band {
    voice: [Filter; 2],
    buzz: [Filter; 2],
    voice_level: Level,
    buzz_level: Level,
}

impl Buzz {
    pub fn new(rate: usize) -> Self {
        let apart = (HIGHEST / LOWEST).powf(1.0 / (BANDS - 1) as f32);
        let q = apart.sqrt() / (apart - 1.0);
        Self {
            step: BUZZ_HZ / rate as f32,
            turn: 0.0,
            bands: array::from_fn(|i| {
                let filter = Filter::band_pass(rate, LOWEST * apart.powi(i as i32), q);
                Band {
                    voice: [filter; 2],
                    buzz: [filter; 2],
                    voice_level: Level::new(rate, 0.004),
                    buzz_level: Level::new(rate, 0.02),
                }
            }),
            hiss: [Filter::high_pass(rate, 5000.0); 2],
        }
    }

    pub fn next(&mut self, x: f32) -> f32 {
        self.turn = (self.turn + self.step).fract();
        let buzz = self.turn * 2.0 - 1.0;
        let mut sum = 0.0;
        for band in &mut self.bands {
            let voice = band.voice.iter_mut().fold(x, |x, filter| filter.next(x));
            let buzz = band.buzz.iter_mut().fold(buzz, |x, filter| filter.next(x));
            let louder = band.voice_level.next(voice) / (band.buzz_level.next(buzz) + 1e-3);
            sum += buzz * louder;
        }
        // An "s" has no pitch, so it can stay as it is.
        sum * 1.3 + self.hiss.iter_mut().fold(x, |x, filter| filter.next(x))
    }
}
