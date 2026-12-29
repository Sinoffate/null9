//! Lays the sound of several people over each other, by when it arrives.

use std::collections::{HashMap, VecDeque};

use crate::RATE;

/// How far ahead of now a source starts, in samples. Its next pieces can then come this much
/// late.
const LEAD: u64 = RATE as u64 * 60 / 1000;

/// A source that runs ahead by more than this has a faster clock, and starts anew.
const MOST_AHEAD: u64 = LEAD * 4;

#[derive(Default)]
struct Source {
    /// What was asked for. Nothing is taken at 0.
    volume: f32,
    /// What the last piece ended at.
    reached: f32,
    /// Where the next piece goes, once there was one.
    next: Option<u64>,
}

/// Samples are counted from the start of the recording.
#[derive(Default)]
pub struct Mixer {
    sources: HashMap<u64, Source>,
    mix: VecDeque<i32>,
    /// The sample that `mix` starts with.
    start: u64,
}

impl Mixer {
    /// Starts to take a source, or changes how loud it is. At 0 it ends at once.
    pub fn set_volume(&mut self, source: u64, volume: f32) {
        if volume > 0.0 {
            self.sources.entry(source).or_default().volume = volume;
        } else {
            self.sources.remove(&source);
        }
    }

    /// Adds a piece of one channel that arrived at `now`.
    pub fn add(&mut self, source: u64, piece: &[i16], now: u64) {
        // One that nobody asked for is left out.
        let Some(source) = self.sources.get_mut(&source) else { return };
        let in_step = |next: &u64| (now..=now + MOST_AHEAD).contains(next);
        let at = source.next.filter(in_step).unwrap_or(now + LEAD).max(self.start);
        source.next = Some(at + piece.len() as u64);
        let offset = (at - self.start) as usize;
        if self.mix.len() < offset + piece.len() {
            self.mix.resize(offset + piece.len(), 0);
        }
        // In steps, a change would click.
        let step = (source.volume - source.reached) / piece.len().max(1) as f32;
        for (sum, sample) in self.mix.range_mut(offset..offset + piece.len()).zip(piece) {
            source.reached += step;
            *sum += (f32::from(*sample) * source.reached) as i32;
        }
        source.reached = source.volume;
    }

    /// Takes out everything from before `now`, with silence where nobody said anything.
    pub fn take(&mut self, now: u64) -> Vec<i32> {
        let length = now.saturating_sub(self.start) as usize;
        if self.mix.len() < length {
            self.mix.resize(length, 0);
        }
        self.start += length as u64;
        let highest = i32::from(i16::MAX);
        self.mix.drain(..length).map(|sample| sample.clamp(-highest, highest)).collect()
    }
}

/// Turns a piece into one channel at [`RATE`].
pub fn convert(samples: &[i16], channels: usize, rate: u32) -> Vec<i16> {
    let one: Vec<i16> = samples
        .chunks_exact(channels.max(1))
        .map(|all| (all.iter().map(|s| i32::from(*s)).sum::<i32>() / all.len() as i32) as i16)
        .collect();
    if rate == RATE || rate == 0 || one.is_empty() {
        return one;
    }
    // WebRTC hands over 48 kHz unless a device can't do that, so this can be simple.
    let length = one.len() * RATE as usize / rate as usize;
    (0..length)
        .map(|i| {
            let place = i as f32 * rate as f32 / RATE as f32;
            let before = (place as usize).min(one.len() - 1);
            let after = (before + 1).min(one.len() - 1);
            let part = place - before as f32;
            (f32::from(one[before]) * (1.0 - part) + f32::from(one[after]) * part) as i16
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const PIECE: u64 = 480;

    #[test]
    fn adds_up_sources_and_leaves_silence_between() {
        let mut mixer = Mixer::default();
        mixer.set_volume(1, 1.0);
        mixer.set_volume(2, 0.5);
        for i in 0..10 {
            mixer.add(1, &[1000; 480], i * PIECE);
            mixer.add(2, &[2000; 480], i * PIECE);
        }
        let mix = mixer.take(LEAD + 20 * PIECE);
        assert!(mix[..LEAD as usize].iter().all(|s| *s == 0));
        // Each comes in within its first piece.
        let rest = &mix[(LEAD + PIECE) as usize..];
        assert!(rest[..(9 * PIECE) as usize].iter().all(|s| *s == 2000));
        assert!(rest[(9 * PIECE) as usize..].iter().all(|s| *s == 0));
        assert_eq!(mix.len() as u64, LEAD + 20 * PIECE);
    }

    #[test]
    fn takes_nothing_that_was_not_asked_for() {
        let mut mixer = Mixer::default();
        mixer.add(1, &[1000; 480], 0);
        mixer.set_volume(1, 1.0);
        mixer.add(2, &[1000; 480], 0);
        mixer.set_volume(1, 0.0);
        mixer.add(1, &[1000; 480], 0);
        assert!(mixer.take(RATE.into()).iter().all(|s| *s == 0));
    }

    #[test]
    fn late_pieces_leave_no_gap_and_very_late_ones_start_anew() {
        let mut mixer = Mixer::default();
        mixer.set_volume(1, 1.0);
        // Two at once, 20 ms after the last.
        for i in 0..20 {
            mixer.add(1, &[1000; 480], i * 2 * PIECE);
            mixer.add(1, &[1000; 480], i * 2 * PIECE);
        }
        let mix = mixer.take(LEAD + 40 * PIECE);
        assert!(mix[(LEAD + PIECE) as usize..].iter().all(|s| *s == 1000));

        // It paused for a second. What it says next must not go before now.
        let now = 40 * PIECE + 48000;
        mixer.take(now);
        mixer.add(1, &[1000; 480], now);
        let mix = mixer.take(now + LEAD + PIECE);
        assert_eq!(mix.iter().filter(|s| **s == 1000).count() as u64, PIECE);
        assert!(mix[..LEAD as usize].iter().all(|s| *s == 0));
    }

    #[test]
    fn a_fast_clock_never_runs_far_ahead() {
        let mut mixer = Mixer::default();
        mixer.set_volume(1, 1.0);
        for _ in 0..1000 {
            mixer.add(1, &[1; 480], 0);
        }
        assert!(mixer.mix.len() as u64 <= MOST_AHEAD + PIECE);
    }

    #[test]
    fn loud_people_together_stay_within_range() {
        let mut mixer = Mixer::default();
        for source in 0..25 {
            mixer.set_volume(source, 2.0);
            mixer.add(source, &[i16::MIN; 480], 0);
        }
        let mix = mixer.take(RATE.into());
        assert!(mix.iter().all(|s| i16::try_from(*s).is_ok()));
        assert!(mix.contains(&-32767));
    }

    #[test]
    fn converts_channels_and_rates() {
        assert_eq!(convert(&[1, 3, 5, 7], 2, RATE), [2, 6]);
        assert_eq!(convert(&[5; 441], 1, 44100), [5; 480]);
        assert_eq!(convert(&[0, 10], 1, 24000), [0, 5, 10, 10]);
        assert_eq!(convert(&[], 1, 16000), []);
        assert_eq!(convert(&[1, 2], 0, 0), [1, 2]);
    }
}
