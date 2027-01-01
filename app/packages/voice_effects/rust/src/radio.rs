use crate::filter::Filter;

/// How far it drives the sound into distortion.
const DRIVE: f32 = 6.0;
const VOLUME: f32 = 0.33;

/// The narrow, slightly distorted voice of a two-way radio. It adds no hiss: that would be
/// sent all the time, also while nobody talks.
pub struct Radio {
    before: [Filter; 4],
    after: Filter,
}

impl Radio {
    pub fn new(rate: usize) -> Self {
        let (low, high) = (Filter::high_pass(rate, 400.0), Filter::low_pass(rate, 2800.0));
        Self { before: [low, low, high, high], after: Filter::low_pass(rate, 3400.0) }
    }

    pub fn next(&mut self, x: f32) -> f32 {
        let narrow = self.before.iter_mut().fold(x, |x, filter| filter.next(x));
        self.after.next((narrow * DRIVE).tanh() * VOLUME)
    }
}
