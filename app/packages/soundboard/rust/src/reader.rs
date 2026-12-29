//! Reads a sound file that someone added. The file can come from anywhere, so nothing in
//! it is believed.

use std::io::Cursor;
use std::panic;

use symphonia::core::codecs::audio::AudioDecoderOptions;
use symphonia::core::common::Limit;
use symphonia::core::errors::Error;
use symphonia::core::formats::probe::Hint;
use symphonia::core::formats::{FormatOptions, Track, TrackType};
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;

use crate::sound::{limit_loudness, resample};

/// How long a sound can last, in seconds.
pub const LONGEST: u32 = 15;

/// Many files have a little silence added at the end, which is no reason to refuse them.
const SPARE: f64 = 0.3;

/// More samples a second than this is not for people.
const RATES: std::ops::RangeInclusive<u32> = 8_000..=192_000;

#[derive(Debug, PartialEq)]
pub enum Refusal {
    /// It is damaged, or no kind of sound file that we know.
    Unreadable,
    /// The seconds are what the file says, if it says anything.
    TooLong(Option<f64>),
    Silent,
}

/// Turns the contents of a WAV, OGG Vorbis or MP3 file into one channel at [`RATE`], no
/// louder than a voice.
pub fn read(file: Vec<u8>) -> Result<Vec<i16>, Refusal> {
    // A mistake in the decoder must cost no more than this file.
    panic::catch_unwind(|| {
        let (sound, rate) = decode(file)?;
        limit_loudness(resample(&sound, rate)).ok_or(Refusal::Silent)
    })
    .unwrap_or(Err(Refusal::Unreadable))
}

fn decode(file: Vec<u8>) -> Result<(Vec<f32>, u32), Refusal> {
    let unreadable = |_: Error| Refusal::Unreadable;
    let source = MediaSourceStream::new(Box::new(Cursor::new(file)), Default::default());
    // Nobody sees the title or the cover.
    let nothing = MetadataOptions::default()
        .limit_tag_bytes(Limit::Maximum(0))
        .limit_visual_bytes(Limit::Maximum(0));
    let mut format = symphonia::default::get_probe()
        .probe(&Hint::new(), source, FormatOptions::default(), nothing)
        .map_err(unreadable)?;
    let track = format.default_track(TrackType::Audio).ok_or(Refusal::Unreadable)?;
    let id = track.id;
    let claim = claimed_length(track);
    let codec = track.codec_params.as_ref().and_then(|codec| codec.audio());
    let mut decoder = symphonia::default::get_codecs()
        .make_audio_decoder(codec.ok_or(Refusal::Unreadable)?, &AudioDecoderOptions::default())
        .map_err(unreadable)?;

    let mut sound = Vec::new();
    let mut shape = None;
    let mut piece = Vec::<f32>::new();
    let (mut good, mut bad) = (0, 0);
    loop {
        let packet = match format.next_packet() {
            Ok(Some(packet)) => packet,
            Ok(None) => break,
            // The end is missing, which happens to files that otherwise play well.
            Err(Error::IoError(error)) if error.kind() == std::io::ErrorKind::UnexpectedEof => {
                break;
            }
            Err(_) => return Err(Refusal::Unreadable),
        };
        if packet.track_id != id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(decoded) => decoded,
            // An MP3 that was cut out of a longer one starts with a few of these.
            Err(Error::DecodeError(_)) => {
                bad += 1;
                continue;
            }
            Err(_) => return Err(Refusal::Unreadable),
        };
        good += 1;
        let now = (decoded.spec().rate(), decoded.spec().channels().count());
        let (rate, channels) = *shape.get_or_insert(now);
        if now != (rate, channels) || !RATES.contains(&rate) || !(1..=2).contains(&channels) {
            return Err(Refusal::Unreadable);
        }
        decoded.copy_to_vec_interleaved(&mut piece);
        sound.extend(piece.chunks_exact(channels).map(|all| {
            let mixed = all.iter().sum::<f32>() / channels as f32;
            if mixed.is_finite() { mixed.clamp(-1.0, 1.0) } else { 0.0 }
        }));
        if sound.len() as f64 > (f64::from(LONGEST) + SPARE) * f64::from(rate) {
            return Err(Refusal::TooLong(claim));
        }
    }
    match shape {
        Some((rate, _)) if good > 10 * bad => Ok((sound, rate)),
        _ => Err(Refusal::Unreadable),
    }
}

