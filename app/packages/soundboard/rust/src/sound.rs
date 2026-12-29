//! What happens to a sound once, when it is added.

use std::f64::consts::PI;

/// Samples a second, for everything that this makes. WebRTC works at the same rate.
pub const RATE: u32 = 48_000;

/// Zero crossings of the filter on each side.
const REACH: f64 = 16.0;

/// Changes the samples a second from `from` to [`RATE`], with a windowed sinc filter.
pub fn resample(sound: &[f32], from: u32) -> Vec<f32> {
    if from == RATE {
        return sound.to_vec();
    }
    let step = f64::from(from) / f64::from(RATE);
    // Above half of the lower rate there would be false tones. It starts a little below,
    // because the filter is not perfectly steep.
    let cutoff = (1.0 / step).min(1.0) * 0.95;
    let reach = REACH / cutoff;
    let length = (sound.len() as f64 / step).round() as usize;
    (0..length)
        .map(|i| {
            let middle = i as f64 * step;
            let first = (middle - reach).ceil().max(0.0) as usize;
            let last = ((middle + reach).floor() as usize).min(sound.len() - 1);
            let near = sound.get(first..=last).unwrap_or_default();
            near.iter()
                .enumerate()
                .map(|(j, sample)| {
                    let away = (first + j) as f64 - middle;
                    f64::from(*sample) * filter(away * cutoff) * cutoff
                })
                .sum::<f64>() as f32
        })
        .collect()
}

fn filter(x: f64) -> f64 {
    if x.abs() < 1e-9 {
        return 1.0;
    }
    let window = 0.5 + 0.5 * (PI * x / REACH).cos();
    (PI * x).sin() / (PI * x) * window
}

/// About the loudness of someone who talks clearly, -20 dB.
const LOUDEST: f32 = 0.1;

/// The highest single sample, for sounds that are too short to seem loud.
const PEAK: f32 = 0.5;

/// Loudness is what people hear over about this many samples, 0.4 seconds.
const WINDOW: usize = RATE as usize * 2 / 5;

/// Turns a loud sound down to about the loudness of a voice. Quiet ones stay quiet. Null
/// if there is nothing to hear.
pub fn limit_loudness(sound: Vec<f32>) -> Option<Vec<i16>> {
    let peak = sound.iter().fold(0f32, |peak, sample| peak.max(sample.abs()));
    if peak < 0.001 {
        return None;
    }
    let loudest = (0..)
        .step_by(WINDOW / 4)
        .take_while(|start| *start == 0 || start + WINDOW <= sound.len())
        .map(|start| loudness(&sound[start..(start + WINDOW).min(sound.len())]))
        .fold(0f32, f32::max);
    let gain = 1f32.min(LOUDEST / loudest).min(PEAK / peak);
    Some(sound.iter().map(|sample| (sample * gain * 32767.0).round() as i16).collect())
}

fn loudness(piece: &[f32]) -> f32 {
    (piece.iter().map(|sample| sample * sample).sum::<f32>() / piece.len() as f32).sqrt()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(hertz: f64, rate: u32, height: f64) -> Vec<f32> {
        (0..rate)
            .map(|i| ((f64::from(i) * hertz * 2.0 * PI / f64::from(rate)).sin() * height) as f32)
            .collect()
    }

    #[test]
    fn a_new_rate_keeps_the_sound_and_adds_none() {
        let kept = resample(&tone(1000.0, 44_100, 0.5), 44_100);
        let wanted = tone(1000.0, RATE, 0.5);
        // The ends have nothing beside them to work with.
        for i in 1000..47_000 {
            assert!((kept[i] - wanted[i]).abs() < 0.002, "{i}: {} {}", kept[i], wanted[i]);
        }
        let too_high = resample(&tone(40_000.0, 96_000, 0.5), 96_000);
        assert!(loudness(&too_high[1000..47_000]) < 0.001);
    }

    #[test]
    fn only_loud_sounds_change() {
        let quiet = limit_loudness(tone(440.0, RATE, 0.05)).unwrap();
        assert!(quiet.iter().max().unwrap().abs_diff(1638) < 5);
        let loud = limit_loudness(tone(440.0, RATE, 1.0)).unwrap();
        let loud: Vec<f32> = loud.iter().map(|sample| f32::from(*sample) / 32767.0).collect();
        assert!((loudness(&loud) - LOUDEST).abs() < 0.001);
    }

    #[test]
    fn a_loud_part_counts_wherever_it_is() {
        let mut sound = vec![0.01; RATE as usize * 3];
        sound.extend(tone(440.0, RATE, 1.0));
        let sound = limit_loudness(sound).unwrap();
        assert!((*sound.iter().max().unwrap() as f32 / 32767.0) < 0.15);
    }

    #[test]
    fn a_click_has_a_highest_sample_too() {
        let mut click = vec![0.0; RATE as usize];
        click[100] = 1.0;
        let click = limit_loudness(click).unwrap();
        assert!(click[100] <= 16_384);
    }

    #[test]
    fn a_very_short_sound_works() {
        assert_eq!(limit_loudness(vec![1.0]).unwrap().len(), 1);
        assert_eq!(limit_loudness(Vec::new()), None);
        assert!(resample(&[], 44_100).is_empty());
        assert_eq!(resample(&[0.5], 8_000).len(), 6);
    }
}
