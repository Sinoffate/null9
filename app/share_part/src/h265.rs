//! Rebuilds each H.265 frame from the few parts that a viewer needs, as `obs/h264.rs` does for
//! H.264.
//!
//! The media library leaves everything before the first slice of a frame unencrypted, and the
//! header of that slice. It counts these bytes in one byte. If they took more than 255, a part
//! of the picture's encryption would begin at the wrong place, so such a frame never goes on.

use crate::obs::h264::{Frame, units, with_start};

/// What the media library can leave readable, with the header of the first slice.
const LONGEST_START: usize = 255;

/// More than a whole second at the highest bitrate that a server can allow.
const LONGEST_FRAME: usize = 16 * 1024 * 1024;

/// The first bytes of a slice, which say what it is.
const HEADER: usize = 2;

const SLICES: [u8; 2] = [0, 1];
const KEY_SLICES: [u8; 2] = [19, 20];
const SETS: std::ops::RangeInclusive<u8> = 32..=34;

/// Rebuilds the frames of one stream.
#[derive(Default)]
pub struct Rebuilder {
    /// The last parameter sets of each kind, for encoders that send them only once.
    sets: [Vec<u8>; 3],
}

impl Rebuilder {
    /// What goes on of a frame. Nothing if it has no picture, or if it is not as our encoders
    /// make it.
    pub fn rebuild(&mut self, frame: &[u8]) -> Option<Frame> {
        if frame.len() > LONGEST_FRAME {
            return None;
        }
        let mut sets: [Vec<u8>; 3] = Default::default();
        let mut slices = Vec::new();
        for unit in units(frame).filter(|unit| unit.len() > HEADER) {
            let kind = unit[0] >> 1 & 63;
            if SETS.contains(&kind) {
                let (set, unit) = (&mut sets[usize::from(kind - SETS.start())], with_start(unit));
                // Our encoders make one of each kind. We could not tell which one a slice needs.
                if !set.is_empty() && *set != unit {
                    return None;
                }
                *set = unit;
            } else if SLICES.contains(&kind) || KEY_SLICES.contains(&kind) {
                slices.push((kind, unit));
            }
        }
        for (known, new) in self.sets.iter_mut().zip(sets) {
            if !new.is_empty() {
                *known = new;
            }
        }
        let is_key = KEY_SLICES.contains(&slices.first()?.0);
        if slices.iter().any(|(kind, _)| KEY_SLICES.contains(kind) != is_key) {
            return None;
        }
        let mut data = Vec::with_capacity(frame.len() + LONGEST_START);
        if is_key {
            if self.sets.iter().any(Vec::is_empty) {
                return None;
            }
            data.extend(self.sets.iter().flatten());
        }
        if data.len() + 4 + HEADER > LONGEST_START {
            return None;
        }
        for (_, unit) in slices {
            data.extend(with_start(unit));
        }
        Some(Frame { data, is_key })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const VIDEO: &[u8] = &[32 << 1, 1, 0x0c];
    const SEQUENCE: &[u8] = &[33 << 1, 1, 0x01];
    const PICTURE: &[u8] = &[34 << 1, 1, 0xc1];
    const KEY: &[u8] = &[19 << 1, 1, 0xaf, 7, 7];
    const OTHER: &[u8] = &[1 << 1, 1, 0xd0, 8, 8];

    fn frame(units: &[&[u8]]) -> Vec<u8> {
        units.iter().flat_map(|unit| with_start(unit)).collect()
    }

    fn started() -> Rebuilder {
        let mut rebuilder = Rebuilder::default();
        rebuilder.rebuild(&frame(&[VIDEO, SEQUENCE, PICTURE, KEY])).unwrap();
        rebuilder
    }

    #[test]
    fn leaves_out_everything_but_parameter_sets_and_slices() {
        let hidden: Vec<_> = (0..64)
            .filter(|kind| ![0, 1, 19, 20, 32, 33, 34].contains(kind))
            .map(|kind: u8| [&[kind << 1, 1], b"secret".as_slice()].concat())
            .collect();
        let hidden: Vec<&[u8]> = hidden.iter().map(Vec::as_slice).collect();
        let units = [&hidden, &[KEY, PICTURE, SEQUENCE][..], &hidden, &[VIDEO], &hidden].concat();
        let built = Rebuilder::default().rebuild(&frame(&units)).unwrap();
        let wanted = Frame { data: frame(&[VIDEO, SEQUENCE, PICTURE, KEY]), is_key: true };
        assert_eq!(built, wanted);
    }

    #[test]
    fn other_frames_go_without_parameter_sets() {
        let built = started().rebuild(&frame(&[VIDEO, SEQUENCE, PICTURE, OTHER])).unwrap();
        assert_eq!(built, Frame { data: frame(&[OTHER]), is_key: false });
    }

    #[test]
    fn remembers_parameter_sets_for_later_key_frames() {
        assert_eq!(Rebuilder::default().rebuild(&frame(&[KEY])), None);
        assert_eq!(Rebuilder::default().rebuild(&frame(&[VIDEO, SEQUENCE, KEY])), None);
        let built = started().rebuild(&frame(&[KEY])).unwrap();
        assert_eq!(built.data, frame(&[VIDEO, SEQUENCE, PICTURE, KEY]));
    }

    #[test]
    fn takes_only_one_parameter_set_of_each_kind() {
        let second = [PICTURE, &[1]].concat();
        let units = [VIDEO, SEQUENCE, PICTURE, &second, KEY];
        assert_eq!(Rebuilder::default().rebuild(&frame(&units)), None);
        let units = [VIDEO, SEQUENCE, PICTURE, PICTURE, KEY];
        assert!(Rebuilder::default().rebuild(&frame(&units)).is_some());
    }

    #[test]
    fn never_leaves_more_readable_than_the_media_library_can_count() {
        let others = frame(&[VIDEO, SEQUENCE]).len();
        // Each part has four bytes before it.
        let longest = LONGEST_START - others - 4 - 4 - HEADER;
        for (length, fits) in [(longest, true), (longest + 1, false), (4096, false)] {
            let long = [PICTURE, &vec![7; length - PICTURE.len()]].concat();
            let built = Rebuilder::default().rebuild(&frame(&[VIDEO, SEQUENCE, &long, KEY]));
            assert_eq!(built.is_some(), fits, "{length}");
        }
    }

    #[test]
    fn drops_what_has_no_picture() {
        let nothing: [&[u8]; 5] =
            [&[], &[0, 0, 1], &[0, 0, 1, 2, 1], b"no start", &frame(&[VIDEO, SEQUENCE, PICTURE])];
        for data in nothing {
            assert_eq!(started().rebuild(data), None, "{data:?}");
        }
        assert_eq!(started().rebuild(&frame(&[KEY, OTHER])), None);
    }

    #[test]
    fn finds_units_that_hide_inside_others() {
        let slice = [OTHER, &[0, 0, 1, 39 << 1, 1, b's', 0, 0, 1], OTHER].concat();
        let built = started().rebuild(&frame(&[&slice])).unwrap();
        assert_eq!(built.data, frame(&[OTHER, OTHER]));
    }
}
