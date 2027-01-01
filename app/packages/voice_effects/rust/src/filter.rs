use std::f32::consts::{FRAC_1_SQRT_2, TAU};

use crate::RATE;

/// Smaller numbers make a processor many times slower, and nobody hears them.
const NOTHING: f32 = 1e-15;

/// A second-order filter, after the Audio EQ Cookbook (W3C).
#[derive(Clone, Copy)]
pub struct Filter {
    b: [f32; 3],
    a: [f32; 2],
    state: [f32; 2],
}

impl Filter {
    pub fn low_pass(hz: f32) -> Self {
        let (cos, alpha) = angles(hz, FRAC_1_SQRT_2);
        let b = (1.0 - cos) / 2.0;
        Self::new([b, 2.0 * b, b], cos, alpha)
    }

    pub fn high_pass(hz: f32) -> Self {
        let (cos, alpha) = angles(hz, FRAC_1_SQRT_2);
        let b = (1.0 + cos) / 2.0;
        Self::new([b, -2.0 * b, b], cos, alpha)
    }

    /// Leaves the middle of the band as loud as it was.
    pub fn band_pass(hz: f32, q: f32) -> Self {
        let (cos, alpha) = angles(hz, q);
        Self::new([alpha, 0.0, -alpha], cos, alpha)
    }

    fn new(b: [f32; 3], cos: f32, alpha: f32) -> Self {
        let whole = 1.0 + alpha;
        Self {
            b: b.map(|b| b / whole),
            a: [-2.0 * cos / whole, (1.0 - alpha) / whole],
            state: [0.0; 2],
        }
    }

    pub fn next(&mut self, x: f32) -> f32 {
        let y = self.b[0] * x + self.state[0];
        self.state[0] = or_nothing(self.b[1] * x - self.a[0] * y + self.state[1]);
        self.state[1] = or_nothing(self.b[2] * x - self.a[1] * y);
        y
    }
}

fn angles(hz: f32, q: f32) -> (f32, f32) {
    let w = TAU * hz / RATE as f32;
    (w.cos(), w.sin() / (2.0 * q))
}

/// How loud a sound is from moment to moment.
#[derive(Clone, Copy)]
pub struct Level {
    speed: f32,
    level: f32,
}

impl Level {
    pub fn new(seconds: f32) -> Self {
        Self { speed: 1.0 - (-1.0 / (seconds * RATE as f32)).exp(), level: 0.0 }
    }

    pub fn next(&mut self, x: f32) -> f32 {
        self.level = or_nothing(self.level + (x.abs() - self.level) * self.speed);
        self.level
    }
}

fn or_nothing(x: f32) -> f32 {
    if x.abs() < NOTHING { 0.0 } else { x }
}
