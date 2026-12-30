//! Reads the WAV files that voices hand back.
#![cfg_attr(not(windows), allow(dead_code))]

use crate::Sound;

const PCM: u16 = 1;

/// The sound in a file of 16-bit samples, with its channels mixed into one. None if it is
/// anything else.
pub(crate) fn read(file: &[u8]) -> Option<Sound> {
    if file.get(..4)? != b"RIFF" || file.get(8..12)? != b"WAVE" {
        return None;
    }
    let mut rest = file.get(12..)?;
    let mut shape = None;
    loop {
        let name = rest.get(..4)?;
        let length = u32::from_le_bytes(rest.get(4..8)?.try_into().ok()?) as usize;
        let body = rest.get(8..)?;
        // A voice that writes as it speaks may not know the length yet.
        let part = &body[..length.min(body.len())];
        match name {
            b"fmt " => shape = Some(read_shape(part)?),
            b"data" => {
                let (channels, rate) = shape?;
                return Some(Sound { rate, samples: mix(part, channels) });
            }
            _ => {}
        }
        // Parts begin at even places.
        rest = body.get(length.checked_next_multiple_of(2)?..)?;
    }
}

/// The channels, and the samples a second.
fn read_shape(part: &[u8]) -> Option<(usize, u32)> {
    let short = |at| Some(u16::from_le_bytes(part.get(at..at + 2)?.try_into().ok()?));
    let rate = u32::from_le_bytes(part.get(4..8)?.try_into().ok()?);
    let channels = short(2)?;
    let is_usual = short(0)? == PCM && short(14)? == 16;
    (is_usual && matches!(channels, 1 | 2) && (8_000..=192_000).contains(&rate))
        .then_some((channels.into(), rate))
}

fn mix(data: &[u8], channels: usize) -> Vec<i16> {
    data.chunks_exact(channels * 2)
        .map(|samples| {
            let (samples, _) = samples.as_chunks();
            let sum: i32 =
                samples.iter().map(|sample| i32::from(i16::from_le_bytes(*sample))).sum();
            (sum / channels as i32) as i16
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn part(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
        let mut part = [name, &(body.len() as u32).to_le_bytes()[..], body].concat();
        part.resize(part.len().next_multiple_of(2), 0);
        part
    }

    fn file(format: u16, channels: u16, rate: u32, bits: u16, samples: &[i16]) -> Vec<u8> {
        let shape = [
            &format.to_le_bytes()[..],
            &channels.to_le_bytes(),
            &rate.to_le_bytes(),
            &(rate * u32::from(channels) * 2).to_le_bytes(),
            &(channels * 2).to_le_bytes(),
            &bits.to_le_bytes(),
        ]
        .concat();
        let data: Vec<u8> = samples.iter().flat_map(|sample| sample.to_le_bytes()).collect();
        let parts = [part(b"fmt ", &shape), part(b"note", b"odd"), part(b"data", &data)].concat();
        [b"RIFF", &(parts.len() as u32 + 4).to_le_bytes()[..], b"WAVE", &parts].concat()
    }

    #[test]
    fn reads_the_sound_past_other_parts() {
        let sound = read(&file(PCM, 1, 22_050, 16, &[1, -2, 300])).unwrap();
        assert_eq!((sound.rate, sound.samples), (22_050, vec![1, -2, 300]));
    }

    #[test]
    fn mixes_two_channels() {
        let sound = read(&file(PCM, 2, 48_000, 16, &[100, 300, i16::MAX, i16::MAX])).unwrap();
        assert_eq!(sound.samples, [200, i16::MAX]);
    }

    #[test]
    fn refuses_what_it_does_not_know() {
        assert!(read(&file(3, 1, 48_000, 16, &[1])).is_none());
        assert!(read(&file(PCM, 1, 48_000, 8, &[1])).is_none());
        assert!(read(&file(PCM, 0, 48_000, 16, &[1])).is_none());
        assert!(read(&file(PCM, 1, 0, 16, &[1])).is_none());
    }

    #[test]
    fn takes_any_piece_of_a_file() {
        let whole = file(PCM, 1, 16_000, 16, &[1, 2, 3, 4]);
        for end in 0..whole.len() {
            if let Some(sound) = read(&whole[..end]) {
                assert!([1, 2, 3, 4].starts_with(&sound.samples));
            }
        }
    }
}