/// In seconds. Nobody checked it, so it is only good for telling the person.
fn claimed_length(track: &Track) -> Option<f64> {
    let rate = track.codec_params.as_ref()?.audio()?.sample_rate?;
    let length = track.num_frames? as f64 / f64::from(rate);
    (length > f64::from(LONGEST)).then_some(length)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sound::RATE;

    /// A WAV file with 16-bit samples.
    fn wav(rate: u32, channels: u16, samples: &[i16]) -> Vec<u8> {
        let size = samples.len() as u32 * 2;
        let mut file = Vec::new();
        file.extend(b"RIFF");
        file.extend((36 + size).to_le_bytes());
        file.extend(b"WAVEfmt ");
        file.extend(16u32.to_le_bytes());
        file.extend(1u16.to_le_bytes());
        file.extend(channels.to_le_bytes());
        file.extend(rate.to_le_bytes());
        file.extend((rate * u32::from(channels) * 2).to_le_bytes());
        file.extend((channels * 2).to_le_bytes());
        file.extend(16u16.to_le_bytes());
        file.extend(b"data");
        file.extend(size.to_le_bytes());
        file.extend(samples.iter().flat_map(|sample| sample.to_le_bytes()));
        file
    }

    fn tone(rate: u32, seconds: f64) -> Vec<i16> {
        (0..(f64::from(rate) * seconds) as usize)
            .map(|i| {
                ((i as f64 * 440.0 * std::f64::consts::TAU / f64::from(rate)).sin() * 3000.0) as i16
            })
            .collect()
    }

    #[test]
    fn reads_every_rate_at_its_own_speed() {
        for rate in [8_000, 11_025, 22_050, 44_100, 48_000, 96_000] {
            let sound = read(wav(rate, 1, &tone(rate, 1.0))).unwrap();
            assert!(sound.len().abs_diff(RATE as usize) <= 1, "{rate}: {}", sound.len());
            // 440 Hz passes through zero 880 times a second.
            let crossings = sound.windows(2).filter(|two| (two[0] < 0) != (two[1] < 0)).count();
            assert!(crossings.abs_diff(880) <= 2, "{rate}: {crossings}");
        }
    }

    #[test]
    fn mixes_two_channels_into_one() {
        let both: Vec<i16> = tone(48_000, 0.5).iter().flat_map(|one| [*one, 0]).collect();
        let sound = read(wav(48_000, 2, &both)).unwrap();
        assert_eq!(sound.len(), 24_000);
        assert!((1450..=1550).contains(sound.iter().max().unwrap()));
    }

    #[test]
    fn refuses_what_is_too_long_and_says_how_long() {
        assert!(read(wav(8_000, 1, &tone(8_000, 15.2))).is_ok());
        let Err(Refusal::TooLong(Some(seconds))) = read(wav(8_000, 1, &tone(8_000, 180.0))) else {
            panic!("not refused");
        };
        assert!((seconds - 180.0).abs() < 0.1);
    }

    #[test]
    fn refuses_what_is_not_sound() {
        assert_eq!(read(Vec::new()), Err(Refusal::Unreadable));
        assert_eq!(
            read(b"Just some text, and no sound at all.".repeat(100)),
            Err(Refusal::Unreadable)
        );
        assert_eq!(read(wav(48_000, 1, &[])), Err(Refusal::Unreadable));
        assert_eq!(read(wav(48_000, 1, &[0; 48_000])), Err(Refusal::Silent));
        assert_eq!(read(wav(500, 1, &tone(8_000, 1.0))), Err(Refusal::Unreadable));
        assert_eq!(read(wav(48_000, 6, &tone(48_000, 1.0))), Err(Refusal::Unreadable));
    }

    /// Made with ffmpeg, a second of 440 Hz each.
    const FILES: [&[u8]; 2] =
        [include_bytes!("../tests/sounds/tone.mp3"), include_bytes!("../tests/sounds/tone.ogg")];

    #[test]
    fn reads_mp3_and_ogg() {
        for file in FILES {
            let sound = read(file.to_vec()).unwrap();
            assert!(sound.len().abs_diff(RATE as usize) < 5000, "{}", sound.len());
            let middle = &sound[20_000..30_000];
            let crossings = middle.windows(2).filter(|two| (two[0] < 0) != (two[1] < 0)).count();
            assert!(crossings.abs_diff(183) <= 2, "{crossings}");
        }
    }

    /// Files with changed, missing and repeated bytes. Whatever comes of them, it ends.
    #[test]
    fn survives_damaged_files() {
        let mut random = 1u64;
        let mut below = |limit: usize| {
            // Knuth's generator, so that every run is the same.
            random = random
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (random >> 33) as usize % limit
        };
        let wav = wav(44_100, 2, &tone(44_100, 0.2));
        let count = std::env::var("DAMAGED_FILES").map_or(300, |count| count.parse().unwrap());
        for i in 0..count {
            let mut file = [FILES[0], FILES[1], &wav][i % 3].to_vec();
            for _ in 0..=below(8) {
                // Most of what can go wrong is in the first bytes.
                let end = if below(2) == 0 { 200 } else { file.len() };
                let place = below(end.min(file.len()));
                match below(4) {
                    0 => file[place] = below(256) as u8,
                    1 => file[place] = 0xff,
                    2 => file.truncate(place.max(1)),
                    _ => {
                        let piece = file[place..(place + 1 + below(500)).min(file.len())].to_vec();
                        file.splice(place..place, piece);
                    }
                }
            }
            if let Ok(sound) = read(file) {
                assert!(sound.len() < 16 * RATE as usize);
            }
        }
    }
}
