//! Plays speech faster without making it higher. It leaves out short pieces, at places where
//! the sound before and after fit together. This way is known as WSOLA.

use crate::message::Player;
use crate::opus::Failed;

/// What comes out at a time, and what fades from one place to the next: 15 ms.
const STEP: usize = 720;

/// How far from its place a piece can be taken, so that it fits. 10 ms are a whole wave of
/// the deepest voices.
const REACH: usize = 480;

/// Only every fourth sample is compared, which is enough to find the wave of a voice.
const COARSE: usize = 4;

pub struct Fast {
    player: Player,
    /// How much of the message goes into each step.
    pace: usize,
    /// A part of the message, with silence after its end.
    sound: Vec<i16>,
    /// Where in `sound` the last piece would go on.
    after: usize,
    /// Where in `sound` the next piece belongs.
    next: usize,
    /// Samples of the message that are still to come after `next`.
    left: usize,
    out: Vec<i16>,
}

impl Fast {
    /// `percent` is above 100, up to 300.
    pub fn new(player: Player, percent: u32) -> Self {
        let left = player.left() as usize;
        let pace = STEP * percent.clamp(101, 300) as usize / 100;
        Self { player, pace, sound: Vec::new(), after: 0, next: 0, left, out: Vec::new() }
    }

    /// How much of the message was not used yet.
    pub fn left(&self) -> u64 {
        self.left as u64
    }

    /// As [`Player::read`].
    pub fn read(&mut self, sound: &mut [i16]) -> Result<usize, Failed> {
        while self.out.len() < sound.len() && self.left > 0 {
            self.step()?;
        }
        let count = sound.len().min(self.out.len());
        for (to, from) in sound.iter_mut().zip(self.out.drain(..count)) {
            *to = from;
        }
        Ok(count)
    }

    fn step(&mut self) -> Result<(), Failed> {
        let need = self.next + REACH + 2 * STEP;
        let have = self.sound.len();
        if have < need {
            self.sound.resize(need, 0);
            self.player.read(&mut self.sound[have..])?;
        }
        let place = self.fitting();
        let (old, new) = (&self.sound[self.after..], &self.sound[place..]);
        self.out.extend((0..STEP).map(|at| {
            let part = at as f32 / STEP as f32;
            (f32::from(old[at]) * (1.0 - part) + f32::from(new[at]) * part) as i16
        }));
        self.after = place + STEP;
        self.next += self.pace;
        self.left = self.left.saturating_sub(self.pace);
        let used = self.after.min(self.next.saturating_sub(REACH));
        self.sound.drain(..used);
        self.after -= used;
        self.next -= used;
        Ok(())
    }

    /// The place near `next` that sounds most like what would come after the last piece.
    fn fitting(&self) -> usize {
        let wanted = &self.sound[self.after..self.after + STEP];
        let first = self.next.saturating_sub(REACH);
        let likeness = |place: usize| {
            let (mut both, mut power) = (0.0, 1.0);
            for at in (0..STEP).step_by(COARSE) {
                let one = f32::from(self.sound[place + at]);
                both += one * f32::from(wanted[at]);
                power += one * one;
            }
            both / power.sqrt()
        };
        (first..=self.next + REACH)
            .step_by(COARSE)
            .map(|place| (place, likeness(place)))
            .max_by(|one, other| one.1.total_cmp(&other.1))
            .map_or(self.next, |(place, _)| place)
    }
}
